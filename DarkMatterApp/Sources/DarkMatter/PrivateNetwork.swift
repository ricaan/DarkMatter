import Foundation

/// macOS keeps a copy on disk of what an app sends and receives. Here that would be searches, messages to the cloud
/// and answers, and it would outlive the chats the user deletes.
enum PrivateNetwork {
    /// For searches and pages: cookies and copies last only while DarkMatter is open.
    static let web = URLSession(configuration: .ephemeral)

    /// Call it when the app opens, before anything uses the network.
    static func start() {
        if Bundle.main.bundleIdentifier == "com.darkmatter.studio" { eraseFiles(of: "com.darkmatter.studio", library: URL.libraryDirectory) }
        keepNothingOnDisk()
    }

    /// Erasing the cache the usual way leaves large answers as loose files, and the list of sites visited.
    static func eraseFiles(of app: String, library: URL) {
        let cache = library.appendingPathComponent("Caches/\(app)")
        let files = ["fsCachedData", "Cache.db", "Cache.db-wal", "Cache.db-shm"].map { cache.appendingPathComponent($0) }
        for file in files + [library.appendingPathComponent("HTTPStorages/\(app)")] { try? FileManager.default.removeItem(at: file) }
    }

    /// Stops keeping those copies, and erases the ones and the cookies that earlier versions left.
    static func keepNothingOnDisk(cache: URLCache = .shared, cookies: HTTPCookieStorage = .shared) {
        cache.removeAllCachedResponses()
        cache.diskCapacity = 0
        cache.memoryCapacity = 0
        cookies.removeCookies(since: .distantPast)
    }
}
