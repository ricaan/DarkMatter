import Foundation

/// A message that only asks for a picture goes straight to the image model. Opening the chat model just to rewrite the
/// request took longer than the picture, and on a small Mac it had to leave memory again before the picture could start.
struct DirectImage: Equatable {
    /// What to draw, in the user's words.
    let prompt: String
    let inSpanish: Bool
    /// Changes the last picture of the chat instead of creating one.
    var isEdit = false

    /// Nil when the chat model has to read the message: other work, a size, several pictures or something said before.
    /// - Parameter earlier: the user's previous messages, oldest first. "Make the image" means the last one they asked for.
    static func read(_ text: String, earlier: [String] = []) -> DirectImage? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count <= 400, !clean.contains("\n"), AgentStore.promptRequestsImageGen(clean),
              let match = clean.wholeMatch(of: request) else { return nil }
        let verb = match.output.verb.lowercased()
        let inSpanish = !["make", "create", "generate", "draw", "render"].contains(verb)
        let article = match.output.article?.lowercased() ?? ""
        let noun = String(match.output.noun)
        var rest = match.output.rest.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        // "…, please" and "… now" say nothing about the picture.
        while let end = rest.firstRange(of: closing) { rest.removeSubrange(end) }
        if rest.isEmpty {
            return earlier.reversed().lazy.compactMap { read($0) }.first.map { DirectImage(prompt: $0.prompt, inSpanish: inSpanish) }
        }
        guard !rest.contains(needsTheChatModel) else { return nil }
        // "The darker picture" changes one that exists; "the picture of a cat" is a new one.
        if ["la", "el", "the"].contains(article), rest.firstMatch(of: subject) == nil { return nil }
        return DirectImage(prompt: "\(noun) \(rest)", inSpanish: inSpanish)
    }

    /// A message that only asks to change a photo. Nil when the chat model has to read it.
    static func edit(_ text: String) -> DirectImage? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count <= 400, !clean.contains("\n"), let match = clean.wholeMatch(of: editRequest),
              clean.contains(photoNoun), !clean.contains(notAnEdit), !clean.contains(placesThePhoto) else { return nil }
        // "Edit this photo" does not say what to change.
        let rest = String(match.output.rest).replacing(photoNoun, with: "").replacing(smallWords, with: "")
        guard rest.contains(where: \.isLetter) else { return nil }
        return DirectImage(prompt: clean, inSpanish: !["edit", "retouch", "modify", "add", "remove", "erase", "replace", "change", "put"].contains(match.output.verb.lowercased()), isEdit: true)
    }

    /// Whether the chat model may need the tool to change a picture that is already in the chat.
    static func mentionsEdit(_ text: String) -> Bool { text.contains(editVerb) }

    /// The name of an edited photo: "beach.heic" gives "beach-edit.png".
    static func editName(of photo: String?) -> String {
        let base = photo.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? "image"
        return base.replacing(#/-edit(?:-\d+)?$/#, with: "") + "-edit.png"
    }

    /// The same name, or the next free one.
    static func freeName(_ name: String, in folder: URL) -> String {
        let base = (name as NSString).deletingPathExtension, type = (name as NSString).pathExtension
        var free = name, count = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(free).path) {
            free = "\(base)-\(count).\(type)"
            count += 1
        }
        return free
    }

    /// A short name from what was asked, without writing over another file.
    func fileName(in folder: URL) -> String {
        let skip: Set<String> = ["imagen", "foto", "fotografia", "dibujo", "ilustracion", "image", "picture", "photo", "drawing", "illustration",
                                 "de", "del", "la", "el", "los", "las", "un", "una", "con", "en", "y", "of", "a", "an", "the", "with", "in", "and"]
        let words = prompt.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init).filter { !skip.contains($0) }
        let base = words.isEmpty ? "image" : String(words.prefix(4).joined(separator: "-").prefix(40))
        return Self.freeName(base + ".png", in: folder)
    }

    var done: String {
        if isEdit { return inSpanish ? "Aquí está tu foto editada." : "Here is your edited photo." }
        return inSpanish ? "Aquí está tu imagen." : "Here is your image."
    }
    var failed: String {
        if isEdit { return inSpanish ? "No pude editar la foto." : "I could not edit the photo." }
        return inSpanish ? "No pude crear la imagen." : "I could not create the image."
    }

    nonisolated(unsafe) private static let editRequest = #/
        (?:(?:hola|hey|hi|ok|oye|ahora|now|por\ favor|please|puedes|podr[ií]as|can\ you|could\ you|quiero\ que\ me|quiero\ que)[,\s]+)*
        (?<verb>ed[ií]ta(?:r|me|la|le)?|modif[ií]ca(?:r|me|la|le)?|ret[oó]ca(?:r|me|la|le)?|agr[eé]ga(?:r|me|le)?|a[ñn][aá]d[ei](?:r|me|le)?|p[oó]n(?:er|me|le)?|qu[ií]ta(?:r|me|le)?|
        elim[ií]na(?:r|me|le)?|b[oó]rra(?:r|me|le)?|c[aá]mbia(?:r|me|le)?|reempl[aá]za(?:r|me|le)?|edit|retouch|modify|add|remove|erase|replace|change|put)\b
        (?<rest>.*)
        /#.ignoresCase()
    nonisolated(unsafe) private static let editVerb = #/
        \b(?:ed[ií]ta|modif[ií]ca|ret[oó]ca|agr[eé]ga|a[ñn][aá]d[ei]|p[oó]n|qu[ií]ta|elim[ií]na|b[oó]rra|c[aá]mbia|reempl[aá]za|edit|retouch|modify|add|remove|erase|replace|change|put|hazl[ao]|make\ it)
        /#.ignoresCase()
    nonisolated(unsafe) private static let photoNoun = #/\b(?:fotos?|im[aá]gen(?:es)?|fotograf[ií]as?|photos?|pictures?|images?)\b/#.ignoresCase()
    nonisolated(unsafe) private static let smallWords = #/\b(?:est[ae]|es[ae]|la|el|mi|una?|de|me|this|that|the|my|an?|por\ favor|please)\b/#.ignoresCase()
    /// "Add this photo to my notes" moves the photo and changes nothing in it.
    nonisolated(unsafe) private static let placesThePhoto = #/
        \b(?:agr[eé]ga(?:r|me)?|a[ñn][aá]d[ei](?:r|me)?|p[oó]n(?:er|me)?|add|put)\s+(?:est[ae]|es[ae]|la|mi|this|that|the|my)\s+(?:foto|imagen|fotograf[ií]a|photo|picture|image)\b
        /#.ignoresCase()
    /// Work with files or exact sizes, which the image model cannot do.
    nonisolated(unsafe) private static let notAnEdit = #/
        \b(?:svg|html|css|pdf|pptx?|docx?|word|web|p[aá]gina|sitio|website|page|archivos?|files?|carpeta|folder|c[oó]digo|code|apps?|presentaci[oó]n|presentation|slides?|documento|document|
        proyecto|project|nombre|name|rename|busca|search|luego|despu[eé]s|then|afterwards|gu[aá]rdal[ao]|save|tama[ñn]o|size|resize|recorta\w*|crop|formato|format|convi[eé]rt\w*|convert|
        png|jpe?g|heic|gira\w*|rotate|\d+\s*[x×]\s*\d+|\d+\s*(?:px|p[ií]xeles|pixels))\b
        /#.ignoresCase()

    nonisolated(unsafe) private static let request = #/
        (?:(?:hola|hey|hi|ok|oye|ahora|now|por\ favor|please|puedes|podr[ií]as|can\ you|could\ you|quiero\ que\ me|quiero\ que)[,\s]+)*
        (?<verb>gen[eé]r[aá](?:r|me|rme)?|cr[eé][aá](?:r|me|rme)?|haz(?:me)?|hacer(?:me)?|dib[uú]ja(?:r|me|rme)?|make|create|generate|draw|render)\s+
        (?:me\s+)?
        (?:(?<article>una?|la|el|otra|otro|an?|the|another)\s+)?
        (?<noun>imagen|foto|fotograf[ií]a|dibujo|ilustraci[oó]n|image|picture|photo|drawing|illustration)\b
        (?<rest>.*)
        /#.ignoresCase()

    nonisolated(unsafe) private static let subject = #/^(?:de|del|of)\b/#.ignoresCase()
    nonisolated(unsafe) private static let closing = #/(?:^|[\s,]+)(?:por\ favor|please|ahora(?:\ mismo)?|ya|now|otra\ vez|de\ nuevo|again)$/#.ignoresCase()
    nonisolated(unsafe) private static let needsTheChatModel = #/
        \b(?:docker|podman|iso|disk|disco|contenedor|container|svg|html|css|pdf|pptx?|docx?|word|web|p[aá]gina|sitio|website|page|archivo|file|carpeta|folder|c[oó]digo|code|apps?|
        presentaci[oó]n|presentation|slides?|documento|document|proyecto|project|diagrama?|gr[aá]fic[ao]|chart|flowchart|tabla|table|esquema|
        busca|search|luego|despu[eé]s|then|afterwards|gu[aá]rdal[ao]|save|p[oó]nl[ao]|adjunt[ao]s?|attached|anterior|previous|antes|before|above|
        es[oa]s?|est[oa]s?|that|this|these|those|it|lo\ que|hablamos|mism[ao]|same|\d+\s*[x×]\s*\d+|\d+\s*(?:px|p[ií]xeles|pixels))\b
        /#.ignoresCase()
}
