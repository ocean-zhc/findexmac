import AppKit
import FindexKit
import SwiftUI

struct SearchPanelView: View {
    @Bindable var controller: SearchPanelController
    @State private var glassStyle: GlassStyle

    init(controller: SearchPanelController) {
        self.controller = controller
        _glassStyle = State(initialValue: controller.model.settings.glassStyle)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if controller.isExpanded {
                Divider().opacity(glassStyle == .frosted ? 1 : 0.45)
                content.frame(maxHeight: .infinity)
                Divider().opacity(glassStyle == .frosted ? 1 : 0.45)
                footer
            }
        }
        .frame(width: SearchPanelController.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(glassStyle == .frosted ? Color(nsColor: .windowBackgroundColor).opacity(0.62) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(glassStyle == .frosted ? 0.14 : 0.24), lineWidth: 0.75)
        )
        .onReceive(NotificationCenter.default.publisher(for: .appAppearanceChanged)) { _ in
            glassStyle = controller.model.settings.glassStyle
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .semibold)).foregroundStyle(Brand.gradient).frame(width: 24)
            SearchField(text: $controller.query, fontSize: 22,
                        placeholder: controller.session.files.isAutomatic
                            ? L("Search by name, content or meaning…") : controller.session.files.mode.placeholder) {
                controller.field = $0
            }
            if controller.session.searching { ProgressView().controlSize(.small) }
            FindexGlassContainer(spacing: 6) {
                HStack(spacing: 6) {
                    VoiceSearchControls(voice: controller.voice, glassStyle: glassStyle) { text, _ in
                        controller.query = text
                    }
                    Button { controller.openInWindow() } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 12.5, weight: .medium))
                            .frame(width: 26, height: 26)
                            .findexGlass(shape: Circle(), interactive: true, style: glassStyle)
                    }
                    .buttonStyle(.plain)
                    .help(L("Open them in the Findex window (⌘O shows everything)"))
                    .accessibilityLabel(L("Open Findex"))
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(height: SearchPanelController.fieldHeight)
    }

    @ViewBuilder private var content: some View {
        VStack(spacing: 0) {
            if !controller.session.appResults.isEmpty {
                AppLauncherStripView(
                    apps: controller.session.appResults,
                    selectedID: controller.session.selectedAppID,
                    glassStyle: glassStyle,
                    onSelect: { controller.session.selectApp($0) },
                    onOpen: { controller.session.openApp($0); controller.hide() },
                    onReveal: { controller.session.revealApp($0); controller.hide() },
                    onCopy: { app, pathOnly in
                        controller.session.copyApp(app, pathOnly: pathOnly, to: controller.pasteboard)
                    }
                )
                if !controller.results.isEmpty || controller.session.searching {
                    Divider().opacity(glassStyle == .frosted ? 1 : 0.45)
                }
            }
            if let error = controller.session.files.displayError {
                HStack {
                    Text(error).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 4)
                    Button(L("Retry")) { controller.session.refresh() }.controlSize(.small)
                }.padding(.horizontal, 14).padding(.vertical, 6)
                Divider()
            }
            if controller.results.isEmpty {
                if controller.session.appResults.isEmpty || controller.session.searching {
                    VStack(spacing: 10) {
                        Text(controller.session.searching ? L("Searching…") : L("No matching files"))
                            .font(.system(size: 15, weight: .semibold))
                        Text(L("Try fewer filters, a shorter phrase, or words you remember from the file."))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        if controller.session.kindFilter != nil || controller.session.sourceFilter != nil {
                            Button(L("Show All Matches")) {
                                controller.session.kindFilter = nil
                                controller.session.sourceFilter = nil
                            }
                        }
                        if controller.session.files.next != nil { loadMore }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                if !controller.session.appResults.isEmpty {
                    Text(L("Matching Results"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 2)
                }
                HStack(spacing: 0) {
                    resultList.frame(width: SearchPanelController.listWidth)
                    Divider()
                    if let row = controller.selectedRow ?? controller.results.first {
                        CombinedResultDetail(row: row, session: controller.session,
                                             imageSize: CGSize(width: 410, height: 214),
                                             fileImageSize: CGSize(width: 410, height: 214),
                                             open: { controller.session.select(row); controller.openSelected() },
                                             openWith: { controller.session.select(row); controller.openSelected(withApplicationAt: $0) },
                                             beforeChoosingOther: { controller.hide() },
                                             reveal: { controller.session.select(row); controller.revealSelected() },
                                             quickLook: { controller.session.select(row); controller.toggleQuickLook() })
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else { Spacer() }
                }
            }
        }
    }

    private var resultList: some View {
        let selectedID = controller.selectedRow?.id
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(controller.results) { row in
                        PanelResultRowView(
                            row: row,
                            isSelected: row.id == selectedID,
                            glassStyle: glassStyle,
                            pasteboard: controller.pasteboard,
                            onSelect: { controller.select(row) },
                            onOpen: { controller.select(row); controller.openSelected() },
                            onOpenWith: { controller.select(row); controller.openSelected(withApplicationAt: $0) },
                            onWillChooseOther: { controller.hide() },
                            onReveal: { controller.select(row); controller.revealSelected() },
                            onCopy: { controller.session.copy(row, pathOnly: $0, to: controller.pasteboard) },
                            onDrag: { controller.session.recordRecentSearch() }
                        )
                        .equatable()
                        .id(row.id)
                    }
                    if controller.session.files.next != nil { loadMore.padding(8) }
                    if (controller.session.files.isAutomatic || controller.session.files.mode == .meaning),
                       !controller.session.search.results.weaker.isEmpty {
                        Button(controller.showWeaker ? L("Hide Weaker Matches") : L("Show Weaker Matches")) {
                            controller.toggleWeaker()
                        }.controlSize(.small).padding(8)
                    }
                }.padding(8)
            }
            .onChange(of: controller.selection) { _, selected in
                if let selected { proxy.scrollTo(selected) }
            }
        }
    }

    private var loadMore: some View {
        Button(controller.session.files.searching ? L("Loading…") : L("Load More")) {
            controller.session.files.loadMore()
        }.disabled(controller.session.files.searching).controlSize(.small)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(statusText).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            Text(L("↩ Open   ⌘↩ Reveal   ⌘Y Quick Look")).foregroundStyle(.tertiary).lineLimit(1)
        }
        .font(.system(size: 11)).padding(.horizontal, 16).frame(height: 30)
    }

    private var statusText: String {
        if let note = controller.note { return note }
        let count = controller.results.count.formatted()
        var text = controller.results.count == 1 ? L("1 file") : L("\(count) files")
        if controller.session.searching { text += L(" · searching…") }
        if controller.session.files.partial { text += L(" · partial results") }
        if controller.session.files.mode != .automatic { text += " · " + controller.session.files.mode.title }
        if let kind = controller.session.kindFilter { text += " · " + kind.title }
        if let source = controller.session.sourceFilter { text += " · " + source.title }
        return text
    }
}

