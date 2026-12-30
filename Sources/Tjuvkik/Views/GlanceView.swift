import AppKit
import SwiftUI
import TjuvkikCore

/// The Framed Bento board: tiles on the config's grid, drawn at the glance's zoom.
struct GlanceView: View {
    let model: GlanceModel
    let store: ConfigStore
    let onFocusEntries: ([FocusEntry]) -> Void
    let onScrollItems: ([ScrollItem]) -> Void
    let onScroll: (String, Int) -> Void
    let panels: PanelStore
    /// A click between the tiles.
    let onBackgroundClick: () -> Void
    let onAction: (Tile, RowAction) -> Void
    let menu: (Tile) -> TileMenu

    /// The hint bar's height and its gap to the board at zoom 1, added below the board.
    static let hintSpace: CGFloat = 38

    var body: some View {
        let config = store.config
        let theme = config.theme(dark: model.systemIsDark).zoomed(model.zoom)
        let focus = model.showsFocus ? model.focused : nil
        VStack(spacing: theme.z(10)) {
            BoardView(config: config, theme: theme, states: panels.states, isVisible: model.isVisible,
                      onAction: onAction, menu: menu, onBackgroundClick: onBackgroundClick,
                      focus: focus, onFocusEntries: onFocusEntries,
                      scroll: model.scroll, scrollStates: model.scrollStates, onScroll: onScroll, onScrollItems: onScrollItems)
                .overlayPreferenceValue(PeekEntriesKey.self) { entries in
                    PeekLayer(entries: entries, focus: focus, input: model.input, hidden: model.menu != nil || !model.isVisible, theme: theme)
                }
                .overlay(alignment: .topLeading) {
                    if let actions = model.menu, let focus {
                        GeometryReader { geometry in
                            ActionMenuView(menu: actions, theme: theme)
                                .fixedSize()
                                .offset(Self.menuOffset(below: focus.frame, rows: actions.commands.count, in: geometry.size, theme: theme))
                        }
                    }
                }
                .overlay(alignment: .topLeading) {
                    GeometryReader { geometry in
                        HintBar(hints: GlanceCommand.hints(for: focus.map { $0.action } ?? nil), jumpKey: config.jumpKey, theme: theme)
                            .opacity(focus != nil && model.isVisible ? 1 : 0)
                            .frame(width: geometry.size.width)
                            .offset(y: Self.tilesBottom(config, in: geometry.size, theme: theme) + theme.z(10))
                            .allowsHitTesting(false)
                    }
                }
            // Room for the hint bar when the tiles reach the board's bottom.
            Color.clear
                .frame(height: theme.z(Self.hintSpace - 10))
                .contentShape(Rectangle())
                .onTapGesture(perform: onBackgroundClick)
        }
        .environment(\.isShown, model.isVisible)
    }

    /// The bottom of the lowest tile, so the hint bar sits right under it, not under empty rows.
    private static func tilesBottom(_ config: Config, in board: CGSize, theme: Theme) -> CGFloat {
        let rows = config.tiles.compactMap(\.slot).map { $0.row + $0.rows }.max() ?? config.grid.rows
        let cell = BentoGeometry.cell(in: board, grid: config.grid, board: theme.board)
        return CGFloat(theme.board.inset) + BentoGeometry.size(columns: 1, rows: rows, cell: cell, board: theme.board).height
    }

    /// Under the row's right end, or above it when there's no room, kept on the board.
    private static func menuOffset(below row: CGRect, rows: Int, in board: CGSize, theme: Theme) -> CGSize {
        let width = theme.z(240), height = theme.z(CGFloat(rows) * 27 + 10), space = theme.z(4)
        let x = min(max(row.maxX - width, 0), board.width - width)
        let y = row.maxY + space + height <= board.height ? row.maxY + space : max(row.minY - space - height, 0)
        return CGSize(width: x, height: y)
    }
}

/// A tile's right-click menu in the glance.
struct TileMenu {
    var runNow: () -> Void = {}
    var openConfig: () -> Void = {}
    var showInFinder: () -> Void = {}
    var openSettings: () -> Void = {}
}

