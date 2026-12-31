#if os(macOS)
import CTinyASR
import Dispatch
import FindexKit
import Foundation

/// Errors thrown by `TinyASREngine` and `TinyASRLiveSession`.
public enum TinyASRError: Error, CustomStringConvertible {
    case modelsMissing([String])
    case loadFailed(String)
    case sessionFailed(String)

    public var description: String {
        switch self {
        case .modelsMissing(let names):
            "TinyASR models missing: \(names.joined(separator: ", "))"
        case .loadFailed(let reason):
            "TinyASR failed to load: \(reason)"
        case .sessionFailed(let reason):
            "TinyASR session error: \(reason)"
        }
    }
}

/// Helper to read Apple Silicon performance core count for optimal CPU SIMD parallelism.
private func performanceCoreCount() -> UInt32 {
    var count: Int32 = 0
    var size = MemoryLayout<Int32>.size
    if sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 {
        return UInt32(count)
    }
    let fallback = ProcessInfo.processInfo.activeProcessorCount
    return UInt32(max(1, min(fallback, 4)))
}

private final class RawPtrBox: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer?
    init(_ pointer: UnsafeMutableRawPointer?) { self.pointer = pointer }
}

/// GCD parallel-for callback matching `tinyasr_parallel_for` and `tinylid_parallel_for`.
private func gcdParallelFor(
    _ user: UnsafeMutableRawPointer?,
    _ count: Int,
    _ task: (@convention(c) (UnsafeMutableRawPointer?, Int) -> Void)?,
    _ ctx: UnsafeMutableRawPointer?
) {
    guard let task, count > 0 else { return }
    if count == 1 {
        task(ctx, 0)
        return
    }
    let ctxBox = RawPtrBox(ctx)
    DispatchQueue.concurrentPerform(iterations: count) { index in
        task(ctxBox.pointer, index)
    }
}

/// Word/token piece emitted by TinyASR JSON responses.
public struct TinyASRWord: Sendable, Equatable {
    public let text: String
    public let start: Double
    public let end: Double
    public let join: Bool

    public init(text: String, start: Double, end: Double, join: Bool = false) {
        self.text = text
        self.start = start
        self.end = end
        self.join = join
    }
}

/// Smart text joining and segmentation utilities for mixed Chinese / English TinyASR output.
public enum TinyASRFormatter {
    private static let leadingPunctuation: Set<Character> = [
        ",", ".", "!", "?", ";", ":", ")", "]", "}", "%",
        "，", "。", "！", "？", "；", "：", "、", "）", "】", "》", "”", "’", "…",
    ]
    private static let sentenceEnders: Set<Character> = [
        ".", "!", "?", "。", "！", "？",
    ]

    public static func isCJKOrFullwidth(_ ch: Character) -> Bool {
        ch.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0xF900...0xFAFF).contains(v)
                || (0x3000...0x303F).contains(v)
                || (0xFF00...0xFFEF).contains(v)
                || (0x20000...0x2FA1F).contains(v)
        }
    }

    /// Joins TinyASR pieces without inserting spurious spaces between CJK characters or before punctuation.
    public static func joinWords(_ words: [TinyASRWord]) -> String {
        var out = ""
        for word in words {
            let piece = word.text
            if piece.isEmpty { continue }
            if piece == "\n" || piece == "\n\n" {
                out += piece
                continue
            }
            let trimmed = piece.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if out.isEmpty || out.hasSuffix("\n") {
                out += trimmed
                continue
            }
            let first = trimmed.first!
            let last = out.last!
            let needsSpace: Bool
            if word.join || leadingPunctuation.contains(first) || last == "(" || last == "[" || last == "（" || last == "《" || last == "“" {
                needsSpace = false
            } else if isCJKOrFullwidth(last) && isCJKOrFullwidth(first) {
                needsSpace = false
            } else {
                needsSpace = true
            }
            if needsSpace { out += " " }
            out += trimmed
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Groups fine-grained word pieces into searchable timestamped sentences/clauses.
    public static func groupSegments(
        _ words: [TinyASRWord],
        maxDuration: Double = 18.0,
        maxCharacters: Int = 240
    ) -> [TranscriptSegment] {
        var segments: [TranscriptSegment] = []
        var bucket: [TinyASRWord] = []
        var currentLength = 0

        func flush() {
            guard !bucket.isEmpty else { return }
            let text = joinWords(bucket)
            if !text.isEmpty {
                let start = bucket.first!.start
                let end = max(start, bucket.last!.end)
                segments.append(TranscriptSegment(start: start, end: end, text: text))
            }
            bucket.removeAll(keepingCapacity: true)
            currentLength = 0
        }

        for word in words {
            let text = word.text
            if text.isEmpty { continue }
            if text == "\n" || text == "\n\n" {
                flush()
                continue
            }
            bucket.append(word)
            currentLength += text.count
            let duration = word.end - bucket.first!.start
            let endsSentence = text.trimmingCharacters(in: .whitespaces).last.map(sentenceEnders.contains) ?? false
            if endsSentence && (duration >= 1.5 || currentLength >= 18) {
                flush()
            } else if duration >= maxDuration || currentLength >= maxCharacters {
                flush()
            }
        }
        flush()
        return segments
    }

    static func parseWords(from raw: Any?) -> [TinyASRWord] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let text = item["text"] as? String else { return nil }
            let start = (item["start"] as? NSNumber)?.doubleValue ?? 0
            let end = (item["end"] as? NSNumber)?.doubleValue ?? start
            let join = (item["join"] as? Bool) ?? false
            return TinyASRWord(text: text, start: start, end: end, join: join)
        }
    }
}

