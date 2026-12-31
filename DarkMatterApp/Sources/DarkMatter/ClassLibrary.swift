import Foundation
import PDFKit

/// Extracts clean searchable text locally from PDF, PPTX, DOCX/DOC/RTF, and plain text files
/// with zero cloud APIs and zero external Python dependencies.
enum ClassTextExtractor {
    static let supportedExtensions: Set<String> = [
        "pdf", "pptx", "ppt", "docx", "doc", "rtf", "odt", "txt", "md", "csv", "json"
    ]

    static func classifyExtension(_ ext: String) -> String {
        switch ext.lowercased() {
        case "pdf": return "pdf"
        case "pptx", "ppt": return "pptx"
        case "docx", "doc", "rtf", "odt": return "docx"
        default: return "text"
        }
    }

    static func extract(from url: URL) -> (text: String, unitCount: Int, kind: String) {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf":
            return extractPDF(url)
        case "pptx":
            return extractPPTX(url)
        case "docx":
            let txtUtil = extractViaTextUtil(url)
            if !txtUtil.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return txtUtil
            }
            return extractDOCXZipFallback(url)
        case "doc", "rtf", "odt":
            return extractViaTextUtil(url)
        case "ppt":
            // Legacy binary .ppt — fallback to textutil if supported, otherwise explain clearly
            let res = extractViaTextUtil(url)
            if !res.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (res.text, res.unitCount, "pptx")
            }
            return ("[Legacy .ppt binary file — convert to .pptx or .pdf for full slide text indexing.]", 0, "pptx")
        default:
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let lines = text.components(separatedBy: .newlines).count
                return (text, max(1, lines), "text")
            }
            return ("", 0, "text")
        }
    }

    // MARK: - PDF via Apple PDFKit

    private static func extractPDF(_ url: URL) -> (text: String, unitCount: Int, kind: String) {
        guard let doc = PDFDocument(url: url) else {
            return ("", 0, "pdf")
        }
        let count = doc.pageCount
        var parts: [String] = []
        parts.reserveCapacity(count)
        for i in 0..<count {
            let pageText = (doc.page(at: i)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !pageText.isEmpty {
                parts.append("[Page \(i + 1)]\n\(pageText)")
            }
        }
        return (parts.joined(separator: "\n\n"), count, "pdf")
    }

    // MARK: - PPTX via built-in /usr/bin/unzip + XML strip

    private static func extractPPTX(_ url: URL) -> (text: String, unitCount: Int, kind: String) {
        let listing = runTool("/usr/bin/unzip", args: ["-Z1", url.path])
        let slideFiles = listing
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            .sorted { slideNumber($0) < slideNumber($1) }

        guard !slideFiles.isEmpty else {
            return ("", 0, "pptx")
        }

        var parts: [String] = []
        for entry in slideFiles {
            let xml = runTool("/usr/bin/unzip", args: ["-p", url.path, entry])
            let clean = stripXML(xml, breakOn: ["</a:p>", "</p:sp>", "</a:tr>"])
            if !clean.isEmpty {
                parts.append("[Slide \(slideNumber(entry))]\n\(clean)")
            }
        }
        return (parts.joined(separator: "\n\n"), slideFiles.count, "pptx")
    }

    // MARK: - DOCX/DOC/RTF/ODT via built-in /usr/bin/textutil

    private static func extractViaTextUtil(_ url: URL) -> (text: String, unitCount: Int, kind: String) {
        let text = runTool("/usr/bin/textutil", args: ["-convert", "txt", "-stdout", url.path])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let paragraphs = text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .count
        return (text, max(text.isEmpty ? 0 : 1, paragraphs), "docx")
    }

    private static func extractDOCXZipFallback(_ url: URL) -> (text: String, unitCount: Int, kind: String) {
        let xml = runTool("/usr/bin/unzip", args: ["-p", url.path, "word/document.xml"])
        let clean = stripXML(xml, breakOn: ["</w:p>", "</w:tr>"])
        let lines = clean.components(separatedBy: .newlines).filter { !$0.isEmpty }.count
        return (clean, max(clean.isEmpty ? 0 : 1, lines), "docx")
    }

    // MARK: - Helpers

    private static func slideNumber(_ path: String) -> Int {
        let digits = path.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        return Int(digits) ?? 0
    }

    static func stripXML(_ xml: String, breakOn tags: [String]) -> String {
        var s = xml
        for t in tags {
            s = s.replacingOccurrences(of: t, with: "\n")
        }
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        s = s
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#xA;", with: "\n")
            .replacingOccurrences(of: "&#10;", with: "\n")

        let lines = s.components(separatedBy: .newlines).compactMap { raw -> String? in
            let collapsed = raw
                .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            return collapsed.isEmpty ? nil : collapsed
        }
        return lines.joined(separator: "\n")
    }

    private static func runTool(_ executable: String, args: [String]) -> String {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return "" }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        ActiveSubprocessRegistry.register(proc)
        defer { ActiveSubprocessRegistry.unregister(proc) }
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        } catch {
            return ""
        }
    }
}

