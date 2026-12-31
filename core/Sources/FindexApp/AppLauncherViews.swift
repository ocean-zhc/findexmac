import AppKit
import SwiftUI

/// Horizontal uTools / Spotlight-style app launcher strip shown above file results when apps match.
struct AppLauncherStripView: View {
    let apps: [AppEntry]
    let selectedID: String?
    var glassStyle: GlassStyle = .liquidClear
    let onSelect: (AppEntry) -> Void
    let onOpen: (AppEntry) -> Void
    let onReveal: (AppEntry) -> Void
    let onCopy: (AppEntry, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Apps"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(apps) { entry in
                            AppTileCard(
                                entry: entry,
                                isSelected: entry.id == selectedID,
                                glassStyle: glassStyle,
                                onSelect: { onSelect(entry) },
                                onOpen: { onOpen(entry) },
                                onReveal: { onReveal(entry) },
                                onCopy: { onCopy(entry, $0) }
                            )
                            .equatable()
                            .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }
                .frame(height: 88)
                .onChange(of: selectedID) { _, next in
                    if let next, apps.contains(where: { $0.id == next }) {
                        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(next, anchor: .center) }
                    }
                }
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Full-pane responsive app grid shown when the main window's "Apps" filter tab is active.
struct AppLauncherGridView: View {
    let apps: [AppEntry]
    let selectedID: String?
    var glassStyle: GlassStyle = .liquidClear
    let onColumnsChanged: (Int) -> Void
    let onSelect: (AppEntry) -> Void
    let onOpen: (AppEntry) -> Void
    let onReveal: (AppEntry) -> Void
    let onCopy: (AppEntry, Bool) -> Void

    var body: some View {
        let tileMin: CGFloat = 104
        let spacing: CGFloat = 12
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: tileMin, maximum: 132), spacing: spacing)], spacing: spacing) {
                    ForEach(apps) { entry in
                        AppTileCard(
                            entry: entry,
                            isSelected: entry.id == selectedID,
                            glassStyle: glassStyle,
                            tileWidth: 104,
                            onSelect: { onSelect(entry) },
                            onOpen: { onOpen(entry) },
                            onReveal: { onReveal(entry) },
                            onCopy: { onCopy(entry, $0) }
                        )
                        .equatable()
                        .id(entry.id)
                    }
                }
                .padding(16)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                let usable = max(tileMin, width - 32)
                onColumnsChanged(max(1, Int((usable + spacing) / (tileMin + spacing))))
            }
            .onChange(of: selectedID) { _, next in
                if let next, apps.contains(where: { $0.id == next }) {
                    proxy.scrollTo(next)
                }
            }
        }
    }
}

private struct AppTileCard: View, Equatable {
    let entry: AppEntry
    let isSelected: Bool
    let glassStyle: GlassStyle
    var tileWidth: CGFloat = 92
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onReveal: () -> Void
    let onCopy: (Bool) -> Void

    static func == (lhs: AppTileCard, rhs: AppTileCard) -> Bool {
        lhs.entry.id == rhs.entry.id
            && lhs.entry.name == rhs.entry.name
            && lhs.isSelected == rhs.isSelected
            && lhs.glassStyle == rhs.glassStyle
            && lhs.tileWidth == rhs.tileWidth
    }

    var body: some View {
        VStack(spacing: 5) {
            Image(nsImage: IconCache.shared.appIcon(for: entry.url))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 44, height: 44)
                .shadow(color: .black.opacity(0.14), radius: 3, y: 1.5)
            Text(entry.name)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(width: tileWidth, height: 84)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(glassStyle == .frosted ? 0.22 : 0.18)
                                 : Color.primary.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.55) : Color.white.opacity(0.14),
                              lineWidth: isSelected ? 1.5 : 0.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture(count: 2) {
            onSelect()
            onOpen()
        }
        .onTapGesture {
            onSelect()
        }
        .contextMenu {
            Button(L("Launch"), action: onOpen)
            Button(L("Show in Finder"), action: onReveal)
            Divider()
            Button(L("Copy")) { onCopy(false) }
            Button(L("Copy Path")) { onCopy(true) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(entry.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