private struct PanelResultRowView: View, Equatable {
    let row: CombinedSearchResult
    let isSelected: Bool
    let glassStyle: GlassStyle
    let pasteboard: NSPasteboard
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onOpenWith: (URL) -> Void
    let onWillChooseOther: () -> Void
    let onReveal: () -> Void
    let onCopy: (Bool) -> Void
    let onDrag: () -> Void

    static func == (lhs: PanelResultRowView, rhs: PanelResultRowView) -> Bool {
        lhs.row.id == rhs.row.id
            && lhs.isSelected == rhs.isSelected
            && lhs.glassStyle == rhs.glassStyle
            && lhs.row.sources == rhs.row.sources
            && lhs.row.semantic?.place == rhs.row.semantic?.place
            && lhs.row.file?.matches.first?.line == rhs.row.file?.matches.first?.line
            && lhs.row.file?.matches.first?.text == rhs.row.file?.matches.first?.text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ThumbnailView(url: row.url, side: 34, iconOnly: row.kind == .code || row.kind == .folders)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(row.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    if let place = row.semantic?.place { PlaceBadge(text: place) }
                }
                Text(row.folder).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                if let match = row.file?.matches.first {
                    Text("\(match.line): \(match.text.trimmingCharacters(in: .whitespaces))")
                        .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 4) {
                    ForEach(SearchMatchSource.allCases.filter(row.sources.contains)) { source in
                        Text(source.title).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(glassStyle == .frosted ? 0.24 : 0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 0.5)
                    )
            }
        }
        .overlay(FileDragArea(url: row.url, openTitle: row.semantic?.openTitle ?? L("Open"),
                              onClick: onSelect,
                              onOpen: onOpen,
                              onOpenWith: onOpenWith,
                              onWillChooseOther: onWillChooseOther,
                              onReveal: onReveal,
                              onCopy: onCopy,
                              onDrag: onDrag))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ThumbnailView: View {
    static let side: CGFloat = 36
    let url: URL
    var side: CGFloat = ThumbnailView.side
    /// The file type's icon, not a picture of the file.
    var iconOnly = false
    @State private var image: NSImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(nsImage: IconCache.shared.icon(for: url, isDirectory: iconOnly && url.hasDirectoryPath))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(2)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side > 60 ? 8 : 6, style: .continuous))
        .task(id: url) {
            guard !iconOnly else { return }
            image = Thumbnails.shared.cached(url, side: side, scale: scale)
            if image == nil {
                image = await Thumbnails.shared.load(url, side: side, scale: scale)
            }
        }
    }
}

