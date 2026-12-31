import Foundation

public struct SearchHit: Sendable {
    public let path: String
    public let kind: FileKind
    public let score: Double          // fused rank score, for ordering only
    public let z: Double?             // how far the best segment stands out for this query (`Searcher.meaning`)
    public let cosine: Double?
    public let keywordRank: Int?      // 1-based rank among keyword matches
    public let segment: SegmentKind
    /// The segment the hit points at (its text is `Searcher.text(ofSegment:)`).
    public let segmentID: Int64
    public let loc: Double?           // PDF page, or seconds into audio/video
    public let locEnd: Double?
    public let excerpt: String?
    /// The file's modification date (seconds since 1970), and what indexing learned about it: "width", "height",
    /// "taken", "pages", "duration"… (see `Indexer`).
    public let modified: Double
    public let size: Int64
    public let info: [String: String]
    /// Code: the line to open at, in the stretch (`loc`…`locEnd`): where the name looked up is defined, or the first
    /// line with the query's words. Nil: the stretch's first line.
    public var focus: Double? = nil
}

/// Hybrid search: meaning (EmbeddingGemma's vectors) + words (FTS5).
///
/// Meaning is the model's cosine similarity, put on one scale per query (`meaning`): every vector is scored anyway, so
/// the distribution comes for free, and only segments that stand out (`zGate`) count as meaning matches. That also
/// gives an honest "nothing found". Words rescue what a vector can't hold exactly: codes, IDs and names.
public final class Searcher {
    let store: IndexStore
    private var matrix: VectorStorage?   // base rows × 768 float16, row-major (mmap from vectors.bin or anon)
    private var deltaHalves: [Float16] = []   // incrementally appended rows × 768 float16
    private var rowFile: [Int64] = []
    private var rowKind: [FileKind] = []
    private var rowSegment: [Int64] = []
    private var rowModality: [Modality] = []
    /// False for the vectors the later pass adds (`Indexer.finishLongFiles`): scored, but they don't set the scale.
    private var rowSetsScale: [Bool] = []
    private var fileKind: [Int64: FileKind] = [:]
    private var loadedMaxSegmentID: Int64 = 0
    private var loadedVecGeneration: Int64 = 0
    public private(set) var vectorSource: String?
    /// False after `releaseVectors()` (or `loadVectors: false`): keyword search still works, and the next search with
    /// a query vector loads them again.
    public private(set) var vectorsLoaded = false

    public var vectorCount: Int { rowFile.count }

    /// Sidecar binary cache URL matching the SQLite index file (`index.sqlite.vectors.bin`).
    var vectorsCacheURL: URL {
        store.file.appendingPathExtension("vectors.bin")
    }

    private static let cacheMagic: UInt64 = 0x5645_4343_4143_4831

    /// This is the code index's searcher (`IndexStore.codeFile`): names are looked up as names (`CodeLookup`).
    public var isCode: Bool { store.file.lastPathComponent == IndexStore.codeFile }

    /// With `loadVectors: false` only keyword search is ready; vectors load on the first meaning search. The app
    /// uses that to stay small while idle: 20k vectors are ~30 MB.
    public init(store: IndexStore, loadVectors: Bool = true) throws {
        self.store = store
        if loadVectors { try reload() } else { try reloadFiles() }
    }

    /// Attempts a fast incremental append of newly indexed vectors (`s.id > loadedMaxSegmentID`).
    /// Falls back to a full `reload()` only if deletions/requeues bumped `vec_generation` or vectors weren't loaded.
    public func refreshIncremental() throws {
        guard vectorsLoaded else {
            try reloadFiles()
            return
        }
        let gen = (try? store.vectorGeneration()) ?? 0
        let source = try store.meta("vector_source")
        guard gen == loadedVecGeneration, source == vectorSource else {
            try reload()
            return
        }
        // Refresh only newly added files first (or all kinds if empty).
        var maxID: Int64 = 0
        try store.db.query("SELECT COALESCE(MAX(id), 0) FROM segments WHERE vec IS NOT NULL") {
            maxID = $0.int(0)
        }
        guard maxID > loadedMaxSegmentID else {
            try reloadFiles()
            return
        }
        try reloadFiles()
        let steps = IndexOptions()
        let rowBytes = Vectors.rowBytes
        var appended = 0
        var tmp = [Float16](repeating: 0, count: Vectors.dimension)
        try store.db.query("""
            SELECT s.id, s.file, s.modality, s.vec, s.kind, s.loc, f.kind,
                   CASE WHEN f.kind = 'pdf' AND s.kind != 'chunk' AND s.loc > ? THEN
                       CAST(json_extract(f.info, '$.pages') AS INTEGER) ELSE 0 END
            FROM segments s JOIN files f ON f.id = s.file
            WHERE s.id > ? AND s.vec IS NOT NULL ORDER BY s.id
            """, [.int(Int64(steps.pdfStep)), .int(loadedMaxSegmentID)]) { row in
            let ok = tmp.withUnsafeMutableBytes { buf -> Bool in
                guard let base = buf.baseAddress else { return false }
                return row.copyBlob(3, to: base, bytes: rowBytes)
            }
            guard ok else { return }
            let segID = row.int(0)
            let fileID = row.int(1)
            let kindRaw = row.text(6) ?? ""
            let fk = FileKind(rawValue: kindRaw) ?? fileKind[fileID] ?? .doc
            let segKind = row.text(4)
            let place = row.isNull(5) ? 0 : Int(row.double(5))
            let later = fk == .pdf
                ? segKind != SegmentKind.chunk.rawValue && Int(row.int(7)) > steps.bigPDFPages && place > steps.pdfStep
                : segKind == SegmentKind.chunk.rawValue && place > steps.docStep
            deltaHalves.append(contentsOf: tmp)
            rowSegment.append(segID)
            rowFile.append(fileID)
            rowKind.append(fk)
            rowModality.append(Modality(rawValue: row.text(2) ?? "") ?? .none)
            rowSetsScale.append(!later)
            loadedMaxSegmentID = max(loadedMaxSegmentID, segID)
            appended += 1
        }
        // Coalesce once delta grows sizable so `vectors.bin` stays warm for the next cold launch.
        if appended > 0, deltaHalves.count / Vectors.dimension >= 2048 {
            try saveVectorsCache()
        }
    }

