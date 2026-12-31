import Foundation
import Testing
@testable import FindexKit
@testable import DiskIndexModelSupport

@MainActor @Test func appIndexMatchesEnglishChinesePinyinAndInitials() {
    let suite = "Findex.AppIndexTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let apps = [
        AppEntry.make(url: URL(fileURLWithPath: "/Applications/Findex.app"), displayName: "Findex", englishName: "Findex"),
        AppEntry.make(url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app"), displayName: "Visual Studio Code", englishName: "Visual Studio Code"),
        AppEntry.make(url: URL(fileURLWithPath: "/Applications/WeChat.app"), displayName: "微信", englishName: "WeChat"),
        AppEntry.make(url: URL(fileURLWithPath: "/System/Applications/System Settings.app"), displayName: "系统设置", englishName: "System Settings"),
    ]
    let index = AppIndex(defaults: defaults, preloaded: apps)

    #expect(index.search("findex").first?.name == "Findex")
    #expect(index.search("vsc").first?.englishName == "Visual Studio Code")
    #expect(index.search("wx").first?.name == "微信")
    #expect(index.search("weixin").first?.name == "微信")
    #expect(index.search("微信").first?.name == "微信")
    #expect(index.search("xtsz").first?.name == "系统设置")
    #expect(index.search("settings").first?.name == "系统设置")
    #expect(index.search("zzqxx").isEmpty)
}

@MainActor @Test func appIndexFrecencyPromotesLaunchedApp() {
    let suite = "Findex.AppIndexFrecency.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let alpha = AppEntry.make(url: URL(fileURLWithPath: "/Applications/AlphaTool.app"), displayName: "AlphaTool", englishName: "AlphaTool")
    let gamma = AppEntry.make(url: URL(fileURLWithPath: "/Applications/GammaTool.app"), displayName: "GammaTool", englishName: "GammaTool")
    let index = AppIndex(defaults: defaults, preloaded: [alpha, gamma])

    #expect(index.search("tool").first?.id == alpha.id)
    index.recordOpen(gamma.id)
    index.recordOpen(gamma.id)
    #expect(index.search("tool").first?.id == gamma.id)
}

@MainActor @Test func sessionTransitionsBetweenAppsAndFiles() async throws {
    let suite = "Findex.AppSessionNav.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let findex = AppEntry.make(url: URL(fileURLWithPath: "/Applications/Findex.app"), displayName: "Findex", englishName: "Findex")
    let finder = AppEntry.make(url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), displayName: "访达", englishName: "Finder")
    let appIndex = AppIndex(defaults: defaults, preloaded: [findex, finder])
    let engine = Engine()
    engine.hits = [
        SearchHit(path: "/tmp/findex-notes.md", kind: .doc, score: 2, z: 3, cosine: 0.7,
                  keywordRank: 1, segment: .name, segmentID: 1, loc: nil, locEnd: nil,
                  excerpt: nil, modified: 1_800_000_000, size: 100, info: [:])
    ]
    let session = SearchSession(engine: engine, appIndex: appIndex, defaults: defaults)
    session.activate(.window)
    defer { session.deactivate(.window) }
    session.query = "find"
    for _ in 0..<100 {
        if !session.results.isEmpty { break }
        try await Task.sleep(for: .milliseconds(15))
    }

    #expect(session.appResults.count == 2)
    let firstID = session.appResults[0].id
    let secondID = session.appResults[1].id
    #expect(Set([firstID, secondID]) == Set([findex.id, finder.id]))
    #expect(session.selectedApp?.id == firstID)
    #expect(session.selectedResult == nil)

    session.moveApp(by: 1)
    #expect(session.selectedApp?.id == secondID)

    session.move(by: 1)
    #expect(session.selectedApp == nil)
    #expect(session.selectedResult?.id == "/tmp/findex-notes.md")

    session.move(by: -1)
    #expect(session.selectedApp?.id == firstID)
    #expect(session.selectedResult == nil)

    session.kindFilter = .apps
    session.query = ""
    #expect(session.appResults.count == 2)
}