/// Compact language switcher (`中`/`EN`) and offline TinyASR microphone toggle for native search bars.
struct VoiceSearchControls: View {
    @Bindable var voice: VoiceController
    var glassStyle: GlassStyle = .frosted
    let onTranscript: (String, Bool) -> Void

    var body: some View {
        HStack(spacing: 5) {
            Button {
                voice.setLanguage(voice.language == "zh" ? "en" : "zh")
            } label: {
                Text(voice.language == "zh" ? "中" : "EN")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .findexGlass(shape: Capsule(), interactive: true, style: glassStyle)
            }
            .buttonStyle(.plain)
            .help(L("Switch voice recognition language"))
            .accessibilityLabel(L("Switch voice recognition language"))

            Button {
                voice.toggleListening(onTranscript: onTranscript)
            } label: {
                if voice.asrDownloading || voice.asrVerifying {
                    ProgressView().controlSize(.small).frame(width: 26, height: 26)
                } else {
                    Image(systemName: voice.isListening ? "mic.fill" : "mic")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(voice.isListening ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
                        .frame(width: 26, height: 26)
                        .findexGlass(
                            shape: Circle(),
                            interactive: true,
                            tint: voice.isListening ? Color.red.opacity(0.22 + voice.audioLevel * 0.25) : nil,
                            style: glassStyle
                        )
                }
            }
            .buttonStyle(.plain)
            .help(voice.isListening ? L("Stop voice search") : voice.asrReady ? L("Voice search (TinyASR offline)") : voice.statusText)
            .accessibilityLabel(voice.isListening ? L("Stop voice search") : L("Voice search"))
        }
    }
}

/// The search field. AppKit, so the panel and the window can focus it and see its text selection (for ⌘C) directly;
/// the arrows, ↩ and Esc never reach it, because their key monitors take those first.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 22
    let placeholder: String
    var onMake: (NSTextField) -> Void = { _ in }
    /// The field got the cursor (true) or lost it (false).
    var onFocus: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusReportingField()
        field.onFocus = onFocus
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize)
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.setAccessibilityLabel(L("Search"))
        onMake(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        (field as? FocusReportingField)?.onFocus = onFocus
        // While an input method composes (Korean, Japanese, Chinese), the field is ahead of `text` until the syllable
        // is committed, and writing `text` back would cut the composition short ("사어ㅂ" typed for "사업").
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true, field.stringValue != text {
            field.stringValue = text
        }
        if field.placeholderString != placeholder { field.placeholderString = placeholder }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

/// A text field that says when it gets the cursor and when it gives it up (its editing ends).
final class FocusReportingField: NSTextField {
    var onFocus: (Bool) -> Void = { _ in }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus(true) }
        return became
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onFocus(false)
    }
}