/// Executes local model tool calls against the active ClassFolder's indexed materials.
enum ClassToolRunner {
    private static func scopedMaterials(_ cls: ClassFolder, subfolder: String) -> [ClassMaterial] {
        let clean = subfolder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !clean.isEmpty else { return cls.materials }
        let prefix = clean + "/"
        return cls.materials.filter { $0.subfolder == clean || $0.subfolder.hasPrefix(prefix) }
    }

    static func listMaterials(_ cls: ClassFolder, defaultSubfolder: String = "") -> ToolExecutionResult {
        let mats = scopedMaterials(cls, subfolder: defaultSubfolder)
        let rows: [[String: Any]] = mats.map { m in
            [
                "filename": m.displayPath,
                "folder": m.subfolder,
                "kind": m.kind,
                "units": m.unitCount,
                "unit_label": m.kind == "pptx" ? "slides" : (m.kind == "pdf" ? "pages" : "lines"),
                "chars_indexed": m.charCount,
                "size": EngineManager.humanBytes(m.sizeBytes)
            ]
        }
        let payload: [String: Any] = [
            "class_name": cls.name,
            "code": cls.code,
            "folder": cls.folderPath,
            "materials": rows
        ]
        let json = encodeJSON(payload)
        return ToolExecutionResult(ok: true, contentJSON: json, summary: L10n.t("Listed \(rows.count) material(s) in \(cls.name)", "\(rows.count) materiales en \(cls.name)"))
    }