    /// Reads the files and all vectors again (using zero-copy `vectors.bin` mmap when up-to-date).
    public func reload() throws {
        releaseVectors()
        try reloadFiles()
        let gen = (try? store.vectorGeneration()) ?? 0
        var rows = 0
        var maxID: Int64 = 0
        try store.db.query("SELECT COUNT(*), COALESCE(MAX(id), 0) FROM segments WHERE vec IS NOT NULL") {
            rows = Int($0.int(0))
            maxID = $0.int(1)
        }
        loadedVecGeneration = gen
        loadedMaxSegmentID = maxID
        guard rows > 0 else {
            vectorsLoaded = true
            try? FileManager.default.removeItem(at: vectorsCacheURL)
            return
        }
        if loadVectorsCache(expectedRows: rows, expectedMaxID: maxID, expectedGen: gen, expectedSource: vectorSource) {
            vectorsLoaded = true
            return
        }
        guard let matrix = VectorStorage(rows: rows) else {
            vectorsLoaded = true   // nothing to load
            return
        }
        let rowBytes = Vectors.rowBytes
        let steps = IndexOptions()
        var actualMaxID: Int64 = 0
        rowSegment.reserveCapacity(rows)
        rowFile.reserveCapacity(rows)
        rowKind.reserveCapacity(rows)
        rowModality.reserveCapacity(rows)
        rowSetsScale.reserveCapacity(rows)
        try store.db.query("""
            SELECT s.id, s.file, s.modality, s.vec, s.kind, s.loc, f.kind,
                   CASE WHEN f.kind = 'pdf' AND s.kind != 'chunk' AND s.loc > ? THEN
                       CAST(json_extract(f.info, '$.pages') AS INTEGER) ELSE 0 END
            FROM segments s JOIN files f ON f.id = s.file WHERE s.vec IS NOT NULL ORDER BY s.id
            """, [.int(Int64(steps.pdfStep))]) { row in
            let idx = rowFile.count
            guard idx < rows, let dst = matrix.writableRow(idx),
                  row.copyBlob(3, to: dst, bytes: rowBytes)
            else { return }
            let segID = row.int(0)
            let fileID = row.int(1)
            let fk = FileKind(rawValue: row.text(6) ?? "") ?? fileKind[fileID] ?? .doc
            rowSegment.append(segID)
            rowFile.append(fileID)
            rowKind.append(fk)
            rowModality.append(Modality(rawValue: row.text(2) ?? "") ?? .none)
            // Past the first step of a long PDF (its pages) or document (its chunks).
            let (kind, place) = (row.text(4), row.isNull(5) ? 0 : Int(row.double(5)))
            let later = fk == .pdf
                ? kind != SegmentKind.chunk.rawValue && Int(row.int(7)) > steps.bigPDFPages && place > steps.pdfStep
                : kind == SegmentKind.chunk.rawValue && place > steps.docStep
            rowSetsScale.append(!later)
            if segID > actualMaxID { actualMaxID = segID }
        }
        self.matrix = matrix
        loadedMaxSegmentID = actualMaxID
        vectorsLoaded = true
        try? saveVectorsCache()
    }

