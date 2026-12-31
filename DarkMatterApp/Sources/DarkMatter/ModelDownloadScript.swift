/// Python programs that download Hugging Face files in parallel segments and continue after an interruption.
enum ModelDownloadScript {
    /// Downloads a whole repository. Arguments: repository, destination folder, fallback size in bytes.
    static let python = core + repository

    /// Runs Splash's `models.py`, fetching its large files here first so that they can be continued: Splash
    /// deletes its own partial files. Splash still chooses the files, prepares the model and reports the progress.
    /// Arguments: path of models.py, folder for partial files, then the arguments of models.py.
    static let splash = core + splashInstaller

    private static let core = #"""
import concurrent.futures, errno, hashlib, json, os, shutil, sys, threading, time, urllib.error, urllib.parse, urllib.request

token = os.environ.get("HF_TOKEN", "").strip()
base = (os.environ.get("DM_HF_ENDPOINT") or os.environ.get("HF_ENDPOINT") or "https://huggingface.co").rstrip("/")
SEGMENT = int(os.environ.get("DM_SEGMENT_BYTES", 16 * 1024 * 1024))
WORKERS = 8
TRIES = 6

class Redirects(urllib.request.HTTPRedirectHandler):
    """The token is for the Hub only: never forward it to the storage host."""
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new and urllib.parse.urlsplit(newurl).netloc != urllib.parse.urlsplit(req.full_url).netloc:
            new.headers.pop("Authorization", None)
        return new

opener = urllib.request.build_opener(Redirects)

def request(url, extra=None):
    headers = {"User-Agent": "DarkMatter/1.0"}
    if token:
        headers["Authorization"] = "Bearer " + token
    headers.update(extra or {})
    return opener.open(urllib.request.Request(url, headers=headers), timeout=45)

def retrying(action):
    """Runs action(), waiting and trying again when the connection drops. Any progress resets the count."""
    failures = 0
    while True:
        try:
            return action()
        except urllib.error.HTTPError as e:
            if e.code != 429 and e.code < 500:
                raise
            error, wait = e, e.headers.get("Retry-After", "")
        except Exception as e:
            error, wait = e, ""
        failures = 1 if getattr(action, "advanced", False) else failures + 1
        action.advanced = False
        if failures >= TRIES:
            raise error
        time.sleep(min(60, int(wait)) if str(wait).isdigit() else min(20, 2 ** (failures - 1)))

class ChecksumError(IOError):
    pass

lock = threading.Lock()
counts = {"done": 0}

class RemoteFile:
    def __init__(self, repo, revision, rel, size, sha, final, partial=None):
        """partial: the path unfinished data is kept at, by default next to final."""
        self.rel, self.size, self.sha, self.final = rel, size, sha, final
        self.part = (partial or final) + ".part"
        self.state = (partial or final) + ".segments.part"
        self.url = f"{base}/{repo}/resolve/{revision}/{urllib.parse.quote(self.rel)}"
        self.finished = set()
        self.begun = {}  # segment -> bytes of it already written
        self.saved = 0.0
        self.identity = [self.sha or revision, self.size, SEGMENT]

