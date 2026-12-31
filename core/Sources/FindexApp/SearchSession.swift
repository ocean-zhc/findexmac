import AppKit
import Observation

/// Both search surfaces use this session, including filters, paging and selection.
@Observable
final class SearchSession {
    enum Surface: Hashable { case panel, window }
    static let recentSearchesKey = "recentSearches"
    static let defaultRecentSearchCount = 3
    static let maxRecentSearches = 10

    let search: SearchModel
    let files: DiskIndexModel
    let appIndex: AppIndex
    private(set) var recentSearches: [String]
    var kindFilter: CombinedResultKind? {
        didSet { if kindFilter != oldValue { resetSelection(); rebuildFilteredResults(); rebuildAppResults() } }
    }
    var sourceFilter: SearchMatchSource? {
        didSet { if sourceFilter != oldValue { resetSelection(); rebuildFilteredResults(); rebuildAppResults() } }
    }
    var selection: String?
    var selectedAppID: String?
    private(set) var navigated = false
    private(set) var revision = 0
    private(set) var allResults: [CombinedSearchResult] = []
    private(set) var results: [CombinedSearchResult] = []
    private(set) var appResults: [AppEntry] = []
    @ObservationIgnored private var resultsByID: [String: CombinedSearchResult] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var surfaces: Set<Surface> = []
    // Focusing the other window's field changes keyboard behavior, but must preserve the selected file.
    @ObservationIgnored private var followsTopResult = true

    init(
        engine: Engine,
        files: DiskIndexModel = DiskIndexModel(),
        appIndex: AppIndex = AppIndex(preloaded: []),
        defaults: UserDefaults = AppSettings.defaults
    ) {
        search = SearchModel(engine: engine)
        self.files = files
        self.appIndex = appIndex
        self.defaults = defaults
        recentSearches = Self.normalizedRecentSearches(defaults.stringArray(forKey: Self.recentSearchesKey) ?? [])
        search.onStateChanged = { [weak self] in self?.rebuildAllResults() }
        files.onStateChanged = { [weak self] in
            self?.rebuildAllResults()
            self?.rebuildAppResults()
        }
        appIndex.onUpdated = { [weak self] in self?.rebuildAppResults() }
        rebuildAllResults()
        rebuildAppResults()
    }

    var displayedRecentSearches: [String] { Array(recentSearches.prefix(Self.defaultRecentSearchCount)) }

    private func rebuildAllResults() {
        let semantic = usesIndex
            ? (files.mode == .meaning ? search.rows.filter(\.matchedMeaning) : search.rows)
            : []
        var effectiveFilters = files.filters
        if files.mode == .meaning {
            effectiveFilters.git = ""
            effectiveFilters.hideIgnored = false
        }
        allResults = CombinedSearchResult.merge(semantic: semantic, files: files.rows)
            .filter { $0.accepts(filters: effectiveFilters) }
        rebuildFilteredResults()
    }

    private func rebuildFilteredResults() {
        let filtered = allResults.filter { row in
            (kindFilter == nil || row.kind == kindFilter) && (sourceFilter == nil || row.sources.contains(sourceFilter!))
        }
        results = filtered
        var lookup: [String: CombinedSearchResult] = [:]
        lookup.reserveCapacity(filtered.count)
        for row in filtered { lookup[row.id] = row }
        resultsByID = lookup
    }