    private func saveVectorsCache() throws {
        let total = rowFile.count
        guard total > 0 else { return }
        let sourceData = Data((vectorSource ?? "").utf8)
        func align(_ n: Int, to k: Int) -> Int { (n + k - 1) & ~(k - 1) }
        let headerBytes = 64
        let sourceEnd = align(headerBytes + sourceData.count, to: 16)
        let segOff = sourceEnd
        let fileOff = segOff + total * 8
        let modOff = fileOff + total * 8
        let scaleOff = modOff + total
        let vecOff = align(scaleOff + total, to: 4096)

        let tmp = vectorsCacheURL.appendingPathExtension("tmp-\(ProcessInfo.processInfo.processIdentifier)")
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tmp)
        defer { try? handle.close() }
        var header = Data(count: headerBytes)
        header.withUnsafeMutableBytes { raw in
            let p = raw.bindMemory(to: Int64.self)
            p[0] = Int64(bitPattern: Self.cacheMagic)
            p[1] = Int64(total)
            p[2] = loadedMaxSegmentID
            p[3] = loadedVecGeneration
            p[4] = Int64(sourceData.count)
            p[5] = Int64(vecOff)
        }
        try handle.write(contentsOf: header)
        try handle.write(contentsOf: sourceData)
        if sourceEnd > headerBytes + sourceData.count {
            try handle.write(contentsOf: Data(count: sourceEnd - headerBytes - sourceData.count))
        }
        try rowSegment.withUnsafeBytes { try handle.write(contentsOf: $0) }
        try rowFile.withUnsafeBytes { try handle.write(contentsOf: $0) }
        let modBytes: [UInt8] = rowModality.map { m in
            switch m {
            case .none: 0
            case .text: 1
            case .image: 2
            case .audio: 3
            }
        }
        try modBytes.withUnsafeBytes { try handle.write(contentsOf: $0) }
        let scaleBytes: [UInt8] = rowSetsScale.map { $0 ? 1 : 0 }
        try scaleBytes.withUnsafeBytes { try handle.write(contentsOf: $0) }
        let pad = vecOff - (scaleOff + total)
        if pad > 0 { try handle.write(contentsOf: Data(count: pad)) }
        if let matrix {
            let baseBytes = matrix.rows * Vectors.rowBytes
            try handle.write(contentsOf: UnsafeRawBufferPointer(start: matrix.halves, count: baseBytes))
        }
        if !deltaHalves.isEmpty {
            try deltaHalves.withUnsafeBytes { try handle.write(contentsOf: $0) }
        }
        try handle.synchronize()
        try handle.close()
        _ = try? FileManager.default.removeItem(at: vectorsCacheURL)
        try FileManager.default.moveItem(at: tmp, to: vectorsCacheURL)
    }

    private func loadVectorsCache(expectedRows: Int, expectedMaxID: Int64, expectedGen: Int64,
                                  expectedSource: String?) -> Bool {
        let url = vectorsCacheURL
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count >= 64 else { return false }
        var magic: UInt64 = 0, rows: Int64 = 0, maxID: Int64 = 0, gen: Int64 = 0, srcLen: Int64 = 0, vecOff: Int64 = 0
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: Int64.self)
            magic = UInt64(bitPattern: p[0])
            rows = p[1]
            maxID = p[2]
            gen = p[3]
            srcLen = p[4]
            vecOff = p[5]
        }
        guard magic == Self.cacheMagic, rows == Int64(expectedRows), maxID == expectedMaxID,
              gen == expectedGen, srcLen >= 0, vecOff >= 64 else { return false }
        let total = Int(rows)
        let sourceEnd = (64 + Int(srcLen) + 15) & ~15
        let segOff = sourceEnd
        let fileOff = segOff + total * 8
        let modOff = fileOff + total * 8
        let scaleOff = modOff + total
        let needed = Int(vecOff) + total * Vectors.rowBytes
        guard scaleOff + total <= Int(vecOff), data.count >= needed else { return false }
        let src = String(data: data.subdata(in: 64..<(64 + Int(srcLen))), encoding: .utf8) ?? ""
        guard src == (expectedSource ?? "") else { return false }
        guard let mapped = VectorStorage(mappedFile: url, byteOffset: Int(vecOff), rows: total) else { return false }

        var segs = [Int64](repeating: 0, count: total)
        var files = [Int64](repeating: 0, count: total)
        var kinds = [FileKind](repeating: .doc, count: total)
        var mods = [Modality](repeating: .none, count: total)
        var scales = [Bool](repeating: true, count: total)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            segs.withUnsafeMutableBytes { $0.copyMemory(from: UnsafeRawBufferPointer(start: base + segOff, count: total * 8)) }
            files.withUnsafeMutableBytes { $0.copyMemory(from: UnsafeRawBufferPointer(start: base + fileOff, count: total * 8)) }
            let mp = (base + modOff).bindMemory(to: UInt8.self, capacity: total)
            let sp = (base + scaleOff).bindMemory(to: UInt8.self, capacity: total)
            for i in 0..<total {
                kinds[i] = fileKind[files[i]] ?? .doc
                mods[i] = switch mp[i] {
                case 1: .text
                case 2: .image
                case 3: .audio
                default: .none
                }
                scales[i] = sp[i] != 0
            }
        }
        self.matrix = mapped
        self.deltaHalves = []
        self.rowSegment = segs
        self.rowFile = files
        self.rowKind = kinds
        self.rowModality = mods
        self.rowSetsScale = scales
        return true
    }

    /// Frees the vectors' memory; keyword search keeps working.
    public func releaseVectors() {
        matrix = nil
        deltaHalves = []
        rowFile = []
        rowKind = []
        rowSegment = []
        rowModality = []
        rowSetsScale = []
        loadedMaxSegmentID = 0
        vectorsLoaded = false
    }

    private func reloadFiles() throws {
        fileKind.removeAll(keepingCapacity: true)
        try store.db.query("SELECT id, kind FROM files") { row in
            fileKind[row.int(0)] = FileKind(rawValue: row.text(1) ?? "")
        }
        vectorSource = try store.meta("vector_source")
    }

    /// How much finding the query's words counts against meaning (`search`). Code's words count for less: they're
    /// everywhere in code ("app", "running", "location"), and a stretch that shares a few of them beat the one that
    /// does what the query says (2026-10-09, the real-code eval of 27 queries over Findex, Sparkle and llama.cpp: 18 → 20
    /// found first, the top 5 unchanged; the synthetic code eval 40 → 41 of 41; 1.5 changed nothing, 0.5 lost the top 5).
    public static let wordWeight = 2.0
    public static let codeWordWeight = 1.0

    /// `contentOnly` matches extracted text, excluding names and meaning vectors.
    public func search(_ text: String, queryVector: [Float]?, kinds: Set<FileKind>? = nil, limit: Int = 20,
                       zGate: Double = 2.0, wordWeight: Double? = nil, prefixLast: Bool = false,
                       contentOnly: Bool = false) throws -> [SearchHit] {
        try searchWithCounts(text, queryVector: queryVector, kinds: kinds, limit: limit, zGate: zGate,
                             wordWeight: wordWeight, prefixLast: prefixLast, contentOnly: contentOnly).hits
    }

    /// Executes vector + keyword search once and returns both the filtered top hits and strong-match counts by kind.
    public func searchWithCounts(_ text: String, queryVector: [Float]?, kinds: Set<FileKind>? = nil, limit: Int = 20,
                                 zGate: Double = 2.0, wordWeight: Double? = nil, prefixLast: Bool = false,
                                 contentOnly: Bool = false) throws -> (hits: [SearchHit], counts: [FileKind: Int]) {
        let queryVector = contentOnly ? nil : queryVector
        let wordWeight = wordWeight ?? (isCode ? Self.codeWordWeight : Self.wordWeight)
        if queryVector != nil, !vectorsLoaded { try reload() }
        let fileKind = self.fileKind
        let allowed = { (file: Int64) -> Bool in kinds == nil || fileKind[file].map { kinds!.contains($0) } ?? false }

        // Meaning: score every vector once, keep each file's best segment (using flat `rowKind` with zero dict lookups).
        var bestAll: [Int64: (z: Double, cosine: Double, row: Int)] = [:]
        if let query = queryVector, query.count == Vectors.dimension, !rowFile.isEmpty {
            let scores = score(query)
            let meaning = Self.meaning(scores, rowModality, setsScale: rowSetsScale)
            bestAll.reserveCapacity(min(scores.count, 512))
            for row in 0..<scores.count {
                let fileID = rowFile[row]
                let z = meaning[row]
                if z > (bestAll[fileID]?.z ?? -.infinity) {
                    bestAll[fileID] = (z, Double(scores[row]), row)
                }
            }
        }
        let best: [Int64: (z: Double, cosine: Double, row: Int)]
        if let kinds {
            best = bestAll.filter { fileKind[$0.key].map(kinds.contains) ?? false }
        } else {
            best = bestAll
        }

        // Words: FTS5 with Porter stemming over file names, folder names, OCR, page and document text.
        let terms = Self.terms(text)
        let highlightTerms = Self.rawTerms(text)
        let contentFilter = contentOnly ? " AND s.kind != 'name'" : ""
        let identifier = isCode ? CodeLookup.identifier(text) : nil
        var wordsAll: [(file: Int64, segment: Int64, snippet: String?)] = []
        var coverageAll: [Int64: Double] = [:]
        var patterns = identifier.map { [CodeLookup.phrase($0)] } ?? Self.patterns(terms, prefixLast: prefixLast)
        if identifier == nil {
            for index in terms.indices where !SearchText.containsCJK(terms[index]) && terms[index].count >= 3 && !patterns[index].hasSuffix("*") {
                if try !isIndexed(patterns[index], contentOnly: contentOnly) { patterns[index] += "*" }
            }
        }
        if !patterns.isEmpty {
            var seen = Set<Int64>()
            try store.db.query("""
                SELECT s.file, s.id, snippet(fts, 1, '«', '»', '…', 12), fts.original FROM fts
                JOIN segments s ON s.id = fts.rowid
                WHERE fts MATCH ?\(contentFilter) ORDER BY bm25(fts, 3.0, 1.0) LIMIT 1000
                """, [.text(patterns.joined(separator: " OR "))]) { row in
                let file = row.int(0)
                guard wordsAll.count < 200, seen.insert(file).inserted else { return }
                let snippet = row.text(3).flatMap { SearchText.snippet($0, terms: highlightTerms) } ?? row.text(2)
                wordsAll.append((file, row.int(1), snippet))
            }
            if !wordsAll.isEmpty {
                let files = wordsAll.map { String($0.file) }.joined(separator: ",")
                for pattern in patterns {
                    try store.db.query("""
                        SELECT DISTINCT s.file FROM fts JOIN segments s ON s.id = fts.rowid
                        WHERE fts MATCH ? AND s.file IN (\(files))\(contentFilter)
                        """, [.text(pattern)]) { coverageAll[$0.int(0), default: 0] += 1 / Double(patterns.count) }
                }
            }
        }
        let words = wordsAll.filter { allowed($0.file) }.prefix(100)

        let lookup = Self.isLookup(terms) || identifier != nil
        let (meaningWeight, wordsWeight) = lookup ? (0.5, wordWeight * 2) : (1, wordWeight)
        let hinted = Self.kindHints(text)

        var candidatesAll = Set(bestAll.filter { $0.value.z >= zGate }.keys)
        for (file, share) in coverageAll where share >= 0.5 { candidatesAll.insert(file) }
        var scoredAll: [Int64: Double] = [:]
        scoredAll.reserveCapacity(candidatesAll.count)
        for file in candidatesAll {
            var score = meaningWeight * max(bestAll[file]?.z ?? 0, 0) + wordsWeight * pow(coverageAll[file] ?? 0, 1.5)
            if let kind = fileKind[file], hinted.contains(kind) { score += 1 }
            scoredAll[file] = score
        }
        let sortedAll = scoredAll.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
        var counts: [FileKind: Int] = [:]
        if let topScore = sortedAll.first?.value, topScore > 0 {
            for entry in sortedAll where entry.value >= topScore * 0.5 {
                if let k = fileKind[entry.key] { counts[k, default: 0] += 1 }
            }
        } else {
            for entry in sortedAll {
                if let k = fileKind[entry.key] { counts[k, default: 0] += 1 }
            }
        }

        let topEntries = Array(sortedAll.filter { allowed($0.key) }.prefix(limit))
        let wordRank = Dictionary(words.enumerated().map { ($0.element.file, ($0.offset + 1, $0.element)) },
                                  uniquingKeysWith: { first, _ in first })

        // First pass: resolve segment IDs (and code focus lines for top 10 code hits).
        var resolved: [(file: Int64, score: Double, segmentID: Int64, focus: Double?,
                        semantic: (z: Double, cosine: Double, row: Int)?,
                        keyword: (Int, (file: Int64, segment: Int64, snippet: String?))?)] = []
        resolved.reserveCapacity(topEntries.count)
        for (rank, (file, score)) in topEntries.enumerated() {
            let semantic = best[file]
            let keyword = wordRank[file]
            let useMeaning = semantic.map { $0.z >= zGate || keyword == nil } ?? false
            guard var segmentID = useMeaning ? semantic.map({ rowSegment[$0.row] }) : keyword?.1.segment else { continue }
            var focus: Double?
            if isCode {
                (segmentID, focus) = try codePlace(file: file, segment: segmentID,
                                                   identifier: rank < 10 ? identifier : nil, query: text, terms: terms,
                                                   wordsHere: keyword?.1.segment == segmentID || identifier != nil)
            }
            resolved.append((file, score, segmentID, focus, semantic, keyword))
        }

        // Batch hydrate files and segments in 2 queries instead of 240–360 N+1 round trips!
        guard !resolved.isEmpty else { return ([], counts) }
        let fileIDsCSV = Set(resolved.map { $0.file }).map(String.init).joined(separator: ",")
        var segIDSet = Set(resolved.map { $0.segmentID })
        for item in resolved {
            if let kwSeg = item.keyword?.1.segment { segIDSet.insert(kwSeg) }
        }
        let segIDsCSV = segIDSet.map(String.init).joined(separator: ",")

        var fileMeta: [Int64: (path: String, kind: FileKind, modified: Double, size: Int64, info: [String: String])] = [:]
        fileMeta.reserveCapacity(resolved.count)
        try store.db.query("SELECT id, path, kind, mtime, size, info FROM files WHERE id IN (\(fileIDsCSV))") { row in
            var info: [String: String] = [:]
            if let json = row.text(5)?.data(using: .utf8) {
                info = (try? JSONSerialization.jsonObject(with: json) as? [String: String]) ?? [:]
            }
            fileMeta[row.int(0)] = (
                row.text(1) ?? "",
                FileKind(rawValue: row.text(2) ?? "") ?? .doc,
                row.double(3),
                row.int(4),
                info
            )
        }
        var segMeta: [Int64: (kind: SegmentKind, loc: Double?, locEnd: Double?, excerpt: String?)] = [:]
        segMeta.reserveCapacity(segIDSet.count)
        try store.db.query("SELECT id, kind, loc, loc_end, excerpt FROM segments WHERE id IN (\(segIDsCSV))") { row in
            segMeta[row.int(0)] = (
                SegmentKind(rawValue: row.text(1) ?? "") ?? .name,
                row.isNull(2) ? nil : row.double(2),
                row.isNull(3) ? nil : row.double(3),
                row.text(4)
            )
        }

        var hits: [SearchHit] = []
        hits.reserveCapacity(resolved.count)
        for item in resolved {
            guard let fm = fileMeta[item.file], let sm = segMeta[item.segmentID] else { continue }
            var snippet = item.keyword.flatMap { $0.1.segment == item.segmentID ? $0.1.snippet : nil }
                .flatMap { $0.contains("«") ? excerpt($0, limit: 400) : nil }
            if snippet == nil, sm.excerpt == nil, sm.loc == nil, let match = item.keyword?.1,
               let text = match.snippet, text.contains("«"),
               segMeta[match.segment]?.kind != .name {
                snippet = excerpt(text, limit: 400)
            }
            hits.append(SearchHit(path: fm.path, kind: fm.kind, score: item.score, z: item.semantic?.z,
                                  cosine: item.semantic?.cosine, keywordRank: item.keyword?.0, segment: sm.kind,
                                  segmentID: item.segmentID, loc: sm.loc, locEnd: sm.locEnd,
                                  excerpt: snippet ?? sm.excerpt, modified: fm.modified, size: fm.size, info: fm.info,
                                  focus: item.focus))
        }
        return (hits, counts)
    }

    /// Code: the stretch to point at, and the line in it to open at. A name looked up points at the stretch that
    /// defines it, when one does (not the ones that call it). Otherwise the line is the first with the query's words,
    /// when they matched in this stretch; a match by meaning alone opens at the stretch's first line.
    private func codePlace(file: Int64, segment: Int64, identifier: [String]?, query: String, terms: [String],
                           wordsHere: Bool) throws -> (Int64, Double?) {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "()", with: "")
        if let identifier {
            var best: (segment: Int64, line: Int, strength: Int)?
            try store.db.query("""
                SELECT s.id, s.loc, coalesce(fts.original, fts.body) FROM fts JOIN segments s ON s.id = fts.rowid
                WHERE fts MATCH ? AND s.file = ? ORDER BY s.loc LIMIT 300
                """, [.text(CodeLookup.phrase(identifier)), .int(file)]) { row in
                guard best?.strength ?? 0 < 2, let text = row.text(2),
                      let found = CodeLookup.definition(of: name, in: text, first: Int(row.double(1))) else { return }
                if found.strength > (best?.strength ?? 0) { best = (row.int(0), found.line, found.strength) }
            }
            if let best { return (best.segment, Double(best.line)) }
        }
        guard wordsHere || identifier != nil, let text = try text(ofSegment: segment) else { return (segment, nil) }
        var first = 1
        try store.db.query("SELECT loc FROM segments WHERE id = ?", [.int(segment)]) { first = Int($0.double(0)) }
        let words = identifier == nil ? terms : [name.lowercased()]
        return (segment, CodeLookup.firstLine(with: words, in: text, first: first).map(Double.init))
    }

    /// Codes and IDs ("K7Q2LM", "TRX50") and long numbers ("4815162342": an order, a phone number) mean nothing to an
    /// embedding but everything to keyword search: a query made of them weighs words double and meaning half. Numbers
    /// count since 2026-10-09, when text of digits lost its vectors (`SearchText.hasWords`): a number in a data dump fell
    /// below unrelated meaning matches.
    static func isLookup(_ terms: [String]) -> Bool {
        !terms.isEmpty && terms.allSatisfy {
            $0.contains(where: \.isNumber) && ($0.contains(where: \.isLetter) || $0.count >= 4)
        }
    }

    /// How many of `hits` (best first) are strong: scoring at least `ratio` × the top hit. The rest pass the gates but
    /// trail far behind, and the app folds them under "weaker matches". On both evals (2026-10-07), 0.5 cut the list
    /// from 26.2 to 5.7 results per query and never folded an expected answer.
    public static func strongCount(_ hits: [SearchHit], ratio: Double = 0.5) -> Int {
        guard let top = hits.first?.score, top > 0 else { return hits.count }
        return hits.prefix { $0.score >= top * ratio }.count
    }

    /// Cosine similarity of `query` with every stored vector (all are L2-normalized): multi-core Accelerate
    /// chunked mat-vec on macOS, covering both the mapped base matrix and any incrementally appended tail rows.
    private func score(_ query: [Float]) -> [Float] {
        let totalRows = rowFile.count
        var scores = [Float](repeating: 0, count: totalRows)
        guard totalRows > 0 else { return scores }
        let baseRows = matrix?.rows ?? 0
        query.withUnsafeBufferPointer { queryBuf in
            scores.withUnsafeMutableBufferPointer { scoresBuf in
                guard let qPtr = queryBuf.baseAddress, let sPtr = scoresBuf.baseAddress else { return }
                #if canImport(Accelerate)
                if let matrix, baseRows > 0 {
                    Vectors.scoreHalves(matrix.halves, rows: baseRows, query: qPtr, into: sPtr)
                }
                let deltaRows = deltaHalves.count / Vectors.dimension
                if deltaRows > 0 {
                    deltaHalves.withUnsafeBufferPointer { dBuf in
                        if let dPtr = dBuf.baseAddress {
                            Vectors.scoreHalves(dPtr, rows: deltaRows, query: qPtr, into: sPtr + baseRows)
                        }
                    }
                }
                #else
                let tile = UnsafeMutablePointer<Float>.allocate(capacity: VectorStorage.blockRows * Vectors.dimension)
                defer { tile.deallocate() }
                func run(_ halves: UnsafePointer<Float16>, count total: Int, offset: Int) {
                    var row = 0
                    while row < total {
                        let count = min(VectorStorage.blockRows, total - row)
                        Vectors.floats(fromHalf: halves + row * Vectors.dimension, count: count * Vectors.dimension, to: tile)
                        Vectors.scores(of: tile, count: count, query: qPtr, into: sPtr + offset + row)
                        row += count
                    }
                }
                if let matrix, baseRows > 0 { run(matrix.halves, count: baseRows, offset: 0) }
                let deltaRows = deltaHalves.count / Vectors.dimension
                if deltaRows > 0 {
                    deltaHalves.withUnsafeBufferPointer { dBuf in
                        if let dPtr = dBuf.baseAddress { run(dPtr, count: deltaRows, offset: baseRows) }
                    }
                }
                #endif
            }
        }
        return scores
    }

    static func meaning(_ scores: [Float], _ modality: [Modality], setsScale: [Bool]? = nil) -> [Double] {
        let means = modalityMeans(scores, modality, setsScale: setsScale)
        let n = scores.count
        var count = 0.0, sum = 0.0, sumSq = 0.0
        for row in 0..<n where setsScale?[row] ?? true {
            let c = Double(scores[row]) - means[modality[row], default: 0]
            count += 1
            sum += c
            sumSq += c * c
        }
        let mean = sum / max(count, 1)
        let variance = max(0, sumSq / max(count, 1) - mean * mean)
        let deviation = max(variance.squareRoot(), 0.02)
        let invDev = 1.0 / deviation
        var out = [Double](repeating: 0, count: n)
        for row in 0..<n {
            let c = Double(scores[row]) - means[modality[row], default: 0]
            out[row] = (c - mean) * invDev
        }
        return out
    }

    /// The average score of each modality for this query. Small groups (< 20 vectors) take the average of all.
    static func modalityMeans(_ scores: [Float], _ modality: [Modality], setsScale: [Bool]? = nil) -> [Modality: Double] {
        var sum: [Modality: Double] = [:], count: [Modality: Int] = [:]
        for row in scores.indices where setsScale?[row] ?? true {
            sum[modality[row], default: 0] += Double(scores[row])
            count[modality[row], default: 0] += 1
        }
        let all = sum.values.reduce(0, +) / Double(max(count.values.reduce(0, +), 1))
        var out: [Modality: Double] = [:]
        for modality in Modality.allCases {
            if let n = count[modality], n >= 20 {
                out[modality] = sum[modality]! / Double(n)
            } else {
                out[modality] = all
            }
        }
        return out
    }

    /// The text of a page, a document's passage or a picture's OCR, as it's written: the preview shows the part of a
    /// document that matched.
    public func text(ofSegment id: Int64) throws -> String? {
        var text: String?
        try store.db.query("SELECT coalesce(original, body) FROM fts WHERE rowid = ?", [.int(id)]) { text = $0.text(0) }
        return text
    }

    /// (The Windows and Linux app's previews keep the same list in shell/ui/results.js.)
    static let stopwords: Set<String> = [
        "a", "an", "the", "of", "in", "on", "at", "to", "for", "with", "and", "or", "my", "me", "that", "this",
        "these", "those", "from", "about", "where", "what", "which", "who", "when", "is", "was", "are", "were", "be",
        "it", "its", "some", "any", "find", "show", "file", "files", "photo", "photos", "picture", "image", "images",
        "screenshot", "screenshots", "video", "videos", "pdf", "document", "documents", "recording",
        // Bengali and Arabic (normalized, as `terms` sees them)
        "এবং", "ও", "এই", "সেই", "একটি", "আমার", "থেকে", "জন্য", "সাথে", "মধ্যে", "কোথায়", "কোন", "কী", "কি", "যে",
        "ছবি", "স্ক্রিনশট", "ভিডিও", "ফাইল", "পিডিএফ",
        "في", "من", "على", "الى", "عن", "مع", "هذا", "هذه", "ذلك", "التي", "الذي", "اين", "ما",
        "صورة", "صور", "لقطة", "شاشة", "فيديو", "ملف", "مستند",
    ]

    /// Unsplit content words of a query (used for highlighting original text without fragmenting CJK phrases).
    public static func rawTerms(_ text: String) -> [String] {
        var seen = Set<String>()
        return SearchText.normalized(text).lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.unicodeScalars.count >= 2 && !stopwords.contains($0) && seen.insert($0).inserted }
    }

    /// The content words of a query, normalized as keyword search keeps its text (`SearchText`), with CJK runs expanded to bigrams.
    public static func terms(_ text: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for token in rawTerms(text) {
            for piece in SearchText.cjkSearchTerms(for: token) {
                if seen.insert(piece).inserted { out.append(piece) }
            }
        }
        return out
    }

    /// FTS5 patterns for the query's words: quoted, and as prefixes for the last word while it's being typed and for
    /// words of languages that attach endings (`SearchText.inflects`). CJK bigrams stay exact (no `*`).
    static func patterns(_ terms: [String], prefixLast: Bool) -> [String] {
        terms.enumerated().map { index, term in
            let isCJK = SearchText.containsCJK(term)
            let prefix = !isCJK && ((prefixLast && index == terms.count - 1) || SearchText.inflects(term))
            return "\"\(term)\"" + (prefix ? "*" : "")
        }
    }

    /// Whether keyword search finds `pattern` in any file.
    private func isIndexed(_ pattern: String, contentOnly: Bool = false) throws -> Bool {
        var found = false
        let filter = contentOnly ? " AND s.kind != 'name'" : ""
        try store.db.query("""
            SELECT 1 FROM fts JOIN segments s ON s.id = fts.rowid WHERE fts MATCH ?\(filter) LIMIT 1
            """, [.text(pattern)]) { _ in found = true }
        return found
    }

    /// The query's words as an FTS5 OR-query.
    public static func ftsQuery(_ text: String, prefixLast: Bool = false) -> String? {
        let words = terms(text)
        guard !words.isEmpty else { return nil }
        return patterns(words, prefixLast: prefixLast).joined(separator: " OR ")
    }

    static let kindWords: [String: FileKind] = [
        "screenshot": .screenshot, "screenshots": .screenshot, "photo": .image, "photos": .image, "picture": .image,
        "pictures": .image, "image": .image, "images": .image, "pdf": .pdf, "pdfs": .pdf, "paper": .pdf,
        "papers": .pdf, "document": .doc, "documents": .doc, "note": .doc, "notes": .doc, "video": .video,
        "videos": .video, "clip": .video, "movie": .video, "audio": .audio, "song": .audio, "podcast": .audio,
        "voice": .audio, "sound": .audio,
        "স্ক্রিনশট": .screenshot, "ছবি": .image, "পিডিএফ": .pdf, "নোট": .doc, "ভিডিও": .video, "অডিও": .audio,
        "গান": .audio, "রেকর্ডিং": .audio,
        "لقطة": .screenshot, "صورة": .image, "صور": .image, "مستند": .doc, "ملاحظات": .doc, "فيديو": .video,
        "مقطع": .video, "صوت": .audio, "تسجيل": .audio, "اغنية": .audio,
    ]

    /// Kinds the query asks for ("…in a video", "screenshot of…", "ভিডিওতে"): a soft boost, not a filter. Bengali
    /// attaches case endings, so a Bengali kind word also counts at the start of a longer word.
    static func kindHints(_ text: String) -> Set<FileKind> {
        Set(SearchText.normalized(text).lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .compactMap { word in
                kindWords[word] ?? kindWords.first { key, _ in
                    SearchText.inflects(key) && key.unicodeScalars.count >= 3 && word.hasPrefix(key)
                }?.value
            })
    }
}