/// Click to select, double-click to open, drag to copy the file into Finder, Mail, a chat… (an AppKit dragging
/// source, `FileDragView`).
struct FileDragArea: NSViewRepresentable {
    let url: URL
    /// "Open at 0:06": what double-click and the menu's first item do.
    var openTitle = L("Open")
    let onClick: () -> Void
    let onOpen: () -> Void
    var onOpenWith: ((URL) -> Void)? = nil
    var onWillChooseOther: (() -> Void)? = nil
    var onReveal: (() -> Void)? = nil
    var onCopy: ((Bool) -> Void)? = nil
    var onDrag: (() -> Void)? = nil

    func makeNSView(context: Context) -> FileDragView { FileDragView() }

    func updateNSView(_ view: FileDragView, context: Context) {
        view.url = url
        view.openTitle = openTitle
        view.onClick = onClick
        view.onOpen = onOpen
        view.onOpenWith = onOpenWith
        view.onWillChooseOther = onWillChooseOther
        view.onReveal = onReveal
        view.onCopy = onCopy
        view.onDrag = onDrag
    }
}

final class FileDragView: NSView, NSDraggingSource {
    var url: URL?
    var openTitle = L("Open")
    var onClick: () -> Void = {}
    var onOpen: () -> Void = {}
    var onOpenWith: ((URL) -> Void)?
    var onWillChooseOther: (() -> Void)?
    var onReveal: (() -> Void)?
    var onCopy: ((Bool) -> Void)?
    var onDrag: (() -> Void)?
    private var mouseDownEvent: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            mouseDownEvent = nil
            onOpen()
        } else {
            mouseDownEvent = event
            onClick()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent, let url else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard dx * dx + dy * dy > 9 else { return }
        mouseDownEvent = nil
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let point = convert(down.locationInWindow, from: nil)
        let side: CGFloat = 44
        let image = Thumbnails.shared.cached(url, side: ThumbnailView.side) ?? IconCache.shared.icon(for: url)
        item.setDraggingFrame(NSRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side),
                              contents: image)
        onDrag?()
        beginDraggingSession(with: [item], event: down, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
    }

    /// Right-click: select it, and offer what you'd do with a file.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let url else { return nil }
        onClick()
        let menu = NSMenu()
        menu.addItem(ActionMenuItem(openTitle, symbol: "arrow.up.forward.square") { [onOpen] in onOpen() })
        let openWithHandler = onOpenWith ?? { appURL in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)
        }
        menu.addItem(OpenWith.menuItem(for: url, in: window,
                                       beforeChoosingOther: onWillChooseOther, onOpenWith: openWithHandler))
        menu.addItem(ActionMenuItem(L("Show in Finder"), symbol: "folder") { [onReveal] in
            if let onReveal { onReveal() } else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(L("Copy"), symbol: "doc.on.doc") { [onCopy] in
            if let onCopy {
                onCopy(false)
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
            }
        })
        menu.addItem(ActionMenuItem(L("Copy Path"), symbol: "doc.on.clipboard") { [onCopy] in
            if let onCopy {
                onCopy(true)
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
        })
        return menu
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Copy, never move: dropping a result into a Finder folder must not take it away from where it lives.
        context == .outsideApplication ? [.copy, .generic] : []
    }
}
