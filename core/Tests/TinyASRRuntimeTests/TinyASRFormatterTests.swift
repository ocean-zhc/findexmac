import Foundation
import Testing
@testable import TinyASRRuntime

@Suite struct TinyASRFormatterTests {
    @Test func joinsChineseAndEnglishWithoutExtraCJKSpaces() {
        let words = [
            TinyASRWord(text: "今", start: 0.0, end: 0.2),
            TinyASRWord(text: "天", start: 0.2, end: 0.4),
            TinyASRWord(text: "讨", start: 0.4, end: 0.6),
            TinyASRWord(text: "论", start: 0.6, end: 0.8),
            TinyASRWord(text: "Findex", start: 0.8, end: 1.2),
            TinyASRWord(text: "搜索", start: 1.2, end: 1.6),
            TinyASRWord(text: "。", start: 1.6, end: 1.7),
        ]
        #expect(TinyASRFormatter.joinWords(words) == "今天讨论 Findex 搜索。")
    }

    @Test func groupsWordsIntoTimestampedSentences() {
        let words = [
            TinyASRWord(text: "Hello", start: 0.5, end: 0.9),
            TinyASRWord(text: "world", start: 0.9, end: 1.4),
            TinyASRWord(text: "this", start: 1.4, end: 1.8),
            TinyASRWord(text: "works.", start: 1.8, end: 2.3),
            TinyASRWord(text: "Next", start: 2.5, end: 2.9),
            TinyASRWord(text: "sentence.", start: 2.9, end: 3.4),
        ]
        let segments = TinyASRFormatter.groupSegments(words)
        #expect(segments.count == 2)
        #expect(segments[0].text == "Hello world this works.")
        #expect(segments[0].start == 0.5)
        #expect(segments[0].end == 2.3)
        #expect(segments[1].text == "Next sentence.")
    }
}
