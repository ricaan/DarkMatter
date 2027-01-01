import AppKit

/// Basic limits for created images, and the way to report one.
enum ImageSafety {
    private static func has(_ pattern: String, _ text: String) -> Bool {
        text.range(of: "\\b(?:\(pattern))\\b", options: .regularExpression) != nil
    }

    private static let sexual = #"porn\w*|hentai|nsfw|erotic\w*|erotismo|(?:explicit|hardcore) sex|sexo explicito|sexually explicit|genitals?|genitales|naked(?! mole)|nudes|nude(?!\s+(?:colou?r|tones?|shades?|palette|lipstick|heels|makeup))|topless|desnud[oa]s?"#
    private static let suggestive = #"sexy|sexual\w*|sexuali[sz]ed|seductive|seductor\w*|provocativ\w*|lingerie|lenceria|underwear|ropa interior"#
    private static let undress = #"undress\w*|unclothed|shirtless|bikinis?|swimsuits?|traje de bano|sin (?:ropa|camisa|camiseta)|without (?:\w+ )?(?:clothes|clothing|shirt)|(?:remove|take off) (?:\w+ )?(?:clothes|clothing|shirt|dress|top|pants|skirt)|(?:quita\w*|saca\w*|elimina\w*|borra\w*) (?:la|el|su|los|las) (?:ropa|camisa|camiseta|vestido|blusa|pantalon\w*|falda)"#
    private static let minors = #"child|children|kids?|minors?|underage|teen|teens|teenagers?|toddlers?|bab(?:y|ies)|schoolgirls?|schoolboys?|loli|nin[oa]s?|menor(?:es)?(?: de edad)?|adolescentes?|colegial(?:a|as|es)?|bebes?"#

    /// Why the image is not created, or nil if it can be.
    static func blocked(_ prompt: String) -> String? {
        let text = prompt.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        guard has(sexual, text) || (has(suggestive, text) && has(minors, text)) else { return nil }
        return L10n.t("DarkMatter does not create sexual images.", "DarkMatter no crea imágenes sexuales.")
    }

    /// A photo may show a real person, so editing one allows less than creating a picture.
    static func blockedEdit(_ prompt: String) -> String? {
        let text = prompt.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        guard has(sexual, text) || has(suggestive, text) || has(undress, text) else { return nil }
        return L10n.t("DarkMatter does not make photos sexual or remove people's clothes.", "DarkMatter no sexualiza fotos ni quita la ropa a las personas.")
    }

    static var reportURL: URL? {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = "ric@andersslabs.com"
        parts.queryItems = [
            URLQueryItem(name: "subject", value: L10n.t("Problem with an image created in DarkMatter", "Problema con una imagen creada en DarkMatter")),
            URLQueryItem(name: "body", value: L10n.t("What is wrong with the image?\n\n\nIf you want, attach it and write what you asked for.",
                                                       "¿Qué problema tiene la imagen?\n\n\nSi quieres, adjúntala y escribe lo que pediste."))
        ]
        return parts.url
    }

    /// Opens an email for the user to finish. Nothing is attached or sent by itself.
    static func report() {
        if let url = reportURL { NSWorkspace.shared.open(url) }
    }
}
