// File kinds, the file system and metadata on macOS: Uniform Type Identifiers, the screenshot xattr, iCloud placeholders,
// Spotlight's page counts and durations. Platform/Portable has the same names for Linux and Windows.
#if canImport(UniformTypeIdentifiers)
import CoreGraphics
import CoreServices
import Foundation
import UniformTypeIdentifiers

extension Rules {
    public static func classify(_ url: URL, type: UTType?, options: IndexOptions) -> Classification {
        let ext = url.pathExtension.lowercased()
        if options.excludedExtensions.contains(ext) { return .skip("excluded type") }
        if protectedExtensions.contains(ext) { return .skip("copy-protected") }
        // .ts / .mts are usually TypeScript, which Spotlight calls MPEG-2 video. Only a real transport stream is video.
        if ext == "ts" || ext == "mts" || ext == "m2ts" {
            // The look inside would download a cloud placeholder; the crawl leaves placeholders alone anyway.
            if FileSystem.info(of: url.path)?.dataless == true { return .skip("in the cloud, not downloaded") }
            if isMPEGTransportStream(url) { return .index(.video) }
            return options.includeCode ? .index(.doc) : .skip("code or data file")
        }
        if docExtensions.contains(ext) { return .index(.doc) }
        if codeExtensions.contains(ext) { return options.includeCode ? .index(.doc) : .skip("code or data file") }
        guard let type else { return .ignore }
        if type.conforms(to: .sourceCode) || type.conforms(to: .script) {
            return options.includeCode ? .index(.doc) : .skip("code or data file")
        }
        if type.conforms(to: .pdf) { return .index(.pdf) }
        if type.conforms(to: .image) { return .index(isScreenshot(url) ? .screenshot : .image) }
        if type.conforms(to: .movie) { return .index(.video) }
        if type.conforms(to: .audio) { return .index(.audio) }
        return .ignore
    }

    /// What the crawl asks, with the type among the file's resource values.
    static func classify(_ url: URL, values: URLResourceValues?, options: IndexOptions) -> Classification {
        classify(url, type: values?.contentType, options: options)
    }

    private static let fastImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "tif", "bmp", "avif", "jxl", "svg",
        "raw", "dng", "cr2", "cr3", "nef", "arw", "rw2", "orf", "raf", "ico", "icns", "psd",
    ]
    private static let fastVideoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "wmv", "flv", "mpg", "mpeg", "3gp", "hevc",
    ]
    private static let fastAudioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "wav", "flac", "aiff", "aif", "ogg", "opus", "alac", "caf", "m4r",
    ]

    /// Fast extension-first classifier used by the macOS `getattrlistbulk` crawler to avoid per-file
    /// LaunchServices / `URLResourceKey.contentTypeKey` queries. Falls back to `UTType` only for unknown extensions.
    static func classifyFast(_ url: URL, options: IndexOptions) -> Classification {
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty { return .ignore }
        if options.excludedExtensions.contains(ext) { return .skip("excluded type") }
        if protectedExtensions.contains(ext) { return .skip("copy-protected") }
        if ext == "ts" || ext == "mts" || ext == "m2ts" {
            if isMPEGTransportStream(url) { return .index(.video) }
            return options.includeCode ? .index(.doc) : .skip("code or data file")
        }
        if docExtensions.contains(ext) { return .index(.doc) }
        if codeExtensions.contains(ext) { return options.includeCode ? .index(.doc) : .skip("code or data file") }
        if ext == "pdf" { return .index(.pdf) }
        if fastImageExtensions.contains(ext) { return .index(isScreenshot(url) ? .screenshot : .image) }
        if fastVideoExtensions.contains(ext) { return .index(.video) }
        if fastAudioExtensions.contains(ext) { return .index(.audio) }
        return classify(url, type: UTType(filenameExtension: ext), options: options)
    }

    /// Whether a change the folder watcher reports at `path` can change what's indexed: a folder (created, moved or
    /// removed with what's in it), or a file of a type the crawl indexes that isn't inside a bundle (which the crawl
    /// skips whole). A database rewritten every few seconds asked for a full sync each time, which found nothing new
    /// and took minutes on a big folder: MongoDB's diagnostic.data on the Desktop kept the helper busy all day.
    public static func changeMayMatter(_ path: String, isFolder: Bool, excludedExtensions: Set<String>) -> Bool {
        let url = URL(fileURLWithPath: path)
        // Only folders with an extension can be bundles, so most changes ask the file system nothing.
        var folder = isFolder ? url : url.deletingLastPathComponent()
        while folder.path != "/" {
            if !folder.pathExtension.isEmpty,
               (try? folder.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true {
                return false
            }
            folder.deleteLastPathComponent()
        }
        if isFolder { return true }
        var options = IndexOptions()
        options.excludedExtensions = excludedExtensions
        if case .index = classify(url, type: UTType(filenameExtension: url.pathExtension), options: options) {
            return true
        }
        return false
    }

    /// macOS's screenshot marker, an extended attribute that survives moves and copies.
    static func hasScreenshotMarker(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
    }
}