/// Manages loaded TinyASR models (`zh`, `en`) and `tinylid` language identification on macOS.
///
/// Thread-safe: internal state and native model loads are guarded by `lock`.
public final class TinyASREngine: SpeechTranscriber, @unchecked Sendable {
    public let modelsDirectory: URL
    public let defaultLanguage: String

    private let lock = NSLock()
    private var loadedModels: [String: OpaquePointer] = [:]
    private var lidModel: OpaquePointer?
    private var lidAttempted = false
    private let threads: UInt32

    public init(modelsDirectory: URL = ModelFiles.installed, defaultLanguage: String = "zh") {
        self.modelsDirectory = modelsDirectory
        self.defaultLanguage = defaultLanguage == "en" ? "en" : "zh"
        self.threads = performanceCoreCount()
    }

    deinit {
        close()
    }

    public func close() {
        lock.withLock {
            for (_, ptr) in loadedModels {
                tinyasr_free(ptr)
            }
            loadedModels.removeAll()
            if let lid = lidModel {
                tinylid_free(lid)
                lidModel = nil
            }
            lidAttempted = false
        }
    }

    private func loadModelLocked(for lang: String) throws -> OpaquePointer {
        let key = lang.hasPrefix("en") ? "en" : "zh"
        if let existing = loadedModels[key] { return existing }
        let missing = ASRModelFiles.missing(in: modelsDirectory)
        if !missing.isEmpty {
            throw TinyASRError.modelsMissing(missing.map(\.localName))
        }
        let asrURL = ASRModelFiles.path(for: key == "en" ? ASRModelFiles.en : ASRModelFiles.zh, under: modelsDirectory)
        let vadURL = ASRModelFiles.path(for: ASRModelFiles.vad, under: modelsDirectory)
        var errBuf = [CChar](repeating: 0, count: 512)
        guard let ptr = asrURL.path.withCString({ asrPath in
            vadURL.path.withCString { vadPath in
                tinyasr_load_file(asrPath, vadPath, &errBuf, errBuf.count)
            }
        }) else {
            let msg = errBuf.withUnsafeBufferPointer {
                $0.baseAddress.map { String(cString: $0) } ?? "unknown error"
            }
            throw TinyASRError.loadFailed(msg)
        }
        tinyasr_set_parallel_for(ptr, gcdParallelFor, nil, threads)
        loadedModels[key] = ptr
        return ptr
    }

    private func loadLIDLocked() -> OpaquePointer? {
        if lidAttempted { return lidModel }
        lidAttempted = true
        let lidURL = ASRModelFiles.path(for: ASRModelFiles.lid, under: modelsDirectory)
        let vadURL = ASRModelFiles.path(for: ASRModelFiles.vad, under: modelsDirectory)
        guard let lidData = try? Data(contentsOf: lidURL), !lidData.isEmpty else { return nil }
        guard let model = lidData.withUnsafeBytes({ raw -> OpaquePointer? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return tinylid_load(base, raw.count)
        }) else { return nil }
        tinylid_set_parallel_for(model, gcdParallelFor, nil, threads)
        if let vadData = try? Data(contentsOf: vadURL), !vadData.isEmpty {
            _ = vadData.withUnsafeBytes { raw -> Int32 in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return tinylid_set_vad(model, base, raw.count)
            }
        }
        lidModel = model
        return model
    }

