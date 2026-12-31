import AppKit
import Foundation
import Observation

/// Precomputed normalized search keys for one display name or localized alias of an app.
nonisolated struct AppSearchKey: Hashable, Sendable {
    let lower: String
    let compact: String
    let pinyinFull: String
    let pinyinInitials: String
    let wordInitials: String
}

/// One installed macOS application indexed for instant, permission-free launcher search.
nonisolated struct AppEntry: Identifiable, Hashable, Sendable {
    let id: String              // canonical .app path
    let url: URL
    let name: String            // preferred display name without ".app"
    let englishName: String     // English / CFBundleName without ".app"
    let aliases: [String]       // deduplicated localized & unlocalized names
    let bundleID: String?
    let searchKeys: [AppSearchKey]

    static func make(
        url: URL,
        displayName: String? = nil,
        englishName: String? = nil,
        aliases: [String] = [],
        bundleID: String? = nil
    ) -> AppEntry {
        let canonical = url.standardizedFileURL
        let fileStem = cleanName(canonical.deletingPathExtension().lastPathComponent)
            ?? canonical.deletingPathExtension().lastPathComponent
        let cleanEnglish = englishName.flatMap(cleanName) ?? fileStem
        let cleanDisplay = displayName.flatMap(cleanName) ?? cleanEnglish
        var uniqueAliases: [String] = []
        var seen = Set<String>()
        for candidate in [cleanDisplay, cleanEnglish] + aliases {
            guard let cleaned = cleanName(candidate), seen.insert(cleaned).inserted else { continue }
            uniqueAliases.append(cleaned)
        }
        let searchKeys = uniqueAliases.map { alias in
            let lower = alias.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            let compact = lower.replacingOccurrences(of: " ", with: "")
            let pinyin = makePinyin(from: alias)
            let wordInitials = makeWordInitials(from: alias)
            return AppSearchKey(
                lower: lower,
                compact: compact,
                pinyinFull: pinyin.full,
                pinyinInitials: pinyin.initials,
                wordInitials: wordInitials
            )
        }
        return AppEntry(
            id: canonical.path,
            url: canonical,
            name: cleanDisplay,
            englishName: cleanEnglish,
            aliases: uniqueAliases,
            bundleID: bundleID,
            searchKeys: searchKeys
        )
    }

    static func score(_ entry: AppEntry, query rawQuery: String, frecencyBoost: Double) -> Double? {
        let qSpaced = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let q = qSpaced.replacingOccurrences(of: " ", with: "")
        guard !q.isEmpty else { return nil }

        var bestBase: Double?
        for key in entry.searchKeys {
            let candidate: Double?
            if key.lower == qSpaced || key.compact == q {
                candidate = 1000
            } else if key.lower.hasPrefix(qSpaced) || key.compact.hasPrefix(q) {
                candidate = 800
            } else if (!key.pinyinInitials.isEmpty && key.pinyinInitials == q)
                || (!key.wordInitials.isEmpty && key.wordInitials == q) {
                candidate = 760
            } else if (!key.pinyinInitials.isEmpty && key.pinyinInitials.hasPrefix(q))
                || (!key.wordInitials.isEmpty && key.wordInitials.hasPrefix(q)) {
                candidate = 680
            } else if !key.pinyinFull.isEmpty && key.pinyinFull.hasPrefix(q) {
                candidate = 650
            } else if matchesWordBoundary(qSpaced, in: key.lower) {
                candidate = 560
            } else if key.lower.contains(qSpaced) || key.compact.contains(q)
                || (!key.pinyinFull.isEmpty && key.pinyinFull.contains(q)) {
                candidate = 480
            } else if q.count >= 2 && (isSubsequence(q, of: key.compact)
                || (!key.pinyinFull.isEmpty && isSubsequence(q, of: key.pinyinFull))) {
                candidate = 320
            } else {
                candidate = nil
            }
            if let candidate, candidate > (bestBase ?? -1) {
                bestBase = candidate
                if candidate == 1000 { break }
            }
        }

        guard let base = bestBase else { return nil }
        // Slightly prefer shorter exact-ish names when tied, plus bounded frecency boost.
        let lengthBonus = max(0, 20.0 - Double(entry.name.count) * 0.5)
        return base + lengthBonus + min(120, max(0, frecencyBoost))
    }

    static func cleanName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        let stripped: String
        if trimmed.lowercased().hasSuffix(".app"), trimmed.count > 4 {
            stripped = String(trimmed.dropLast(4))
        } else {
            stripped = trimmed
        }
        return stripped.isEmpty ? nil : stripped
    }

    static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
    }

    private static func makePinyin(from text: String) -> (full: String, initials: String) {
        guard containsCJK(text) else { return ("", "") }
        let mutable = NSMutableString(string: text)
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()
        var full = ""
        var initials = ""
        for token in latin.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            full.append(contentsOf: token)
            if let first = token.first { initials.append(first) }
        }
        return (full, initials)
    }

    private static func makeWordInitials(from text: String) -> String {
        var result = ""
        var prevWasLetter = false
        var prevWasLower = false
        for scalar in text.unicodeScalars {
            let ch = Character(scalar)
            if scalar.isASCII && (ch.isLetter || ch.isNumber) {
                let isUpper = ch.isUppercase
                if !prevWasLetter || (isUpper && prevWasLower) {
                    result.append(contentsOf: String(ch).lowercased())
                }
                prevWasLetter = true
                prevWasLower = ch.isLowercase
            } else {
                prevWasLetter = false
                prevWasLower = false
            }
        }
        return result
    }

    private static func matchesWordBoundary(_ query: String, in text: String) -> Bool {
        guard !query.isEmpty else { return false }
        var start = text.startIndex
        while let range = text.range(of: query, range: start..<text.endIndex) {
            if range.lowerBound == text.startIndex { return true }
            let prev = text[text.index(before: range.lowerBound)]
            if !prev.isLetter && !prev.isNumber { return true }
            start = text.index(after: range.lowerBound)
        }
        return false
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var it = haystack.makeIterator()
        for ch in needle {
            var found = false
            while let h = it.next() {
                if h == ch { found = true; break }
            }
            if !found { return false }
        }
        return true
    }
}