    def prepare(self):
        """Returns the segments still missing, reusing whatever an earlier attempt left."""
        for path in (self.final, self.part):
            os.makedirs(os.path.dirname(path), exist_ok=True)
        if os.path.isfile(self.final) and os.path.getsize(self.final) == self.size:
            counts["done"] += self.size
            return []
        n = max(1, -(-self.size // SEGMENT))
        if os.path.isfile(self.part):
            try:
                with open(self.state) as f:
                    saved = json.load(f)
                if saved["identity"] == self.identity:
                    self.finished = set(saved["done"])
                    self.begun = {int(i): got for i, got in saved.get("begun", {}).items()}
            except FileNotFoundError:
                # Written in order by an older version: everything below its size is there.
                self.finished = set(range(min(os.path.getsize(self.part), self.size) // SEGMENT))
            except (ValueError, KeyError):
                pass
        if not self.finished and not self.begun:
            open(self.part, "wb").close()
        self.fd = os.open(self.part, os.O_WRONLY)
        self.save()
        for i in self.finished:
            counts["done"] += self.length(i)
        counts["done"] += sum(self.begun.values())
        return [i for i in range(n) if i not in self.finished]

    def length(self, i):
        return max(0, min(self.size, (i + 1) * SEGMENT) - i * SEGMENT)

    def save(self):
        with open(self.state + ".tmp", "w") as f:
            json.dump({"identity": self.identity, "done": sorted(self.finished), "begun": self.begun}, f)
        os.replace(self.state + ".tmp", self.state)
        self.saved = time.monotonic()

    def fetch(self, i):
        start, total = i * SEGMENT, self.length(i)
        got = self.begun.get(i, 0)
        def attempt():
            nonlocal got
            if got >= total:
                return
            whole = start == 0 and total == self.size
            extra = {} if whole and got == 0 else {"Range": f"bytes={start + got}-{start + total - 1}"}
            with request(self.url, extra) as r:
                if extra and r.status != 206:
                    raise IOError("server ignored the byte range")
                while got < total:
                    chunk = r.read(min(262144, total - got))
                    if not chunk:
                        raise IOError("connection closed early")
                    os.pwrite(self.fd, chunk, start + got)
                    got += len(chunk)
                    attempt.advanced = True
                    with lock:
                        counts["done"] += len(chunk)
                        self.begun[i] = got
                        if time.monotonic() - self.saved > 1:
                            self.save()
        retrying(attempt)
        with lock:
            self.finished.add(i)
            self.begun.pop(i, None)
            self.save()

    def finish(self):
        os.close(self.fd)
        if self.sha:
            h = hashlib.sha256()
            with open(self.part, "rb") as f:
                for block in iter(lambda: f.read(4 * 1024 * 1024), b""):
                    h.update(block)
            if h.hexdigest() != self.sha:
                os.remove(self.part)
                os.remove(self.state)
                raise ChecksumError(f"checksum mismatch in {self.rel}")
        try:
            os.replace(self.part, self.final)
        except OSError as e:
            if e.errno != errno.EXDEV:
                raise
            # Another volume. Splash removes a copy left halfway, by its name.
            shutil.copyfile(self.part, self.final + ".darkmatter.incomplete")
            os.replace(self.final + ".darkmatter.incomplete", self.final)
            os.remove(self.part)
        os.remove(self.state)

"""#

    private static let repository = #"""

repo, dest, fallback_total = sys.argv[1], sys.argv[2], int(sys.argv[3])

def load_info():
    with request(f"{base}/api/models/{repo}?blobs=true") as r:
        return json.load(r)

info = retrying(load_info)
revision = info.get("sha") or "main"
files = [
    RemoteFile(repo, revision, s["rfilename"], int(s.get("size") or 0), (s.get("lfs") or {}).get("sha256"), os.path.join(dest, s["rfilename"]))
    for s in info.get("siblings") or [] if s.get("rfilename")
]
total_bytes = sum(f.size for f in files) or fallback_total
work = [(f, f.prepare()) for f in files]

def report(speed=0):
    with lock:
        cur = counts["done"]
    pct = min(0.99, cur / total_bytes) if total_bytes else 0.0
    print(f"DM_PROG|{cur}|{total_bytes}|{pct:.4f}|{int(speed)}", flush=True)
    return cur

stop = threading.Event()
def reporter():
    samples = [(time.time(), counts["done"])]
    while not stop.wait(0.5):
        now = time.time()
        samples = [s for s in samples if now - s[0] <= 5.0] or samples[-1:]
        t, b = samples[0]
        samples.append((now, report((counts["done"] - b) / max(0.25, now - t))))

report()
thread = threading.Thread(target=reporter, daemon=True)
thread.start()
pool = concurrent.futures.ThreadPoolExecutor(max_workers=WORKERS)
try:
    jobs = [pool.submit(f.fetch, i) for f, missing in work for i in missing]
    for job in concurrent.futures.as_completed(jobs):
        job.result()
    for f in files:
        if hasattr(f, "fd"):
            f.finish()
except BaseException as e:
    pool.shutdown(wait=False, cancel_futures=True)
    print(f"error: {e}", file=sys.stderr, flush=True)
    os._exit(1)
finally:
    stop.set()
thread.join(timeout=1.0)
print(f"DM_PROG|{total_bytes}|{total_bytes}|1.0000|0", flush=True)
"""#

    private static let splashInstaller = #"""

import runpy

script, partials = sys.argv[1], sys.argv[2]
sys.argv = [script] + sys.argv[3:]
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(script))))
# Smaller files are left to Splash, and so are those the Hub serves only through Xet.
SMALLEST = int(os.environ.get("DM_SMALLEST_BYTES", 32 * 1024 * 1024))
LARGEST = 50 * 1000 ** 3

def continue_downloads():
    global token
    from install import hub, models
    splash_fetch, splash_room, splash_token = hub._fetch, hub._require_room, hub.token

    def on_disk():
        try:
            return sum(e.stat().st_blocks * 512 for e in os.scandir(partials))
        except OSError:
            return 0

    def require_room(blobs, needed):
        return splash_room(blobs, max(0, needed - on_disk()))

    def prefetch(repo, names, counted):
        global token
        files = {}
        for name in names:
            size, blob = repo.sizes.get(name) or (0, None)
            if blob and len(blob) == 64 and SMALLEST <= size <= LARGEST and not (repo.blobs / blob).exists():
                files[blob] = RemoteFile(repo.name, repo.revision, name, size, blob, str(repo.blobs / blob), os.path.join(partials, blob))
        if not files:
            return
        token = splash_token() or ""
        seen = counts["done"]
        work = [(f, f.prepare()) for f in files.values()]
        held = counts["done"] - seen
        if held:
            print(json.dumps({"event": "resumed", "repo": repo.name, "done": held}), flush=True)

        def count():
            nonlocal seen
            now = counts["done"]
            if counted is not None:
                counted.received += now - seen
            seen = now

        count()
        pool = concurrent.futures.ThreadPoolExecutor(max_workers=WORKERS)
        jobs = {pool.submit(f.fetch, i) for f, missing in work for i in missing}
        try:
            # Short waits, so that a signal to stop is served at once.
            while jobs:
                done, jobs = concurrent.futures.wait(jobs, timeout=0.2, return_when=concurrent.futures.FIRST_EXCEPTION)
                count()
                for job in done:
                    job.result()
            for f in files.values():
                f.finish()
        except urllib.error.HTTPError as e:
            pool.shutdown(wait=False, cancel_futures=True)
            if e.code == 429 or e.code >= 500:
                raise models.ModelError(f"the Hub answered {e.code}", kind="interrupted") from e
            print(f"Direct download refused ({e.code}); using Splash's own.", flush=True)
        except ChecksumError as e:
            raise models.ModelError(str(e)) from e
        except Exception as e:
            pool.shutdown(wait=False, cancel_futures=True)
            if getattr(e, "errno", None) in (errno.ENOSPC, errno.EDQUOT, errno.EACCES, errno.EPERM, errno.EROFS):
                raise
            raise models.ModelError(f"the connection dropped: {e}", kind="interrupted") from e

    def fetch(repo, names, counted):
        prefetch(repo, names, counted)
        return splash_fetch(repo, names, counted)

    hub._fetch, hub._require_room = fetch, require_room

try:
    continue_downloads()
except (ImportError, AttributeError) as e:
    print(f"This Splash version downloads without continuing: {e}", flush=True)
status = 1
try:
    runpy.run_path(script, run_name="__main__")
    status = 0
except SystemExit as e:
    status = e.code if isinstance(e.code, int) else int(e.code is not None)
sys.stdout.flush()
sys.stderr.flush()
# Not a normal exit, which would wait for the connections still open.
os._exit(status)
"""#
}
