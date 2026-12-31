import AppKit
import FindexKit
import Observation
import Quartz
import SwiftUI

enum SearchPhase: Equatable {
    case empty       // nothing typed
    case words       // keyword results, meaning results on the way
    case meaning     // words + meaning: final
    case wordsOnly   // final, but there's no meaning search (the model is downloading, or the encoder failed)
    case codeHint    // "code:" and nothing yet: what to type
    case codeOff     // "code:" without code folders: how to turn code search on
}

/// A compact view of the same search session as the main window, with keyboard navigation and previews.
@Observable
final class SearchPanelController {
    static let width: CGFloat = 780
    static let listWidth: CGFloat = 330
    static let fieldHeight: CGFloat = 56
    static let expandedHeight: CGFloat = 480
    static let typingPause: Duration = .milliseconds(120)
    /// It fades in and out, like Spotlight's panel.
    static let fadeIn: TimeInterval = 0.15
    static let fadeOut: TimeInterval = 0.12
    let session: SearchSession
    var query: String {
        get { session.query }
        set { session.query = newValue }
    }
    var results: [CombinedSearchResult] { session.results }
    var selection: String? { session.selection }
    var phase: SearchPhase { !isExpanded ? .empty : session.searching ? .words : .meaning }
    var isExpanded: Bool { session.files.canSearch || !session.appResults.isEmpty }
    var isCode: Bool { session.search.isCode }
    var showWeaker: Bool { session.search.showWeaker }
    private(set) var note: String?
    var encoder: EngineStatus.Encoder { model.status.encoder }

    @ObservationIgnored let model: AppModel
    @ObservationIgnored private unowned let app: AppController
    @ObservationIgnored private var window: SearchPanelWindow?
    @ObservationIgnored weak var field: NSTextField?
    @ObservationIgnored private var active = false
    @ObservationIgnored private var observationGeneration = 0
    @ObservationIgnored private var finalRevision = -1
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var mouseMonitor: Any?
    @ObservationIgnored private var resignObserver: NSObjectProtocol?
    @ObservationIgnored private var keyWindowObserver: NSObjectProtocol?
    @ObservationIgnored private var shownAt = Date.distantPast
    /// Fading out: still on screen, but gone as far as everything else is concerned.
    @ObservationIgnored private var fading = false
    /// The app that had keyboard focus before the panel opened, so Esc / hotkey toggle restores focus seamlessly.
    @ObservationIgnored private var previousApp: NSRunningApplication?
    @ObservationIgnored private var appearanceObserver: NSObjectProtocol?
    @ObservationIgnored private var activity: NSObjectProtocol?
    /// True once ↑/↓ moved the selection since the last edit: then Space previews instead of typing a space.
    private var navigated: Bool { session.navigated }
    @ObservationIgnored private var noteTask: Task<Void, Never>?
    /// Called when the final results for the current query are on screen (debug hooks use it).
    @ObservationIgnored var onFinalResults: (() -> Void)?
    /// Where ⌘C puts the file (debug runs use a private pasteboard so the real clipboard stays untouched).
    @ObservationIgnored var pasteboard = NSPasteboard.general

    init(app: AppController) {
        self.app = app
        model = app.model
        session = app.searchSession
    }

