import Foundation

/// The Telegram TinyASR model files used for optional on-device speech recognition (Apache-2.0):
/// pinned to a single revision of `TelegramMessenger/TinyASR` on Hugging Face.
///
/// Files are downloaded as `.gz`, verified by SHA-256 against the LFS digest, then atomically gunzipped
/// into `<modelsDir>/tinyasr/<localName>`.
public enum ASRModelFiles {
    public static let repository = "TelegramMessenger/TinyASR"
    public static let revision = "0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239"
    public static let subdirectory = "tinyasr"

    public struct File: Sendable, Equatable {
        /// Path relative to `models/` in the Hugging Face repository (e.g. `"zh.tzf.gz"`).
        public let remoteName: String
        /// Decompressed file name saved in `<modelsDir>/tinyasr/` (e.g. `"zh.tzf"`).
        public let localName: String
        /// Compressed download size in bytes.
        public let bytes: Int64
        /// SHA-256 hex digest of the compressed `.gz` file.
        public let sha256: String

        /// Builds a `ModelFiles.File` descriptor compatible with `FileFetcher`.
        public var fetcherDescriptor: ModelFiles.File {
            ModelFiles.File(name: remoteName, bytes: bytes, sha256: sha256)
        }

        /// Download URL on a given mirror base URL (or template containing `{file}`).
        public func url(baseURL rawBase: String) -> URL? {
            let trimmed = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.contains("{file}") {
                let expanded = trimmed.replacingOccurrences(of: "{file}", with: remoteName)
                guard let parsed = URL(string: expanded),
                      let scheme = parsed.scheme?.lowercased(),
                      scheme == "http" || scheme == "https",
                      parsed.host != nil else { return nil }
                return parsed
            }
            guard let parsed = URL(string: trimmed),
                  let scheme = parsed.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  parsed.host != nil else { return nil }
            let clean = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if parsed.path.isEmpty || parsed.path == "/" {
                return URL(string: "\(clean)/\(repository)/resolve/\(revision)/models/\(remoteName)")
            }
            if parsed.path.hasSuffix("/\(remoteName)") {
                return parsed
            }
            return URL(string: "\(clean)/\(remoteName)")
        }
    }

    public static let vad = File(
        remoteName: "silero_vad.onnx.gz",
        localName: "silero_vad.onnx",
        bytes: 1_936_861,
        sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13"
    )
    public static let lid = File(
        remoteName: "tinylid.bin.gz",
        localName: "tinylid.bin",
        bytes: 3_877_996,
        sha256: "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876"
    )
    public static let zh = File(
        remoteName: "zh.tzf.gz",
        localName: "zh.tzf",
        bytes: 37_248_428,
        sha256: "533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59"
    )
    public static let en = File(
        remoteName: "en-ru-uk.tzf.gz",
        localName: "en-ru-uk.tzf",
        bytes: 33_400_935,
        sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"
    )

    public static let all = [vad, lid, zh, en]
    public static let totalBytes: Int64 = all.reduce(0) { $0 + $1.bytes }

    /// Directory containing decompressed TinyASR runtime files under `modelsDir`.
    public static func directory(under modelsDir: URL = ModelFiles.installed) -> URL {
        modelsDir.appendingPathComponent(subdirectory)
    }

    public static func path(for file: File, under modelsDir: URL = ModelFiles.installed) -> URL {
        directory(under: modelsDir).appendingPathComponent(file.localName)
    }

    /// Files whose decompressed local copy is not present yet.
    public static func missing(in modelsDir: URL = ModelFiles.installed) -> [File] {
        let dir = directory(under: modelsDir)
        return all.filter { file in
            let url = dir.appendingPathComponent(file.localName)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
                return true
            }
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
            return size <= 0
        }
    }

    public static func isReady(in modelsDir: URL = ModelFiles.installed) -> Bool {
        missing(in: modelsDir).isEmpty
    }

    /// Bytes currently present on disk for completed files and `.partial` downloads (compressed-scale estimate).
    public static func bytesOnDisk(in modelsDir: URL = ModelFiles.installed) -> Int64 {
        let dir = directory(under: modelsDir)
        let missingSet = Set(missing(in: modelsDir).map(\.remoteName))
        var total: Int64 = 0
        for file in all {
            if !missingSet.contains(file.remoteName) {
                total += file.bytes
            } else {
                let partial = dir.appendingPathComponent(file.remoteName + ".partial")
                total += min(file.bytes, FileFetcher.size(of: partial))
            }
        }
        return total
    }

    /// Decompresses a verified `.gz` file atomically to `destination` using `/usr/bin/gunzip`.
    public static func gunzip(from source: URL, to destination: URL) throws {
        let parent = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let temp = parent.appendingPathComponent(destination.lastPathComponent + ".tmp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }

        guard FileManager.default.createFile(atPath: temp.path, contents: nil) else {
            throw NSError(domain: "ASRModelFiles", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Cannot create temporary file \(temp.lastPathComponent)"])
        }
        let outHandle = try FileHandle(forWritingTo: temp)
        let errPipe = Pipe()
        let process = Process()
        #if os(macOS)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        #else
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        #endif
        #if os(macOS)
        process.arguments = ["-c", source.path]
        #else
        process.arguments = ["gunzip", "-c", source.path]
        #endif
        process.standardOutput = outHandle
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        try? outHandle.close()
        guard process.terminationStatus == 0 else {
            let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "ASRModelFiles", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: errText.isEmpty ? "gunzip failed" : errText])
        }
        let finalSize = FileFetcher.size(of: temp)
        guard finalSize > 0 else {
            throw NSError(domain: "ASRModelFiles", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Decompressed file is empty: \(destination.lastPathComponent)"])
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temp, to: destination)
    }
}
