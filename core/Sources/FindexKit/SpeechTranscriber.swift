import Foundation

/// A sentence or phrase produced by offline speech transcription with timestamps in seconds.
public struct TranscriptSegment: Sendable, Equatable {
    public let start: Double
    public let end: Double
    public let text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// Complete offline transcription output for an audio file or video soundtrack.
public struct TranscriptResult: Sendable, Equatable {
    public let language: String
    public let segments: [TranscriptSegment]

    public init(language: String, segments: [TranscriptSegment]) {
        self.language = language
        self.segments = segments
    }

    public var totalCharacters: Int {
        segments.reduce(0) { $0 + $1.text.count }
    }
}

/// A streaming sink fed contiguous, non-overlapping 16 kHz mono Float32 PCM chunks during a single decode pass.
public protocol TranscriptStream: AnyObject {
    func push(_ samples: [Float])
    func finish() throws -> TranscriptResult
}

/// Pluggable speech-to-text engine used by `Indexer` when `IndexOptions.transcribeAudio` is enabled.
public protocol SpeechTranscriber: AnyObject, Sendable {
    func startStream(contextTitle: String?) throws -> any TranscriptStream
    func close()
}