/// One panel: its header, its content and its last error. `solid` draws the background without
/// the blur, for rendering outside the glance.
struct TileView: View {
    let tile: Tile
    let state: PanelStore.State?
    let theme: Theme
    let index: Int
    let isVisible: Bool
    var solid = false
    /// Set by the glance, where rows with a `url` or `command` click.
    var onAction: ((RowAction) -> Void)?
    var menu: TileMenu?
    /// List items scrolled away at the top, and what's out of view, in the glance.
    var scroll = 0
    var scrollState: TileScrollState?
    /// Set by the glance: scrolls by that many items, down when positive.
    var onScroll: ((Int) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let radius = CGFloat(theme.radius)
        let padding = CGFloat(theme.tile.padding)
        // Content may draw into the padding at the sides, and at the bottom unless an error is
        // shown there.
        let bleed = TileBleed(horizontal: padding, bottom: state?.error == nil ? padding : 0)
        VStack(alignment: .leading, spacing: theme.z(8)) {
            HStack(spacing: theme.z(6)) {
                Text(tile.title)
                    .font(theme.font(12, weight: .semibold))
                    .foregroundStyle(Color(theme.secondaryText))
                    .textCase(theme.tile.uppercaseTitle ? .uppercase : nil)
                if theme.tile.showKind {
                    Text(state?.content?.type?.rawValue ?? tile.typeName)
                        .font(theme.font(9.5, weight: .medium, mono: true))
                        .foregroundStyle(Color(theme.tertiaryText))
                        .padding(.horizontal, theme.z(5))
                        .padding(.vertical, theme.z(1))
                        .background(Color(theme.well), in: RoundedRectangle(cornerRadius: theme.z(4)))
                }
                Spacer()
                if state?.error != nil && state?.content != nil {
                    Text("stale").font(theme.font(10.5, weight: .medium)).foregroundStyle(Color(theme.warning))
                } else if let state, state.running, tile.mode == .interval, state.content != nil,
                          let updated = state.updated, Date().timeIntervalSince(updated) >= tile.every {
                    Text("updating…")
                        .font(theme.font(10.5))
                        .foregroundStyle(Color(theme.tertiaryText))
                } else if theme.tile.showInterval {
                    Text(tile.mode == .stream ? "live" : "every \(Duration.seconds(tile.every).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow)))")
                        .font(theme.font(10.5))
                        .foregroundStyle(Color(theme.tertiaryText))
                }
            }
            content
                .environment(\.tileBleed, bleed)
                .environment(\.tileScroll, scroll)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipShape(BleedClip(bleed: bleed))
            if let error = state?.error {
                Text(error)
                    .font(theme.font(10.5))
                    .foregroundStyle(Color(theme.error))
                    .lineLimit(2)
            }
        }
        .padding(padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottomTrailing) {
            if let hint = scrollState.flatMap(Self.scrollHint) {
                Text(hint)
                    .font(theme.font(9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color(theme.tertiaryText))
                    .padding(.horizontal, theme.z(5))
                    .padding(.vertical, theme.z(1))
                    .background(Color(theme.well), in: Capsule())
                    .padding(.trailing, padding)
                    .padding(.bottom, max(padding / 2 - theme.z(6), theme.z(2)))
                    .allowsHitTesting(false)
            }
        }
        .scrollsWithWheel(step: theme.z(22))
        .environment(\.scrollTile, onScroll)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .background {
            if theme.blur && !reduceTransparency && !solid {
                ZStack {
                    VisualEffect(cornerRadius: radius, appearance: theme.appearance, material: theme.material)
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color(theme.panel))
                }
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(reduceTransparency || solid ? theme.panel.opaque : theme.panel))
            }
        }
        .overlay {
            if theme.tile.border > 0 {
                RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color(theme.line), lineWidth: theme.tile.border)
            }
        }
        .shadow(
            color: theme.tile.shadow ? .black.opacity(theme.blur ? 0.18 : 0.35) : .clear,
            radius: theme.tile.shadow ? theme.z(18) : 0, y: theme.tile.shadow ? theme.z(10) : 0
        )
        .opacity(isVisible ? 1 : 0)
        .scaleEffect(isVisible || reduceMotion ? 1 : 0.97)
        .animation(.easeOut(duration: 0.22).delay(Double(index) * 0.03), value: isVisible)
        .environment(\.performRow, onAction)
        .environment(\.peekEnabled, onAction != nil && isVisible)
        .environment(\.focusTile, tile.id)
        .modifier(TileFocusEntry(tile: tile.id, radius: radius, active: onAction != nil))
        .tileMenu(menu)
    }

    /// "↑ 2  ↓ 5": how many list items are out of view above and below, or nil when none are.
    private static func scrollHint(_ state: TileScrollState) -> String? {
        let parts = (state.above > 0 ? ["↑ \(state.above)"] : []) + (state.below > 0 ? ["↓ \(state.below)"] : [])
        return parts.isEmpty ? nil : parts.joined(separator: "  ")
    }

    @ViewBuilder private var content: some View {
        switch state?.content {
        case .rows(let rows):
            RowsView(content: rows, theme: theme)
        case .text(let text):
            TextOutputView(text: text, theme: theme)
        case .tail(let text):
            TextOutputView(text: text, tail: true, theme: theme)
        case .chart(let content):
            ChartView(content: content, size: tile.size, theme: theme)
        case .meters(let content):
            MetersView(content: content, size: tile.size, theme: theme)
        case .grid(let content):
            GridView(content: content, size: tile.size, theme: theme)
        case .timeline(let content):
            TimelineContentView(content: content, size: tile.size, theme: theme)
        case .stats(let content):
            StatsView(content: content, size: tile.size, theme: theme)
        case .markdown(let content):
            MarkdownView(content: content, size: tile.size, theme: theme)
        case .keyvalue(let content):
            KeyValueView(content: content, size: tile.size, theme: theme)
        case .table(let content):
            TableView(content: content, size: tile.size, theme: theme)
        case .feed(let content):
            FeedView(content: content, size: tile.size, theme: theme)
        case .checklist(let content):
            ChecklistView(content: content, size: tile.size, theme: theme)
        case nil:
            if state?.error == nil {
                Text("Loading…").font(theme.font(11.5)).foregroundStyle(Color(theme.tertiaryText))
            }
        }
    }
}

/// The whole tile as a focus target, reported only in the glance.
private struct TileFocusEntry: ViewModifier {
    let tile: String
    let radius: CGFloat
    let active: Bool

    func body(content: Content) -> some View {
        if active { content.focusEntry(tile: tile, action: nil, radius: radius) } else { content }
    }
}

private extension View {
    @ViewBuilder func tileMenu(_ menu: TileMenu?) -> some View {
        if let menu {
            contextMenu {
                Button("Run Now", action: menu.runNow)
                Button("Open panel.jsonc", action: menu.openConfig)
                Button("Show in Finder", action: menu.showInFinder)
                Divider()
                Button("Settings…", action: menu.openSettings)
            }
        } else {
            self
        }
    }
}

/// The content's frame, widened by how far it may bleed into the tile's padding.
private struct BleedClip: Shape {
    let bleed: TileBleed

    func path(in rect: CGRect) -> Path {
        Path(CGRect(
            x: rect.minX - bleed.horizontal,
            y: rect.minY,
            width: rect.width + bleed.horizontal * 2,
            height: rect.height + bleed.bottom
        ))
    }
}