    var isVisible: Bool { window?.isVisible == true && !fading }
    var windowNumber: Int { window?.windowNumber ?? 0 }
    var isPreviewing: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }
    var voice: VoiceController { app.voice }
    var rowIDs: [String] { results.map(\.id) }
    var rows: [CombinedSearchResult] { results }
    var selectedRow: CombinedSearchResult? { session.selectedResult }

    func openDiskIndex() { openInWindow() }

    /// Builds the panel window offscreen during first idle RunLoop so the first hotkey press shows in <5 ms.
    func prewarm() {
        guard window == nil else { return }
        let built = makeWindow()
        built.alphaValue = 0
        built.orderOut(nil)
    }

    // MARK: Showing

    func toggle() {
        isVisible ? dismiss() : show()
    }

    func show() {
        let started = Date()
        shownAt = started
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != NSRunningApplication.current.processIdentifier {
            previousApp = frontmost
        }
        let window = self.window ?? makeWindow()
        active = true
        observationGeneration += 1
        finalRevision = -1
        Thumbnails.shared.cancelDelayedClear()
        app.engine.prewarm()
        session.activate(.panel)
        observeSearch()
        placeWindow(window)
        if AppController.offscreen { return }
        fading = false   // shown again while it faded out: it comes back from where it got to
        window.ignoresMouseEvents = false
        window.canHide = true
        if !window.isVisible { window.alphaValue = 0 }
        // `.nonactivatingPanel` lets the panel float over fullscreen apps without switching Spaces or hiding the Dock icon.
        if NSApp.isActive {
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
            window.makeKey()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeIn
            window.animator().alphaValue = 1
        }
        if let field {
            window.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)   // like Spotlight: the last query, selected
        }
        installKeyMonitor()
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                             reason: "Search panel open")
        }
        let shown = Date()
        DispatchQueue.main.async {
            // The next turn of the main loop, after the window's first layout and display.
            log("panel: shown in \(ms(since: started, until: shown)), drawn by \(ms(since: started))")
        }
    }

    func hide() {
        app.voice.stopListening()
        active = false
        observationGeneration += 1
        session.deactivate(.panel)
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().dataSource === window {
            QLPreviewPanel.shared().orderOut(nil)
        }
        removeKeyMonitor()
        PreviewPlayback.shared.stop()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        if !session.isActive {
            Thumbnails.shared.scheduleClear(after: 60)
            Previews.shared.clear()
        }
        guard let window, window.isVisible, !fading else { return }
        fading = true
        window.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeOut
            window.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.fading else { return }   // shown again meanwhile
                self.fading = false
                window.orderOut(nil)
                window.canHide = true
                self.app.windowClosed()
            }
        }
    }

    // MARK: Searching

    /// Observation also runs for an offscreen panel, so resize and completion follow the shared searches.
    private func observeSearch() {
        guard active else { return }
        let observedGeneration = observationGeneration
        withObservationTracking {
            _ = session.results
            _ = session.appResults
            _ = session.selectedAppID
            _ = session.searching
            _ = session.query
            _ = session.revision
            _ = session.selection
            _ = session.files.mode
            _ = isExpanded
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.active, self.observationGeneration == observedGeneration else { return }
                self.observeSearch()
            }
        }
        session.reconcileSelection()
        resizeWindow()
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().dataSource === window { updateQuickLook() }
        guard !session.searching, isExpanded, finalRevision != session.revision else { return }
        finalRevision = session.revision
        let revision = session.revision
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active, self.session.revision == revision, !self.session.searching else { return }
            self.onFinalResults?()
        }
    }

    func toggleWeaker() { session.search.showWeaker.toggle() }

    // MARK: Keys

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible, self.owns(event) else { return event }
            return self.handle(event) ? nil : event
        }
        // A click back in the search field: Space types again (after a click on a result, it previewed).
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let field, event.window === field.window else { return event }
            if field.bounds.contains(field.convert(event.locationInWindow, from: nil)) { session.editing() }
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if QLPreviewPanel.sharedPreviewPanelExists(),
                   QLPreviewPanel.shared().isVisible,
                   QLPreviewPanel.shared().dataSource === self.window {
                    return
                }
                self.hide()
            }
        }
        // Another of the app's windows came forward (⌘, or ⌘N while the panel was up): the panel steps away.
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            let became = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let became, became !== self.window, !(became is QLPreviewPanel) else { return }
                self.hide()
            }
        }
    }

    private func removeKeyMonitor() {
        for monitor in [keyMonitor, mouseMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
        keyMonitor = nil
        mouseMonitor = nil
        for observer in [resignObserver, keyWindowObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
        resignObserver = nil
        keyWindowObserver = nil
    }

    /// Keys typed in the panel, or in Quick Look while the panel is the one showing it.
    private func owns(_ event: NSEvent) -> Bool {
        if event.window === window { return true }
        guard QLPreviewPanel.sharedPreviewPanelExists(), let preview = QLPreviewPanel.shared() else { return false }
        return event.window === preview && preview.dataSource === window
    }

    /// True when the key was handled here (it then doesn't reach the search field).
    private func handle(_ event: NSEvent) -> Bool {
        // An input method is composing (Japanese, Chinese…): ↩, the arrows and Esc are its keys until it's done.
        if (field?.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let previewing = QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
        switch event.keyCode {
        case 53:  // Esc
            if previewing { QLPreviewPanel.shared().orderOut(nil) } else { dismiss() }
            return true
        case 125, 126:  // ↓ ↑
            guard modifiers.isEmpty else { return false }
            moveSelection(by: event.keyCode == 125 ? 1 : -1)
            return true
        case 123, 124:  // ← →
            guard modifiers.isEmpty, session.selectedApp != nil, navigated else { return false }
            session.moveApp(by: event.keyCode == 124 ? 1 : -1)
            return true
        case 48:  // Tab
            guard modifiers.isEmpty, !session.appResults.isEmpty else { return false }
            session.moveApp(by: 1)
            return true
        case 36, 76:  // ↩, enter
            if modifiers == .command {
                revealSelected()
            } else if modifiers.isEmpty {
                openSelected()
            } else {
                return false
            }
            return true
        case 49 where modifiers.isEmpty && (navigated || previewing) && selection != nil:  // Space
            toggleQuickLook()
            return true
        case 16 where modifiers == .command:  // ⌘Y
            toggleQuickLook()
            return true
        case 31 where modifiers == .command:  // ⌘O: the same search in the window, for a bigger look
            openInWindow()
            return true
        case 8 where modifiers == .command:
            // ⌘C copies the selected file, except right after you selected some of the query text (the panel opens
            // with the last query selected, and arrowing to a result means you want the file).
            let textSelected = (field?.currentEditor()?.selectedRange.length ?? 0) > 0
            if textSelected, !navigated { return false }
            copySelected()
            return true
        default:
            return false
        }
    }

    func moveSelection(by step: Int) {
        session.move(by: step)
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().dataSource === window { updateQuickLook() }
    }

    func select(_ row: CombinedSearchResult) { session.select(row) }

    // MARK: Actions

    /// ↩: launch the selected app, or open the file in its app at the page or moment that matched.
    func openSelected() {
        if let app = session.selectedApp {
            session.openApp(app)
            hide()
            return
        }
        guard let row = selectedRow else { return }
        session.open(row)
        hide()
    }

    func openSelected(withApplicationAt appURL: URL) {
        guard let row = selectedRow else { return }
        session.open(row, withApplicationAt: appURL)
        hide()
    }

    func revealSelected() {
        if let app = session.selectedApp {
            session.revealApp(app)
            hide()
            return
        }
        guard let row = selectedRow else { return }
        session.reveal(row)
        hide()
    }

    func copySelected() {
        if let app = session.selectedApp {
            session.copyApp(app, to: pasteboard)
            flash(L("Copied \(app.name)"))
            return
        }
        guard let row = selectedRow else { return }
        // As a file, like ⌘C in Finder: paste into a folder, a chat or a mail.
        session.copy(row, to: pasteboard)
        flash(L("Copied \(row.name)"))
    }

    /// Acquire the main window before releasing the panel so the query, filters, pages and selection stay intact.
    func openInWindow() {
        app.showSearchWindow()
        hide()
    }

    /// No folders yet: hide, and open where they're chosen.
    func chooseFolders() {
        hide()
        app.chooseFolders()
    }

    /// An example from the code hint, as if typed.
    func tryExample(_ text: String) {
        query = text
    }

    /// Esc or hotkey toggle: hide, and give keyboard focus back to the app that was active beforehand.
    private func dismiss() {
        let target = previousApp
        previousApp = nil
        let shouldRestore = NSApp.isActive
        hide()
        if shouldRestore, let target, !target.isTerminated {
            target.activate()
        }
    }

    private func flash(_ text: String) {
        note = text
        noteTask?.cancel()
        noteTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            note = nil
        }
    }

    // MARK: Quick Look

    func toggleQuickLook() {
        let panel = QLPreviewPanel.shared()!
        if QLPreviewPanel.sharedPreviewPanelExists(), panel.isVisible {
            panel.orderOut(nil)
        } else if selectedRow != nil {
            session.recordRecentSearch()
            updateQuickLook()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    /// Quick Look shows the selected result at its page or moment.
    private func updateQuickLook() {
        window?.previewURL = selectedRow?.url
        QLPreviewPanel.shared().reloadData()
        QuickLookMoment.show(selectedRow?.semantic, in: QLPreviewPanel.shared())
    }

    // MARK: Window

    private func makeWindow() -> SearchPanelWindow {
        let window = SearchPanelWindow()
        let hosting = NSHostingView(rootView: SearchPanelView(controller: self))
        hosting.sizingOptions = []
        let container = FindexBackdropFactory.wrap(hosting, cornerRadius: 18, style: model.settings.glassStyle)
        window.contentView = container
        if appearanceObserver == nil {
            appearanceObserver = NotificationCenter.default.addObserver(
                forName: .appAppearanceChanged, object: nil, queue: .main
            ) { [weak self, weak container] _ in
                MainActor.assumeIsolated {
                    guard let self, let container else { return }
                    FindexBackdropFactory.updateBackdrop(in: container, cornerRadius: 18, style: self.model.settings.glassStyle)
                }
            }
        }
        self.window = window
        return window
    }

    static let appsOnlyHeight: CGFloat = 190

    private var desiredHeight: CGFloat {
        guard isExpanded else { return Self.fieldHeight }
        if !session.appResults.isEmpty && results.isEmpty && !session.searching {
            return Self.appsOnlyHeight
        }
        return Self.expandedHeight
    }

    /// Centered on the screen with the pointer, a little above the middle, like Spotlight.
    private func placeWindow(_ window: NSWindow) {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let top = area.maxY - area.height * 0.16
        let height = desiredHeight
        window.setFrame(NSRect(x: area.midX - Self.width / 2, y: top - height, width: Self.width, height: height),
                        display: true)
    }

    /// Grows or shrinks downward, keeping the search field where it is.
    private func resizeWindow() {
        guard let window else { return }
        let height = desiredHeight
        guard abs(window.frame.height - height) > 0.5 else { return }
        // Not in the middle of a SwiftUI update: resizing from inside one sizes the view wrong.
        DispatchQueue.main.async {
            var frame = window.frame
            frame.origin.y += frame.height - height
            frame.size.height = height
            window.setFrame(frame, display: true)
        }
    }

    /// Draws the panel into a PNG (see `Snapshot`); the glass doesn't draw that way, so it's on the window color.
    func snapshot(to url: URL) throws {
        try Snapshot.write(window, to: url, cornerRadius: 18)
    }
}

/// The floating non-activating panel: floats over fullscreen Spaces without stealing app activation or switching Spaces.
final class SearchPanelWindow: NSPanel, QLPreviewPanelDataSource {
    /// What Space / ⌘Y previews.
    var previewURL: URL?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: SearchPanelController.width,
                                       height: SearchPanelController.fieldHeight),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false   // the controller hides it, and also tidies up
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Quick Look asks the responder chain who controls it; the panel does. (These come from a nonisolated NSObject
    // category; Quick Look calls them on the main thread.)
    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = self
            // Above the floating search panel.
            panel.level = NSWindow.Level(rawValue: level.rawValue + 1)
        }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURL as NSURL?
    }
}
