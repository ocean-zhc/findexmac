import Foundation
import Testing
@testable import FindexKit

private func makeUnitVector(_ seed: Int) -> [Float] {
    var v = [Float](repeating: 0, count: 768)
    v[seed % 768] = 1.0
    if (seed + 13) % 768 != seed % 768 {
        v[(seed + 13) % 768] = 0.25
    }
    var sum: Float = 0
    for x in v { sum += x * x }
    let inv = 1.0 / sum.squareRoot()
    return v.map { $0 * inv }
}

@Test func databaseStatementCacheAndTransactionDepth() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("findex-db-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try IndexStore(directory: dir)
    #expect(!store.db.isInTransaction)
    try store.db.transaction {
        #expect(store.db.isInTransaction)
        for i in 0..<20 {
            try store.setMeta("k\(i)", "v\(i)")
        }
    }
    #expect(!store.db.isInTransaction)
    for i in 0..<20 {
        #expect(try store.meta("k\(i)") == "v\(i)")
    }
}

@Test func searcherSidecarCacheIncrementalAppendAndCounts() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("findex-vec-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try IndexStore(directory: dir)
    try store.setMeta("vector_source", "test-model")

    let f1 = try store.insert(Candidate(path: "\(dir.path)/alpha.pdf", kind: .pdf, size: 100, mtime: 10, inode: 1, device: 1))
    let f2 = try store.insert(Candidate(path: "\(dir.path)/beta.png", kind: .image, size: 200, mtime: 20, inode: 2, device: 1))
    try store.addSegment(file: f1, kind: .page, modality: .text, loc: 1, excerpt: "alpha quarterly report", text: "alpha quarterly report", vector: makeUnitVector(10))
    try store.addSegment(file: f2, kind: .image, modality: .image, vector: makeUnitVector(20))
    try store.finish(f1, state: "done")
    try store.finish(f2, state: "done")

    let searcher = try Searcher(store: store, loadVectors: true)
    #expect(searcher.vectorCount == 2)
    #expect(FileManager.default.fileExists(atPath: searcher.vectorsCacheURL.path))

    // Cold reload should hit sidecar mmap cache cleanly.
    let coldSearcher = try Searcher(store: store, loadVectors: true)
    #expect(coldSearcher.vectorCount == 2)

    // Append-only insert leaves vec_generation unchanged -> incremental append sees 3rd vector.
    let f3 = try store.insert(Candidate(path: "\(dir.path)/gamma.md", kind: .doc, size: 50, mtime: 30, inode: 3, device: 1))
    try store.addSegment(file: f3, kind: .chunk, modality: .text, loc: 1, excerpt: "alpha roadmap notes", text: "alpha roadmap notes", vector: makeUnitVector(30))
    try store.finish(f3, state: "done")
    try coldSearcher.refreshIncremental()
    #expect(coldSearcher.vectorCount == 3)

    let (filtered, counts) = try coldSearcher.searchWithCounts("alpha", queryVector: makeUnitVector(10), kinds: [.pdf], limit: 10)
    #expect(filtered.count == 1)
    #expect(filtered.first?.kind == .pdf)
    #expect((counts[.pdf] ?? 0) >= 1)

    // Deletion bumps vec_generation -> refreshIncremental falls back to full reload and shrinks to 2.
    let genBefore = try store.vectorGeneration()
    try store.delete(f2)
    #expect(try store.vectorGeneration() > genBefore)
    try coldSearcher.refreshIncremental()
    #expect(coldSearcher.vectorCount == 2)
}

@Test func docChunkCacheReusesParsedChunks() {
    let cache = DocChunkCache()
    cache.set(fileID: 42, chunks: ["a", "b", "c"], characters: 3)
    let hit = cache.get(fileID: 42)
    #expect(hit?.chunks == ["a", "b", "c"])
    #expect(hit?.characters == 3)
    #expect(cache.get(fileID: 99) == nil)
    cache.clear(fileID: 42)
    #expect(cache.get(fileID: 42) == nil)
}

#if os(macOS)
@Test func fastBulkCrawlDetectsProjectsAndSkipsCacheDir() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("findex-bulk-crawl-\(UUID().uuidString)")
    let proj = root.appendingPathComponent("repo")
    let cache = root.appendingPathComponent("cache")
    try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    try Data("Signature: 8a477f597d28d172789f06886806bc55\n".utf8).write(to: cache.appendingPathComponent("CACHEDIR.TAG"))
    try Data("cached".utf8).write(to: cache.appendingPathComponent("notes.txt"))
    try Data("package".utf8).write(to: proj.appendingPathComponent("Package.swift"))
    try Data("hello doc".utf8).write(to: proj.appendingPathComponent("readme.md"))
    try Data("top doc".utf8).write(to: root.appendingPathComponent("top.txt"))

    let report = Crawler.crawl([root], options: IndexOptions())
    let names = Set(report.candidates.map { URL(fileURLWithPath: $0.path).lastPathComponent })
    #expect(names.contains("top.txt"))
    #expect(!names.contains("notes.txt"))   // skipped CACHEDIR.TAG folder
    #expect(!names.contains("readme.md"))   // skipped inside code project
    #expect((report.skippedFolders["cache folder"] ?? 0) >= 1)
}
#endif