enum FileSystem {
    /// What the crawl asks of each URL. Not iCloud's download status: in a File Provider folder (iCloud Drive, Google
    /// Drive, OneDrive…) that's a round trip to the provider for every entry, about 1.2 ms against 0.02 ms without, which
    /// made a sync over a few hundred thousand entries take ten minutes. A file that isn't downloaded is `dataless`
    /// (`info`) on every macOS Findex runs on.
    static let crawlKeys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentTypeKey]

    /// An app, a framework, a library bundle: one thing to the Finder, skipped whole.
    static func isPackage(_ url: URL, _ values: URLResourceValues?) -> Bool {
        values?.isPackage == true
    }

    /// The file's own facts, without following a link. `dataless`: a placeholder ("Optimize Mac Storage", File Providers)
    /// whose contents would be downloaded on read.
    static func info(of path: String) -> FileInfo? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return FileInfo(isRegular: (info.st_mode & S_IFMT) == S_IFREG, size: Int64(info.st_size),
                        mtime: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9,
                        inode: UInt64(info.st_ino), device: UInt64(bitPattern: Int64(info.st_dev)),
                        dataless: info.st_flags & 0x4000_0000 != 0)   // SF_DATALESS
    }

    /// The folder opens for listing (macOS's Files and Folders privacy says no here, and may ask first). Cheaper than
    /// listing it: a cloud folder's top level can hold thousands of entries the provider answers for one by one.
    static func canList(_ path: String) -> Bool {
        guard let dir = opendir(path) else { return false }
        closedir(dir)
        return true
    }

    /// High-speed macOS directory entry returned by `getattrlistbulk(2)` in a single syscall (no per-file `lstat`).
    struct BulkEntry: Sendable {
        let name: String
        let path: String
        let isDir: Bool
        let isRegular: Bool
        let size: Int64
        let mtime: Double
        let inode: UInt64
        let device: UInt64
        let dataless: Bool
    }

    /// Lists direct non-hidden entries of `dirPath` via `getattrlistbulk(2)` in a single buffered syscall loop.
    /// Avoids per-file `lstat` and Foundation `URLResourceValues` overhead (20–50× faster on large trees).
    static func listDirectoryBulk(_ dirPath: String, skipHidden: Bool = true) -> (entries: [BulkEntry], hasCacheTag: Bool, isProjectRoot: Bool)? {
        let fd = open(dirPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var attrs = attrlist()
        attrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrs.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
            | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_MODTIME)
            | attrgroup_t(ATTR_CMN_FLAGS)
            | attrgroup_t(ATTR_CMN_FILEID)
            | attrgroup_t(ATTR_CMN_DEVID)
        attrs.fileattr = attrgroup_t(ATTR_FILE_DATALENGTH)

        let bufSize = 128 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
        defer { buffer.deallocate() }

        var entries: [BulkEntry] = []
        var hasCacheTag = false
        var isProjectRoot = false
        let basePrefix = dirPath == "/" ? "/" : (dirPath.hasSuffix("/") ? dirPath : dirPath + "/")
        let markers = Set(Rules.projectMarkers)
        let projBundles = Rules.projectBundleExtensions

        while true {
            let count = getattrlistbulk(fd, &attrs, buffer, bufSize, 0)
            if count <= 0 { break }
            var ptr = buffer
            for _ in 0..<count {
                let recordLen = Int(ptr.loadUnaligned(as: UInt32.self))
                guard recordLen >= 4 else { break }
                var cur = ptr + 4
                let returned = cur.loadUnaligned(as: attribute_set_t.self)
                cur += MemoryLayout<attribute_set_t>.size

                var name = ""
                if returned.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 {
                    let ref = cur.loadUnaligned(as: attrreference_t.self)
                    let namePtr = cur + Int(ref.attr_dataoffset)
                    name = String(cString: namePtr.assumingMemoryBound(to: CChar.self))
                    cur += MemoryLayout<attrreference_t>.size
                }
                var dev: UInt64 = 0
                if returned.commonattr & attrgroup_t(ATTR_CMN_DEVID) != 0 {
                    dev = UInt64(bitPattern: Int64(cur.loadUnaligned(as: dev_t.self)))
                    cur += MemoryLayout<dev_t>.size
                }
                var objType: UInt32 = 0
                if returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
                    objType = cur.loadUnaligned(as: UInt32.self)
                    cur += MemoryLayout<UInt32>.size
                }
                var mtime = 0.0
                if returned.commonattr & attrgroup_t(ATTR_CMN_MODTIME) != 0 {
                    let ts = cur.loadUnaligned(as: timespec.self)
                    mtime = Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
                    cur += MemoryLayout<timespec>.size
                }
                var flags: UInt32 = 0
                if returned.commonattr & attrgroup_t(ATTR_CMN_FLAGS) != 0 {
                    flags = cur.loadUnaligned(as: UInt32.self)
                    cur += MemoryLayout<UInt32>.size
                }
                var inode: UInt64 = 0
                if returned.commonattr & attrgroup_t(ATTR_CMN_FILEID) != 0 {
                    inode = cur.loadUnaligned(as: UInt64.self)
                    cur += MemoryLayout<UInt64>.size
                }
                var size: Int64 = 0
                if returned.fileattr & attrgroup_t(ATTR_FILE_DATALENGTH) != 0 {
                    size = cur.loadUnaligned(as: off_t.self)
                }

                ptr += recordLen
                guard !name.isEmpty else { continue }
                if name == "CACHEDIR.TAG" && objType == fsobj_type_t(VREG.rawValue) { hasCacheTag = true }
                if !isProjectRoot {
                    if markers.contains(name) {
                        isProjectRoot = true
                    } else if let dot = name.lastIndex(of: ".") {
                        let ext = name[name.index(after: dot)...].lowercased()
                        if projBundles.contains(ext) { isProjectRoot = true }
                    }
                }
                if skipHidden && name.hasPrefix(".") { continue }
                let isDir = objType == fsobj_type_t(VDIR.rawValue)
                let isRegular = objType == fsobj_type_t(VREG.rawValue)
                entries.append(BulkEntry(
                    name: name,
                    path: basePrefix + name,
                    isDir: isDir,
                    isRegular: isRegular,
                    size: size,
                    mtime: mtime,
                    inode: inode,
                    device: dev,
                    dataless: (flags & 0x4000_0000) != 0
                ))
            }
        }
        return (entries, hasCacheTag, isProjectRoot)
    }

    /// A git that's really installed (Xcode's, the command line tools', Homebrew's). /usr/bin/git on a Mac without the
    /// developer tools only asks to install them.
    static let git: String? = {
        var candidates: [String] = []
        if let developer = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link") {
            candidates.append(developer + "/usr/bin/git")
        }
        candidates += ["/Library/Developer/CommandLineTools/usr/bin/git",
                       "/Applications/Xcode.app/Contents/Developer/usr/bin/git", "/opt/homebrew/bin/git",
                       "/usr/local/bin/git"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()
}

extension Estimator {
    static func pages(of path: String) -> Int {
        if let pages = spotlight(path, kMDItemNumberOfPages), pages > 0 { return Int(pages) }
        return CGPDFDocument(URL(fileURLWithPath: path) as CFURL)?.numberOfPages ?? 1
    }

    static func duration(of path: String) -> Double {
        if let seconds = spotlight(path, kMDItemDurationSeconds), seconds > 0 { return seconds }
        return MediaInfo.duration(of: URL(fileURLWithPath: path)) ?? 0
    }

    private static func spotlight(_ path: String, _ attribute: CFString) -> Double? {
        guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString) else { return nil }
        return (MDItemCopyAttribute(item, attribute) as? NSNumber)?.doubleValue
    }
}
#endif