    private func rebuildAppResults() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if kindFilter == .apps {
            appResults = trimmed.isEmpty ? appIndex.browse(limit: 80) : appIndex.search(trimmed, limit: 40)
        } else if kindFilter == nil, sourceFilter == nil,
                  (files.mode == .automatic || files.mode == .names),
                  files.filters == DiskIndexFilters(),
                  !trimmed.isEmpty {
            appResults = appIndex.search(trimmed, limit: 10)
        } else {
            appResults = []
        }
        reconcileSelection()
    }

    var selectedApp: AppEntry? {
        guard let selectedAppID else { return nil }
        return appResults.first { $0.id == selectedAppID }
    }

    var selectedResult: CombinedSearchResult? {
        if selectedAppID != nil { return nil }
        if let selection, let hit = resultsByID[selection] { return hit }
        return results.first
    }
    private var usesIndex: Bool { files.isAutomatic || files.mode == .meaning || files.mode == .content }
    var searching: Bool { files.searching || (usesIndex && search.searching) }
    var isActive: Bool { !surfaces.isEmpty }
    var query: String {
        get { search.query }
        set {
            guard newValue != query else { return }
            revision += 1
            resetSelection()
            search.query = newValue
            files.query = newValue
            rebuildAppResults()
        }
    }

    func activate(_ surface: Surface) {
        guard surfaces.insert(surface).inserted else { return }
        files.start()
        search.contentOnly = files.mode == .content
        if usesIndex { search.start() }
    }

    func deactivate(_ surface: Surface) {
        surfaces.remove(surface)
        guard surfaces.isEmpty else { return }
        search.stop()
        files.stop()
    }

    func setMode(_ mode: DiskIndexMode) {
        guard files.mode != mode else { return }
        revision += 1
        search.stop()
        files.stop()
        files.query = query
        files.mode = mode
        search.contentOnly = mode == .content
        sourceFilter = nil
        resetSelection()
        if isActive {
            files.start()
            if usesIndex { search.start() }
        }
        rebuildAllResults()
        rebuildAppResults()
    }

    func selectApp(_ app: AppEntry) {
        followsTopResult = false
        selectedAppID = app.id
        selection = nil
        navigated = true
    }

    func moveApp(by delta: Int) {
        guard !appResults.isEmpty else { return }
        let index = appResults.firstIndex { $0.id == selectedAppID } ?? (delta > 0 ? -1 : appResults.count)
        followsTopResult = false
        selectedAppID = appResults[min(appResults.count - 1, max(0, index + delta))].id
        selection = nil
        navigated = true
    }

    func openApp(_ app: AppEntry) {
        recordRecentSearch()
        appIndex.open(app)
    }

    func revealApp(_ app: AppEntry) {
        reveal(app.url)
    }

    func copyApp(_ app: AppEntry, pathOnly: Bool = false, to pasteboard: NSPasteboard = .general) {
        copy(app.url, pathOnly: pathOnly, to: pasteboard)
    }

    func select(_ row: CombinedSearchResult) {
        followsTopResult = false
        selectedAppID = nil
        selection = row.id
        navigated = true
    }

    func move(by delta: Int) {
        if kindFilter == .apps {
            moveApp(by: delta)
            return
        }
        if selectedAppID != nil {
            if delta > 0, !results.isEmpty {
                followsTopResult = false
                selectedAppID = nil
                selection = results.first?.id
                navigated = true
            }
            return
        }
        let rows = results
        guard !rows.isEmpty else {
            if delta < 0, !appResults.isEmpty {
                followsTopResult = false
                selectedAppID = appResults.first?.id
                navigated = true
            }
            return
        }
        let index = rows.firstIndex { $0.id == selection } ?? (delta > 0 ? -1 : rows.count)
        if delta < 0, index <= 0, !appResults.isEmpty {
            followsTopResult = false
            selectedAppID = appResults.first?.id
            selection = nil
            navigated = true
            return
        }
        followsTopResult = false
        selection = rows[min(rows.count - 1, max(0, index + delta))].id
        navigated = true
    }

    func reconcileSelection() {
        let rows = results
        if kindFilter == .apps {
            selection = nil
            if followsTopResult || !appResults.contains(where: { $0.id == selectedAppID }) {
                selectedAppID = appResults.first?.id
            }
            return
        }
        if followsTopResult {
            if let firstApp = appResults.first {
                if selectedAppID != firstApp.id { selectedAppID = firstApp.id }
                if selection != nil { selection = nil }
            } else {
                if selectedAppID != nil { selectedAppID = nil }
                if selection != rows.first?.id { selection = rows.first?.id }
            }
            return
        }
        if let appID = selectedAppID {
            if !appResults.contains(where: { $0.id == appID }) {
                selectedAppID = appResults.first?.id
                if selectedAppID == nil { selection = rows.first?.id }
            }
            return
        }
        if !rows.contains(where: { $0.id == selection }) {
            if let first = rows.first {
                selection = first.id
            } else {
                selection = nil
                selectedAppID = appResults.first?.id
            }
        }
    }

    private func resetSelection() {
        followsTopResult = true
        selectedAppID = nil
        selection = nil
        editing()
    }

    func editing() { navigated = false; search.editing(); files.editing() }

    func recordRecentSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = recentSearches.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        if updated.count > Self.maxRecentSearches {
            updated.removeSubrange(Self.maxRecentSearches...)
        }
        guard updated != recentSearches else { return }
        recentSearches = updated
        defaults.set(updated, forKey: Self.recentSearchesKey)
    }

    func removeRecentSearch(_ text: String) {
        let updated = recentSearches.filter { $0 != text }
        guard updated != recentSearches else { return }
        recentSearches = updated
        defaults.set(updated, forKey: Self.recentSearchesKey)
    }

    func clearRecentSearches() {
        guard !recentSearches.isEmpty else { return }
        recentSearches = []
        defaults.removeObject(forKey: Self.recentSearchesKey)
    }

    private static func normalizedRecentSearches(_ values: [String]) -> [String] {
        var result: [String] = []
        for raw in values {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !result.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { continue }
            result.append(trimmed)
            if result.count == maxRecentSearches { break }
        }
        return result
    }

    func open(_ row: CombinedSearchResult) {
        recordRecentSearch()
        if let semantic = row.semantic {
            search.open(semantic)
            if !Opener.dryRun { files.recordOpen(row.url.path) }
        } else if let file = row.file {
            files.open(file)
        }
    }

    func open(_ row: CombinedSearchResult, withApplicationAt appURL: URL) {
        open(row.url, withApplicationAt: appURL)
    }

    func open(_ url: URL, withApplicationAt appURL: URL) {
        recordRecentSearch()
        guard !Opener.dryRun else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)
        files.recordOpen(url.path)
    }

    func open(_ row: DiskIndexRow, line: Int? = nil) {
        recordRecentSearch()
        files.open(row, line: line)
    }

    func reveal(_ row: CombinedSearchResult) { reveal(row.url) }

    func reveal(_ url: URL) {
        recordRecentSearch()
        if !Opener.dryRun { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    func copy(_ row: CombinedSearchResult, pathOnly: Bool = false, to pasteboard: NSPasteboard = .general) {
        copy(row.url, pathOnly: pathOnly, to: pasteboard)
    }

    func copy(_ url: URL, pathOnly: Bool = false, to pasteboard: NSPasteboard = .general) {
        recordRecentSearch()
        pasteboard.clearContents()
        if pathOnly { pasteboard.setString(url.path, forType: .string) }
        else { pasteboard.writeObjects([url as NSURL]) }
    }

    func refresh() {
        revision += 1
        resetSelection()
        files.run(immediate: true)
        files.refreshStatus()
        if usesIndex { search.refresh() }
    }
}