/// Lightweight in-memory macOS application index with localized names, aliases, Pinyin/initials, and frecency ranking.
@Observable
final class AppIndex {
    static let frecencyKey = "appLauncherFrecency"
    nonisolated static let coreServicesWhitelist: Set<String> = [
        "Finder.app",
        "Screen Sharing.app",
        "Archive Utility.app",
        "Ticket Viewer.app",
    ]
    static var watchDirectories: [URL] {
        [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
    }

    private(set) var entries: [AppEntry] = []
    @ObservationIgnored var onUpdated: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var frecency: [String: (count: Double, last: TimeInterval)] = [:]
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var languageObserver: NSObjectProtocol?

    init(defaults: UserDefaults = AppSettings.defaults, preloaded: [AppEntry]? = nil) {
        self.defaults = defaults
        self.frecency = Self.loadFrecency(from: defaults)
        if let preloaded {
            self.entries = preloaded
        }
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    func start() {
        if languageObserver == nil {
            languageObserver = NotificationCenter.default.addObserver(
                forName: .appLanguageChanged,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.reload() }
            }
        }
        reload()
    }

    func reload() {
        reloadTask?.cancel()
        let dirs = Self.watchDirectories
        let sysLang = Locale.preferredLanguages.first?.lowercased() ?? ""
        let preferZH = Localization.shared.language == .simplifiedChinese
            || sysLang.hasPrefix("zh-hans")
            || sysLang.hasPrefix("zh_cn")
            || sysLang == "zh"
        reloadTask = Task { [weak self] in
            let scanned = await Task.detached(priority: .utility) {
                Self.scan(directories: dirs, preferSimplifiedChinese: preferZH)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.entries = scanned
            self.onUpdated?()
        }
    }

    func search(_ rawQuery: String, limit: Int = 12) -> [AppEntry] {
        let now = Date().timeIntervalSince1970
        var scored: [(entry: AppEntry, score: Double)] = []
        scored.reserveCapacity(min(limit, entries.count))
        for entry in entries {
            let boost = frecencyBoost(for: entry.id, now: now)
            if let s = AppEntry.score(entry, query: rawQuery, frecencyBoost: boost) {
                scored.append((entry, s))
            }
        }
        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            let cmp = $0.entry.name.localizedStandardCompare($1.entry.name)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return $0.entry.id < $1.entry.id
        }
        return scored.prefix(limit).map(\.entry)
    }

    func browse(limit: Int = 80) -> [AppEntry] {
        let now = Date().timeIntervalSince1970
        return entries.sorted { a, b in
            let ba = frecencyBoost(for: a.id, now: now)
            let bb = frecencyBoost(for: b.id, now: now)
            if ba != bb { return ba > bb }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }.prefix(limit).map { $0 }
    }

    func open(_ entry: AppEntry) {
        recordOpen(entry.id)
        guard !Opener.dryRun else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: entry.url, configuration: config)
    }