@MainActor @Test func appIndexMatchesWeChatAndWeComAliases() {
    let suite = "Findex.AppIndexWeChat.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let wechat = AppEntry.make(
        url: URL(fileURLWithPath: "/Applications/WeChat.app"),
        displayName: "微信",
        englishName: "WeChat",
        aliases: ["微信", "WeChat"]
    )
    let wecom = AppEntry.make(
        url: URL(fileURLWithPath: "/Applications/企业微信.app"),
        displayName: "企业微信",
        englishName: "WeCom",
        aliases: ["WeCom", "企业微信"]
    )
    let index = AppIndex(defaults: defaults, preloaded: [wechat, wecom])

    let zhHits = index.search("微信")
    #expect(zhHits.map(\.id) == [wechat.id, wecom.id])
    #expect(index.search("wx").first?.id == wechat.id)
    #expect(index.search("weixin").first?.id == wechat.id)
    #expect(index.search("wechat").first?.id == wechat.id)
    #expect(index.search("wecom").first?.id == wecom.id)
    #expect(index.search("qywx").first?.id == wecom.id)
}

@Test func appIndexExtractsNamesFromStringsAndLoctable() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("findex-app-names-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }

    func writePlist(_ dict: [String: Any], to url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: url)
    }

    // 1. WeChat.app: Info.plist=WeChat, zh-Hans.lproj/InfoPlist.strings=微信, no LSHasLocalizedDisplayName
    let wechatURL = root.appendingPathComponent("WeChat.app")
    try writePlist(
        ["CFBundleDisplayName": "WeChat", "CFBundleName": "WeChat", "CFBundleIdentifier": "com.tencent.xinWeChat"],
        to: wechatURL.appendingPathComponent("Contents/Info.plist")
    )
    try writePlist(
        ["CFBundleDisplayName": "微信", "CFBundleName": "微信"],
        to: wechatURL.appendingPathComponent("Contents/Resources/zh-Hans.lproj/InfoPlist.strings")
    )
    let wechatNames = AppIndex.extractNames(at: wechatURL, preferSimplifiedChinese: true)
    #expect(wechatNames.display == "微信")
    #expect(wechatNames.aliases.contains("微信"))
    #expect(wechatNames.aliases.contains("WeChat"))

    // 2. 企业微信.app: Info.plist CFBundleDisplayName=企业微信, only en.lproj/InfoPlist.strings=WeCom
    let wecomURL = root.appendingPathComponent("企业微信.app")
    try writePlist(
        ["CFBundleDisplayName": "企业微信", "CFBundleIdentifier": "com.tencent.WeWorkMac"],
        to: wecomURL.appendingPathComponent("Contents/Info.plist")
    )
    try writePlist(
        ["CFBundleDisplayName": "WeCom", "CFBundleName": "WeCom"],
        to: wecomURL.appendingPathComponent("Contents/Resources/en.lproj/InfoPlist.strings")
    )
    let wecomNames = AppIndex.extractNames(at: wecomURL, preferSimplifiedChinese: true)
    #expect(wecomNames.display == "企业微信")
    #expect(wecomNames.aliases.contains("企业微信"))
    #expect(wecomNames.aliases.contains("WeCom"))

    // 3. Notes.app: InfoPlist.loctable with zh_CN=备忘录 and en=Notes
    let notesURL = root.appendingPathComponent("Notes.app")
    try writePlist(
        ["CFBundleName": "Notes", "CFBundleIdentifier": "com.apple.Notes"],
        to: notesURL.appendingPathComponent("Contents/Info.plist")
    )
    try writePlist(
        [
            "zh_CN": ["CFBundleDisplayName": "备忘录", "CFBundleName": "备忘录"],
            "en": ["CFBundleDisplayName": "Notes", "CFBundleName": "Notes"],
        ],
        to: notesURL.appendingPathComponent("Contents/Resources/InfoPlist.loctable")
    )
    let notesNames = AppIndex.extractNames(at: notesURL, preferSimplifiedChinese: true)
    #expect(notesNames.display == "备忘录")
    #expect(notesNames.aliases.contains("备忘录"))
    #expect(notesNames.aliases.contains("Notes"))
}
