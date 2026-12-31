import AppKit
import SwiftUI

nonisolated enum ThemeMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: Self { self }

    var title: String {
        switch self {
        case .system: L("Follow System")
        case .light: L("Light")
        case .dark: L("Dark")
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

nonisolated enum GlassStyle: String, CaseIterable, Identifiable, Sendable {
    case liquidClear
    case liquidRegular
    case frosted

    var id: Self { self }

    var title: String {
        switch self {
        case .liquidClear: L("Liquid Glass (Clear)")
        case .liquidRegular: L("Liquid Glass (Regular)")
        case .frosted: L("Frosted")
        }
    }
}

extension Notification.Name {
    nonisolated static let appAppearanceChanged = Notification.Name("Findex.appAppearanceChanged")
}

/// Shared AppKit backdrop factory so NSPanel and NSWindow share identical native Liquid Glass behavior.
enum FindexBackdropFactory {
    static func makeView(cornerRadius: CGFloat, style: GlassStyle) -> NSView {
        if #available(macOS 26.0, *), style != .frosted {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.style = style == .liquidClear ? .clear : .regular
            return glass
        }
        let effect = NSVisualEffectView()
        effect.material = style == .frosted ? .sidebar : .popover
        effect.state = .active
        effect.blendingMode = .behindWindow
        if cornerRadius > 0 {
            effect.wantsLayer = true
            effect.layer?.cornerRadius = cornerRadius
            effect.layer?.masksToBounds = true
        }
        return effect
    }

    /// Replaces the backdrop peer behind `content` inside a wrapper container without disturbing SwiftUI state.
    static func updateBackdrop(in container: NSView, cornerRadius: CGFloat, style: GlassStyle) {
        guard let old = container.subviews.first else { return }
        let next = makeView(cornerRadius: cornerRadius, style: style)
        next.frame = container.bounds
        next.autoresizingMask = [.width, .height]
        container.replaceSubview(old, with: next)
    }

    static func wrap(_ content: NSView, cornerRadius: CGFloat, style: GlassStyle) -> NSView {
        let container = NSView()
        let backdrop = makeView(cornerRadius: cornerRadius, style: style)
        for view in [backdrop, content] {
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }
        return container
    }
}

/// Native Liquid Glass backdrop for SwiftUI windows (transparent clear/regular glass on macOS 26+, frosted vibrancy fallback).
struct FindexGlassBackdrop: NSViewRepresentable {
    var cornerRadius: CGFloat = 0
    var style: GlassStyle = .liquidClear

    func makeNSView(context: Context) -> BackdropHostView {
        let host = BackdropHostView()
        host.apply(cornerRadius: cornerRadius, style: style)
        return host
    }

    func updateNSView(_ host: BackdropHostView, context: Context) {
        host.apply(cornerRadius: cornerRadius, style: style)
    }

    final class BackdropHostView: NSView {
        private var currentStyle: GlassStyle?
        private var currentRadius: CGFloat = -1

        func apply(cornerRadius: CGFloat, style: GlassStyle) {
            guard currentStyle != style || abs(currentRadius - cornerRadius) > 0.25 else { return }
            currentStyle = style
            currentRadius = cornerRadius
            subviews.forEach { $0.removeFromSuperview() }
            let backdrop = FindexBackdropFactory.makeView(cornerRadius: cornerRadius, style: style)
            backdrop.frame = bounds
            backdrop.autoresizingMask = [.width, .height]
            addSubview(backdrop)
        }
    }
}

/// Groups nearby glass controls into one GPU rendering pass and enables fluid glass morphing on macOS 26+.
struct FindexGlassContainer<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

private struct FindexGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    let style: GlassStyle

    @available(macOS 26.0, *)
    private var resolvedGlass: Glass {
        var glass: Glass = style == .liquidClear ? .clear : .regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive(true) }
        return glass
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(shape.fill(tint ?? Color.primary.opacity(0.065)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
    }

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if style != .frosted {
                content.glassEffect(resolvedGlass, in: shape)
            } else {
                fallback(content)
            }
        } else {
            fallback(content)
        }
    }
}

extension View {
    func findexGlass<S: InsettableShape>(
        shape: S = Capsule(),
        interactive: Bool = false,
        tint: Color? = nil,
        style: GlassStyle = .liquidClear
    ) -> some View {
        modifier(FindexGlassModifier(shape: shape, interactive: interactive, tint: tint, style: style))
    }

    @ViewBuilder
    func findexGlassID<ID: Hashable & Sendable>(_ id: ID?, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else if let id {
            self.matchedGeometryEffect(id: id, in: namespace)
        } else {
            self
        }
    }
}