    func recordOpen(_ id: String) {
        let now = Date().timeIntervalSince1970
        let prev = frecency[id]
        let decayed = prev.map { $0.count * pow(0.5, max(0, now - $0.last) / (14 * 86_400)) } ?? 0
        frecency[id] = (decayed + 1, now)
        var raw: [String: [Double]] = [:]
        raw.reserveCapacity(frecency.count)
        for (k, v) in frecency { raw[k] = [v.count, v.last] }
        defaults.set(raw, forKey: Self.frecencyKey)
    }

    private func frecencyBoost(for id: String, now: TimeInterval) -> Double {
        guard let item = frecency[id] else { return 0 }
        let ageDays = max(0, now - item.last) / 86_400
        let decayed = item.count * pow(0.5, ageDays / 14)
        return min(120, decayed * 18)
    }

    private static func loadFrecency(from defaults: UserDefaults) -> [String: (count: Double, last: TimeInterval)] {
        guard let dict = defaults.dictionary(forKey: frecencyKey) as? [String: [Double]] else { return [:] }
        var out: [String: (Double, TimeInterval)] = [:]
        for (k, v) in dict where v.count == 2 {
            out[k] = (v[0], v[1])
        }
        return out
    }

    /// Reads localized (`InfoPlist.strings` / `InfoPlist.loctable`), unlocalized (`Info.plist`),
    /// and filesystem names so apps missing `LSHasLocalizedDisplayName` or `zh-Hans.lproj` stay searchable.
    nonisolated static func extractNames(
        at url: URL,
        preferSimplifiedChinese: Bool
    ) -> (display: String, english: String, aliases: [String]) {
        let fm = FileManager.default
        let bundle = Bundle(url: url)
        let resources = url.appendingPathComponent("Contents/Resources")
        let fileStem = AppEntry.cleanName(url.deletingPathExtension().lastPathComponent)
            ?? url.deletingPathExtension().lastPathComponent
        let fmDisplay = AppEntry.cleanName(fm.displayName(atPath: url.path))

        var zhHansNames: [String] = []
        var enNames: [String] = []
        var unlocalizedNames: [String] = []
        var allNames: [String] = []

        func appendUnique(_ raw: String?, to target: inout [String]) {
            guard let raw, let cleaned = AppEntry.cleanName(raw) else { return }
            if !target.contains(cleaned) { target.append(cleaned) }
            if !allNames.contains(cleaned) { allNames.append(cleaned) }
        }

        func appendAllOnly(_ raw: String?) {
            guard let raw, let cleaned = AppEntry.cleanName(raw) else { return }
            if !allNames.contains(cleaned) { allNames.append(cleaned) }
        }

        func readInfoPlistStrings(lproj: String) -> [String] {
            let file = resources.appendingPathComponent(lproj).appendingPathComponent("InfoPlist.strings")
            guard let dict = NSDictionary(contentsOf: file) as? [String: Any] else { return [] }
            return ["CFBundleDisplayName", "CFBundleName"].compactMap { dict[$0] as? String }
        }

        let loctable = NSDictionary(contentsOf: resources.appendingPathComponent("InfoPlist.loctable")) as? [String: Any]
        func readLoctable(keys: [String]) -> [String] {
            guard let loctable else { return [] }
            var values: [String] = []
            for lang in keys {
                if let sub = loctable[lang] as? [String: Any] {
                    for key in ["CFBundleDisplayName", "CFBundleName"] {
                        if let text = sub[key] as? String { values.append(text) }
                    }
                }
            }
            return values
        }

        // 1. Simplified Chinese localizations (.strings and .loctable)
        for lproj in ["zh-Hans.lproj", "zh_CN.lproj", "zh-Hans-CN.lproj"] {
            for value in readInfoPlistStrings(lproj: lproj) { appendUnique(value, to: &zhHansNames) }
        }
        for value in readLoctable(keys: ["zh_CN", "zh-Hans"]) { appendUnique(value, to: &zhHansNames) }

        // 2. Traditional Chinese aliases (searchable, not preferred as Simplified Chinese display)
        for lproj in ["zh-Hant.lproj", "zh_TW.lproj", "zh_HK.lproj"] {
            for value in readInfoPlistStrings(lproj: lproj) { appendAllOnly(value) }
        }
        for value in readLoctable(keys: ["zh_HK", "zh_TW"]) { appendAllOnly(value) }

        // 3. English / Base localizations
        for lproj in ["en.lproj", "Base.lproj"] {
            for value in readInfoPlistStrings(lproj: lproj) { appendUnique(value, to: &enNames) }
        }
        for value in readLoctable(keys: ["en", "Base"]) { appendUnique(value, to: &enNames) }

        // 4. Unlocalized Info.plist values and filename stem
        if let info = bundle?.infoDictionary {
            appendUnique(info["CFBundleDisplayName"] as? String, to: &unlocalizedNames)
            appendUnique(info["CFBundleName"] as? String, to: &unlocalizedNames)
        }
        appendUnique(fileStem, to: &unlocalizedNames)

        // 5. Runtime localized Info.plist and Finder displayName
        if let localized = bundle?.localizedInfoDictionary {
            appendAllOnly(localized["CFBundleDisplayName"] as? String)
            appendAllOnly(localized["CFBundleName"] as? String)
        }
        appendAllOnly(fmDisplay)

        let display: String
        if preferSimplifiedChinese {
            display = zhHansNames.first
                ?? unlocalizedNames.first(where: AppEntry.containsCJK)
                ?? fmDisplay
                ?? enNames.first
                ?? fileStem
        } else {
            display = fmDisplay ?? enNames.first ?? fileStem
        }

        let english = enNames.first
            ?? unlocalizedNames.first(where: { !AppEntry.containsCJK($0) })
            ?? fileStem

        return (display, english, allNames)
    }

