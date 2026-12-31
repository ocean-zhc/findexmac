import AppKit
import UniformTypeIdentifiers

/// Two-tier icon cache keeping `@MainActor` free of repeated `NSWorkspace.shared.icon(forFile:)` IPC calls:
/// - Common file extensions resolve via `UTType` into an in-memory dictionary (<1 µs hit).
/// - Directories, `.app` bundles, and custom paths cache in an `NSCache` fetched asynchronously when needed.
final class IconCache {
    static let shared = IconCache()
    private let lock = NSLock()
    private var byExtension: [String: NSImage] = [:]
    private let byPath = NSCache<NSString, NSImage>()
    private let folderIcon: NSImage
    private let genericIcon: NSImage

    private init() {
        byPath.countLimit = 512
        folderIcon = NSWorkspace.shared.icon(for: .folder)
        genericIcon = NSWorkspace.shared.icon(for: .data)
    }

    /// Synchronous fast path (<1 µs for known extensions and folders; never calls `icon(forFile:)` on main thread).
    func icon(for url: URL, isDirectory: Bool = false) -> NSImage {
        if isDirectory {
            let ext = url.pathExtension.lowercased()
            if ext == "app" {
                if let cached = byPath.object(forKey: url.path as NSString) { return cached }
                return genericIcon
            }
            return folderIcon
        }
        if let cached = byPath.object(forKey: url.path as NSString) { return cached }
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return genericIcon }
        if ext == "app" { return genericIcon }
        if let cached = lock.withLock({ byExtension[ext] }) { return cached }
        let image = UTType(filenameExtension: ext).map { NSWorkspace.shared.icon(for: $0) } ?? genericIcon
        lock.withLock { byExtension[ext] = image }
        return image
    }

    /// Async lookup for custom app icons or path-specific icons without blocking scrolling.
    func loadIcon(for url: URL) async -> NSImage {
        let key = url.path as NSString
        if let cached = byPath.object(forKey: key) { return cached }
        let path = url.path
        let image = await Task.detached(priority: .utility) {
            NSWorkspace.shared.icon(forFile: path)
        }.value
        byPath.setObject(image, forKey: key)
        return image
    }

    /// Crisp icon for an `.app` bundle (cached in `byPath` and prewarmed on startup via `prefetchAppIcons`).
    func appIcon(for url: URL) -> NSImage {
        let key = url.path as NSString
        if let cached = byPath.object(forKey: key) { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        byPath.setObject(image, forKey: key)
        return image
    }

    func prefetchAppIcons(_ urls: [URL]) {
        let missing = urls.filter { byPath.object(forKey: $0.path as NSString) == nil }.map(\.path)
        guard !missing.isEmpty else { return }
        Task.detached(priority: .utility) {
            var loaded: [(NSString, NSImage)] = []
            loaded.reserveCapacity(missing.count)
            for path in missing {
                loaded.append((path as NSString, NSWorkspace.shared.icon(forFile: path)))
            }
            await MainActor.run {
                for (key, img) in loaded {
                    IconCache.shared.byPath.setObject(img, forKey: key)
                }
            }
        }
    }

    func clear() {
        byPath.removeAllObjects()
    }
}
