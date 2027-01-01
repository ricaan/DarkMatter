import AppKit

/// Pictures shown in the chat, so a row that is drawn again does not read and decode its file again. macOS empties it when memory runs low.
@MainActor
enum ChatImageCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    /// The date and size are part of the key: the agent can write a new picture over the old one.
    static func image(at path: String) -> NSImage? {
        guard let info = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let date = (info[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        return cached("\(path)|\(date)|\(info[.size] ?? 0)") { NSImage(contentsOfFile: path) }
    }

    static func thumbnail(_ file: ChatAttachment) -> NSImage? {
        guard let data = file.thumbnailData else { return nil }
        return cached("\(file.id)|\(data.count)") { NSImage(data: data) }
    }

    private static func cached(_ key: String, load: () -> NSImage?) -> NSImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard let image = load() else { return nil }
        let pixels = image.representations.map { $0.pixelsWide * $0.pixelsHigh }.max() ?? 0
        cache.setObject(image, forKey: key as NSString, cost: pixels * 4)
        return image
    }
}