    nonisolated private static func scan(directories: [URL], preferSimplifiedChinese: Bool) -> [AppEntry] {
        let fm = FileManager.default
        var found: [AppEntry] = []
        var seenPaths = Set<String>()
        var seenBundles = Set<String>()

        func accept(_ url: URL) {
            let standardized = url.standardizedFileURL
            guard standardized.pathExtension.lowercased() == "app" else { return }
            let path = standardized.path
            guard seenPaths.insert(path).inserted else { return }
            let bundle = Bundle(url: standardized)
            let bundleID = bundle?.bundleIdentifier
            if let bundleID, !bundleID.isEmpty, !seenBundles.insert(bundleID).inserted {
                return
            }
            let names = extractNames(at: standardized, preferSimplifiedChinese: preferSimplifiedChinese)
            found.append(AppEntry.make(
                url: standardized,
                displayName: names.display,
                englishName: names.english,
                aliases: names.aliases,
                bundleID: bundleID
            ))
        }

        func walk(_ dir: URL, depth: Int) {
            guard depth >= 0,
                  let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                             options: [.skipsHiddenFiles]) else { return }
            for child in children {
                let ext = child.pathExtension.lowercased()
                if ext == "app" {
                    accept(child)
                } else if depth > 0 {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue {
                        walk(child, depth: depth - 1)
                    }
                }
            }
        }

        for dir in directories {
            walk(dir, depth: 2)
        }
        walk(URL(fileURLWithPath: "/System/Library/CoreServices/Applications"), depth: 1)
        let coreDir = URL(fileURLWithPath: "/System/Library/CoreServices")
        for name in coreServicesWhitelist {
            let url = coreDir.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) { accept(url) }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
