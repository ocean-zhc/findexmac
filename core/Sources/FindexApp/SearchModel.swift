import AppKit
import FindexKit
import Observation

/// The window's query: keyword and meaning results together after a short pause in typing, optionally of one kind.
@Observable
final class SearchModel {
    var contentOnly = false
    var query = "" {
        didSet { if query != oldValue { run() } }
    }
    var filter: ResultGroupKind? {
        didSet { if filter != oldValue { run() } }
    }
    private(set) var results = ResultSet.empty
    /// Results per kind for the query, whatever the filter (the counts on the kind buttons).
    private(set) var counts: [ResultGroupKind: Int] = [:]
    private(set) var hasResults = false
    private(set) var searching = false
    /// What the window shows instead of results: "code:" alone (what to type), or code search that's off.
    private(set) var codePhase: SearchPhase?
    var selection: String?
    var showWeaker = false { didSet { if showWeaker != oldValue { onStateChanged?() } } }
    var showsPreview = true
    /// You moved the selection with the arrow keys since the last edit: Space and ← → act on results then.
    private(set) var navigated = false
    /// The grid's columns right now (↑ ↓ move by a row).
    var columns = 4
    @ObservationIgnored weak var field: NSTextField?
    @ObservationIgnored private let engine: Engine
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var active = false
    @ObservationIgnored private var lastRunSignature: (code: Bool, contentOnly: Bool)?
    @ObservationIgnored var onStateChanged: (() -> Void)?

    init(engine: Engine) {
        self.engine = engine
    }

    /// Every result shown, in order (strong ones, then the weaker ones once they're unfolded).
    var rows: [ResultRow] { results.ranked + (showWeaker ? results.weaker : []) }

    /// Code search is served exclusively by `findex-index` (`fsearch`), never a duplicate semantic code index.
    var isCode: Bool { false }
    var selectedRow: ResultRow? { rows.first { $0.id == selection } ?? rows.first }

    /// A click on a result: like the arrow keys, it makes Space and ← → act on the results.
    func select(_ row: ResultRow) {
        selection = row.id
        navigated = true
    }

    /// A click in the search field: keys are the text's again.
    func editing() {
        navigated = false
    }

    /// Puts the cursor in the search field (a click on the empty window lands there).
    func focusField() {
        guard let field, field.currentEditor() == nil else { return }
        field.window?.makeFirstResponder(field)
    }

    /// The file in its app, at the page or moment that matched when the app can be told where.
    func open(_ row: ResultRow) {
        engine.open(row)
    }

    func move(by step: Int) {
        let ids = rows.map(\.id)
        guard !ids.isEmpty else { return }
        let index = selection.flatMap { ids.firstIndex(of: $0) } ?? -1
        selection = ids[max(0, min(ids.count - 1, index + step))]
        navigated = true
    }

    func start() {
        guard !active else { return }
        active = true
        refresh()
    }

    func stop() {
        active = false
        generation += 1
        task?.cancel()
        searching = false
    }

    func refresh() {
        results = .empty
        counts = [:]
        hasResults = false
        selection = nil
        onStateChanged?()
        run()
    }

    private func applyHits(_ hits: [SearchHit], counts rawCounts: [FileKind: Int], query text: String, resetWeaker: Bool) {
        var grouped: [ResultGroupKind: Int] = [:]
        for (kind, count) in rawCounts { grouped[ResultGroupKind(kind), default: 0] += count }
        self.counts = grouped
        results = ResultSet(hits, query: text)
        if resetWeaker { showWeaker = false }
        if !rows.contains(where: { $0.id == selection }) { selection = rows.first?.id }
        hasResults = true
        onStateChanged?()
    }

    private func run() {
        guard active else { return }
        generation += 1
        let current = generation
        task?.cancel()
        navigated = false
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let contentOnly = self.contentOnly
        let code = false
        let text = typed
        codePhase = nil
        let signature = (code: code, contentOnly: contentOnly)
        let modeChanged = lastRunSignature.map { $0 != signature } ?? true
        lastRunSignature = signature
        guard !typed.isEmpty else {
            results = .empty
            counts = [:]
            hasResults = false
            searching = false
            onStateChanged?()
            return
        }
        // Stale-While-Revalidate: keep previous results visible while typing in the same mode.
        if modeChanged {
            results = .empty
            counts = [:]
            hasResults = false
            onStateChanged?()
        }
        searching = true
        if !contentOnly {
            engine.prewarm()
            engine.embedAhead(text, code: false)
        }
        let filter = self.filter
        task = Task {
            let kinds = filter?.kinds
            // Stage 0: immediate FTS5 keyword / OCR search without waiting for vector embedding.
            let fast = await engine.searchWithCounts(text, vector: nil, prefixLast: !contentOnly, kinds: kinds,
                                                     limit: 120, contentOnly: contentOnly)
            guard !Task.isCancelled, current == generation else { return }
            applyHits(fast.hits, counts: fast.counts, query: text, resetWeaker: true)
            if contentOnly {
                searching = false
                log("window: content \"\(text)\": \(results.ranked.count) results + \(results.weaker.count) weaker")
                return
            }
            // Stage 1: after 180 ms typing pause, embed query and run single-pass hybrid search with counts.
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, current == generation else { return }
            let vector = await engine.embedQuery(text)
            guard !Task.isCancelled, current == generation else { return }
            if let vector {
                let full = await engine.searchWithCounts(text, vector: vector, prefixLast: false, kinds: kinds,
                                                         limit: 120, contentOnly: false)
                guard !Task.isCancelled, current == generation else { return }
                applyHits(full.hits, counts: full.counts, query: text, resetWeaker: false)
            }
            searching = false
            log("window: \"\(text)\"\(filter.map { " in \($0.title)" } ?? ""): \(results.ranked.count) results "
                + "+ \(results.weaker.count) weaker")
        }
    }
}