    /// Detects whether `samples` (16 kHz mono Float32) is predominantly `"zh"` or `"en"`.
    public func detectLanguage(in samples: [Float]) -> String {
        guard !samples.isEmpty else { return defaultLanguage }
        return lock.withLock {
            guard let lid = loadLIDLocked() else { return defaultLanguage }
            var langOut = [CChar](repeating: 0, count: 32)
            var prob: Float = 0
            let status = samples.withUnsafeBufferPointer { buf in
                "zh,en".withCString { candidates in
                    tinylid_detect(lid, buf.baseAddress, buf.count, candidates, &langOut, langOut.count, &prob)
                }
            }
            guard status == 1 else { return defaultLanguage }
            let code = langOut.withUnsafeBufferPointer {
                $0.baseAddress.map { String(cString: $0) } ?? ""
            }.lowercased()
            if code.hasPrefix("en") { return "en" }
            if code.hasPrefix("zh") { return "zh" }
            return defaultLanguage
        }
    }

    /// Starts an offline streaming file transcription backed by `tinyasr_file`.
    public func startStream(contextTitle: String?) throws -> any TranscriptStream {
        // Defer language detection and model selection until initial audio arrives.
        return TinyASRFileStream(engine: self, contextTitle: contextTitle)
    }

    /// Opens a low-latency live microphone recognition session for `"zh"` or `"en"`.
    public func startLiveSession(language: String, beam: UInt32 = 4, lowCPU: Bool = false) throws -> TinyASRLiveSession {
        let lang = language.lowercased().hasPrefix("en") ? "en" : "zh"
        return try lock.withLock {
            let model = try loadModelLocked(for: lang)
            var errBuf = [CChar](repeating: 0, count: 512)
            guard let session = lang.withCString({ cLang in
                tinyasr_session_new(model, cLang, nil, beam, lowCPU ? 1 : 0, &errBuf, errBuf.count)
            }) else {
                let msg = errBuf.withUnsafeBufferPointer {
                    $0.baseAddress.map { String(cString: $0) } ?? "unknown error"
                }
                throw TinyASRError.sessionFailed(msg)
            }
            return TinyASRLiveSession(pointer: session, language: lang)
        }
    }

    fileprivate func makeFileDecoder(language: String, contextTitle: String?, beam: UInt32 = 4) throws -> OpaquePointer {
        let lang = language.lowercased().hasPrefix("en") ? "en" : "zh"
        return try lock.withLock {
            let model = try loadModelLocked(for: lang)
            var errBuf = [CChar](repeating: 0, count: 512)
            guard let file = lang.withCString({ cLang in
                tinyasr_file_new(model, cLang, beam, &errBuf, errBuf.count)
            }) else {
                let msg = errBuf.withUnsafeBufferPointer {
                    $0.baseAddress.map { String(cString: $0) } ?? "unknown error"
                }
                throw TinyASRError.sessionFailed(msg)
            }
            if let title = contextTitle, !title.isEmpty {
                title.withCString { cTitle in
                    tinyasr_file_set_context(file, cTitle, nil, nil, 0)
                }
            }
            return file
        }
    }
}

/// Buffers the opening audio to detect language (`zh` vs `en`), then streams through `tinyasr_file`.
private final class TinyASRFileStream: TranscriptStream {
    private let engine: TinyASREngine
    private let contextTitle: String?
    /// 10 seconds at 16 kHz (~640 KB Float32): fast speech language detection without stalling audio decode.
    private let probeLimit = 16_000 * 10
    private var probeBuffer: [Float] = []
    private var decoder: OpaquePointer?
    private var language = "zh"
    private var words: [TinyASRWord] = []
    private var failed = false

    init(engine: TinyASREngine, contextTitle: String?) {
        self.engine = engine
        self.contextTitle = contextTitle
    }

    deinit {
        if let decoder { tinyasr_file_free(decoder) }
    }

    func push(_ samples: [Float]) {
        guard !failed, !samples.isEmpty else { return }
        if let decoder {
            pushToDecoder(decoder, samples)
            return
        }
        probeBuffer.append(contentsOf: samples)
        if probeBuffer.count >= probeLimit {
            try? activateDecoder()
        }
    }

    func finish() throws -> TranscriptResult {
        defer {
            if let ptr = decoder {
                tinyasr_file_free(ptr)
                decoder = nil
            }
        }
        if decoder == nil {
            guard !probeBuffer.isEmpty else {
                return TranscriptResult(language: engine.defaultLanguage, segments: [])
            }
            try activateDecoder()
        }
        guard let decoder else {
            return TranscriptResult(language: language, segments: [])
        }
        tinyasr_file_finish(decoder)
        drain(decoder)
        let segments = TinyASRFormatter.groupSegments(words)
        return TranscriptResult(language: language, segments: segments)
    }