    static func searchMaterials(_ cls: ClassFolder, args: [String: Any], defaultSubfolder: String = "") -> ToolExecutionResult {
        let query = ((args["query"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return ToolExecutionResult(ok: false, contentJSON: #"{"error":"Missing query"}"#, summary: "Missing query")
        }
        let fileFilter = ((args["file"] as? String) ?? "").lowercased()
        let folderArg = ((args["folder"] as? String) ?? defaultSubfolder).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let mats = scopedMaterials(cls, subfolder: folderArg)
        let terms = query.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        var hits: [[String: Any]] = []

        for m in mats {
            if !fileFilter.isEmpty && !m.displayPath.lowercased().contains(fileFilter) { continue }
            guard let text = try? String(contentsOfFile: m.indexPath, encoding: .utf8), !text.isEmpty else { continue }
            let chunks = splitIntoUnits(text)
            for (header, body) in chunks {
                let hay = (header + " " + body).lowercased()
                let score = terms.reduce(0) { acc, t in acc + (hay.contains(t) ? 1 : 0) }
                if hay.contains(query.lowercased()) || (terms.count > 1 && score >= max(1, terms.count - 1)) || (terms.count == 1 && score == 1) {
                    let snippet = makeSnippet(body, query: terms.first ?? query, maxLen: 420)
                    hits.append([
                        "file": m.displayPath,
                        "location": header.isEmpty ? "Document" : header,
                        "score": score + (hay.contains(query.lowercased()) ? 2 : 0),
                        "snippet": snippet
                    ])
                }
            }
        }

        hits.sort { (($0["score"] as? Int) ?? 0) > (($1["score"] as? Int) ?? 0) }
        let top = Array(hits.prefix(10))
        let payload: [String: Any] = [
            "class_name": cls.name,
            "query": query,
            "matches_count": top.count,
            "matches": top
        ]
        return ToolExecutionResult(
            ok: true,
            contentJSON: encodeJSON(payload),
            summary: L10n.t("\(top.count) match(es) across \(cls.name)", "\(top.count) coincidencias en \(cls.name)")
        )
    }

    static func readMaterial(_ cls: ClassFolder, args: [String: Any]) -> ToolExecutionResult {
        let rawFile = ((args["file"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawFile.isEmpty else {
            return ToolExecutionResult(ok: false, contentJSON: #"{"error":"Missing file parameter"}"#, summary: "Missing file")
        }
        guard let mat = cls.materials.first(where: {
            $0.displayPath.lowercased() == rawFile.lowercased()
                || $0.filename.lowercased() == rawFile.lowercased()
                || $0.displayPath.lowercased().contains(rawFile.lowercased())
        }) else {
            return ToolExecutionResult(ok: false, contentJSON: #"{"error":"File not found in active class"}"#, summary: "File not found")
        }
        guard let fullText = try? String(contentsOfFile: mat.indexPath, encoding: .utf8), !fullText.isEmpty else {
            return ToolExecutionResult(ok: false, contentJSON: #"{"error":"No indexed text available for this file"}"#, summary: "No indexed text")
        }
        let maxChars = max(500, min(14000, (args["max_chars"] as? Int) ?? 7000))
        let startUnit = max(1, (args["start"] as? Int) ?? 1)
        let units = splitIntoUnits(fullText)

        let body: String
        if units.count > 1 {
            let slice = units.dropFirst(startUnit - 1)
            var out = ""
            for (hdr, txt) in slice {
                let block = hdr.isEmpty ? txt : "[\(hdr)]\n\(txt)"
                if out.count + block.count > maxChars && !out.isEmpty { break }
                out += (out.isEmpty ? "" : "\n\n") + block
            }
            body = out
        } else {
            body = String(fullText.prefix(maxChars))
        }

        let payload: [String: Any] = [
            "class_name": cls.name,
            "file": mat.filename,
            "kind": mat.kind,
            "total_units": mat.unitCount,
            "start": startUnit,
            "truncated": fullText.count > body.count,
            "content": body
        ]
        return ToolExecutionResult(
            ok: true,
            contentJSON: encodeJSON(payload),
            summary: L10n.t("Read \(mat.filename) (\(body.count) chars)", "\(mat.filename) leído (\(body.count) caracteres)")
        )
    }

    private static func splitIntoUnits(_ text: String) -> [(String, String)] {
        let lines = text.components(separatedBy: .newlines)
        var units: [(String, String)] = []
        var curHdr = ""
        var curBody: [String] = []
        for line in lines {
            if line.hasPrefix("[Page ") || line.hasPrefix("[Slide "), line.hasSuffix("]") {
                if !curBody.isEmpty || !curHdr.isEmpty {
                    units.append((curHdr, curBody.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
                }
                curHdr = String(line.dropFirst().dropLast())
                curBody = []
            } else {
                curBody.append(line)
            }
        }
        if !curBody.isEmpty || !curHdr.isEmpty {
            units.append((curHdr, curBody.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return units
    }

    private static func makeSnippet(_ text: String, query: String, maxLen: Int) -> String {
        let lower = text.lowercased()
        let q = query.lowercased()
        if let range = lower.range(of: q) {
            let idx = text.distance(from: text.startIndex, to: range.lowerBound)
            let startOffset = max(0, idx - 120)
            let endOffset = min(text.count, startOffset + maxLen)
            let sIdx = text.index(text.startIndex, offsetBy: startOffset)
            let eIdx = text.index(text.startIndex, offsetBy: endOffset)
            return String(text[sIdx..<eIdx]).replacingOccurrences(of: "\n", with: " ")
        }
        return String(text.prefix(maxLen)).replacingOccurrences(of: "\n", with: " ")
    }

    private static func encodeJSON(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}
