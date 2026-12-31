/// Python program that downloads a Hugging Face repository in parallel segments.
/// Arguments: repository, destination folder, fallback size in bytes.
enum ModelDownloadScript {
    static let python = #"""
import concurrent.futures, hashlib, json, os, sys, threading, time, urllib.error, urllib.parse, urllib.request

repo, dest, fallback_total = sys.argv[1], sys.argv[2], int(sys.argv[3])
token = os.environ.get("HF_TOKEN", "").strip()
base = os.environ.get("DM_HF_ENDPOINT", "https://huggingface.co").rstrip("/")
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

def load_info():
    with request(f"{base}/api/models/{repo}?blobs=true") as r:
        return json.load(r)

info = retrying(load_info)
revision = info.get("sha") or "main"
lock = threading.Lock()
counts = {"done": 0}

class RemoteFile:
    def __init__(self, entry):
        self.rel = entry["rfilename"]
        self.size = int(entry.get("size") or 0)
        self.sha = (entry.get("lfs") or {}).get("sha256")
        self.final = os.path.join(dest, self.rel)
        self.part = self.final + ".part"
        self.state = self.final + ".segments.part"
        self.url = f"{base}/{repo}/resolve/{revision}/{urllib.parse.quote(self.rel)}"
        self.finished = set()
        self.identity = [self.sha or revision, self.size, SEGMENT]

    def prepare(self):
        """Returns the segments still missing, reusing whatever an earlier attempt left."""
        os.makedirs(os.path.dirname(self.final), exist_ok=True)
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
            except FileNotFoundError:
                # Written in order by an older version: everything below its size is there.
                self.finished = set(range(min(os.path.getsize(self.part), self.size) // SEGMENT))
            except (ValueError, KeyError):
                pass
        if not self.finished:
            open(self.part, "wb").close()
        self.fd = os.open(self.part, os.O_WRONLY)
        self.save()
        for i in self.finished:
            counts["done"] += self.length(i)
        return [i for i in range(n) if i not in self.finished]

    def length(self, i):
        return max(0, min(self.size, (i + 1) * SEGMENT) - i * SEGMENT)

    def save(self):
        with open(self.state + ".tmp", "w") as f:
            json.dump({"identity": self.identity, "done": sorted(self.finished)}, f)
        os.replace(self.state + ".tmp", self.state)

    def fetch(self, i):
        start, total = i * SEGMENT, self.length(i)
        got = 0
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
        retrying(attempt)
        with lock:
            self.finished.add(i)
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
                raise IOError(f"checksum mismatch in {self.rel}")
        os.replace(self.part, self.final)
        os.remove(self.state)

files = [RemoteFile(s) for s in info.get("siblings") or [] if s.get("rfilename")]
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
}