    private func activateDecoder() throws {
        language = engine.detectLanguage(in: probeBuffer)
        do {
            let file = try engine.makeFileDecoder(language: language, contextTitle: contextTitle)
            decoder = file
            let buffered = probeBuffer
            probeBuffer.removeAll(keepingCapacity: false)
            pushToDecoder(file, buffered)
        } catch {
            failed = true
            probeBuffer.removeAll(keepingCapacity: false)
            throw error
        }
    }

    private func pushToDecoder(_ file: OpaquePointer, _ samples: [Float]) {
        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            tinyasr_file_push(file, base, buf.count)
        }
        drain(file)
    }

    private func drain(_ file: OpaquePointer) {
        while let raw = tinyasr_file_next(file) {
            let json = String(cString: raw)
            guard let data = json.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) else { continue }
            words.append(contentsOf: TinyASRFormatter.parseWords(from: parsed))
        }
    }
}

/// Update produced by a live microphone recognition session.
public struct LiveTranscriptUpdate: Sendable, Equatable {
    public let text: String
    public let committedText: String
    public let partialText: String
    public let endedTurn: Bool
    public let isFinal: Bool
}

/// Wraps a single `tinyasr_session` for streaming microphone recognition.
/// Not thread-safe: invoke from a single serial audio/recognition queue.
public final class TinyASRLiveSession {
    private var pointer: OpaquePointer?
    public let language: String
    private var committedWords: [TinyASRWord] = []
    private var partialWords: [TinyASRWord] = []

    fileprivate init(pointer: OpaquePointer, language: String) {
        self.pointer = pointer
        self.language = language
    }

    deinit {
        if let pointer { tinyasr_session_free(pointer) }
    }

    public func setContext(title: String? = nil, description: String? = nil, caption: String? = nil, score: Float = 0) {
        guard let pointer else { return }
        withOptionalCString(title) { cTitle in
            withOptionalCString(description) { cDesc in
                withOptionalCString(caption) { cCaption in
                    tinyasr_session_set_context(pointer, cTitle, cDesc, cCaption, score)
                }
            }
        }
    }

    public func push(_ samples: [Float]) -> LiveTranscriptUpdate? {
        guard let pointer, !samples.isEmpty else { return nil }
        let raw: UnsafePointer<CChar>? = samples.withUnsafeBufferPointer { buf in
            tinyasr_session_push(pointer, buf.baseAddress, buf.count)
        }
        guard let raw else { return nil }
        return consume(String(cString: raw), isFinal: false)
    }

    public func finish() -> LiveTranscriptUpdate {
        guard let pointer else {
            let committed = TinyASRFormatter.joinWords(committedWords)
            return LiveTranscriptUpdate(text: committed, committedText: committed, partialText: "", endedTurn: true, isFinal: true)
        }
        let raw = tinyasr_session_finish(pointer)
        defer {
            tinyasr_session_free(pointer)
            self.pointer = nil
        }
        if let raw {
            return consume(String(cString: raw), isFinal: true)
        }
        let committed = TinyASRFormatter.joinWords(committedWords)
        return LiveTranscriptUpdate(text: committed, committedText: committed, partialText: "", endedTurn: true, isFinal: true)
    }

    private func consume(_ json: String, isFinal: Bool) -> LiveTranscriptUpdate {
        var endedTurn = isFinal
        if let data = json.data(using: .utf8),
           let events = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for event in events {
                guard let type = event["type"] as? String else { continue }
                switch type {
                case "commit":
                    committedWords.append(contentsOf: TinyASRFormatter.parseWords(from: event["words"]))
                    partialWords.removeAll(keepingCapacity: true)
                case "replace":
                    committedWords = TinyASRFormatter.parseWords(from: event["words"])
                    partialWords.removeAll(keepingCapacity: true)
                case "partial":
                    var open = TinyASRFormatter.parseWords(from: event["open"])
                    let tail = TinyASRFormatter.parseWords(from: event["tail"])
                    open.append(contentsOf: tail)
                    partialWords = open
                case "eou":
                    if let p = (event["p"] as? NSNumber)?.doubleValue, p > 0.5 {
                        endedTurn = true
                    }
                default:
                    break
                }
            }
        }
        if isFinal { partialWords.removeAll(keepingCapacity: true) }
        let committed = TinyASRFormatter.joinWords(committedWords)
        let partial = isFinal ? "" : TinyASRFormatter.joinWords(partialWords)
        let combined = isFinal ? committed : TinyASRFormatter.joinWords(committedWords + partialWords)
        return LiveTranscriptUpdate(text: combined, committedText: committed, partialText: partial, endedTurn: endedTurn, isFinal: isFinal)
    }
}

private func withOptionalCString<R>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
    guard let string, !string.isEmpty else { return body(nil) }
    return string.withCString { body($0) }
}
#endif
