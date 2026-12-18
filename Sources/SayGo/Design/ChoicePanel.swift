import SwiftUI

struct Choice: Identifiable, Equatable {
    let id: String
    let label: String
    var icon: String = ""
    var detail: String = ""
    var keywords: String = ""
    var enabled = true
}

struct ChoiceList {
    var rows: [Choice]
    var selected: String? = nil
    var search: String? = nil
    var footer: String? = nil

    func matching(_ query: String) -> [Choice] {
        let tokens = query.split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return rows }
        return rows.filter { row in
            let text = [row.label, row.detail, row.keywords].joined(separator: " ")
            return tokens.allSatisfy { text.localizedStandardContains(String($0)) }
        }
    }

    static func move(_ direction: Int, cursor: String?, in rows: [Choice]) -> String? {
        guard let first = rows.firstIndex(where: \.enabled) else { return nil }
        guard let cursor, let origin = rows.firstIndex(where: { $0.id == cursor }) else {
            return direction >= 0 ? rows[first].id : rows.last(where: \.enabled)?.id
        }
        for distance in 1...rows.count {
            let i = (origin + rows.count + distance * direction) % rows.count
            if rows[i].enabled { return rows[i].id }
        }
        return nil
    }
}

private struct ChoiceTriggerStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.72 : 1)
    }
}

struct ChoiceField: View {
    let t: Words
    let title: String
    let value: String
    var icon = ""
    var hero = false
    var fit = false
    var highlighted = false
    var footerAction: (() -> Void)? = nil
    var options: () -> ChoiceList
    var select: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.typography) private var type
    @Environment(\.accessibilityReduceMotion) private var still
    @FocusState private var focused: Bool
    @State private var open = false
    @State private var over = false

    var body: some View {
        let c = Palette(scheme)
        Button {
            open.toggle()
        } label: {
            HStack(spacing: Grid.gap) {
                if !icon.isEmpty {
                    Glyph(icon, size: hero ? 19 : 16).foregroundStyle(c.accent)
                }
                Text(value).lineLimit(1).minimumScaleFactor(0.85).truncationMode(.tail)
                    .font(type.font(hero ? 15 : 14, .medium))
                    .layoutPriority(-1)
                if !fit { Spacer(minLength: 0) }
                // 锁定时只隐藏箭头，保留占位，文字不会跟着移动。
                Glyph("chevron-down", size: 15).foregroundStyle(c.accent)
                    .rotationEffect(.degrees(open ? 180 : 0)).opacity(enabled ? 1 : 0)
            }
            .foregroundStyle(c.ink)
            .padding(.horizontal, hero ? 14 : 12)
            .padding(.vertical, 3).frame(minHeight: hero ? 43 : Grid.control)
            .background {
                // 锁定时只留图标和文字，看得出是只读。
                GlassInset(shape: Capsule(), selected: open || highlighted).opacity(enabled ? 1 : 0)
            }
            .overlay {
                Capsule().strokeBorder(c.edge).opacity(enabled && !hero ? 1 : 0)
                Capsule().strokeBorder(
                    c.accent.opacity(enabled && (open || over || focused) ? 0.54 : 0),
                    lineWidth: ChoiceMetrics.ring)
            }
            .opacity(enabled ? 1 : 0.91)
            .contentShape(Capsule())
            .animation(still ? nil : Grid.hover, value: open)
            .animation(still ? nil : Grid.hover, value: over)
        }
        .buttonStyle(ChoiceTriggerStyle())
        .focused($focused)
        .onHover { over = $0 }
        .accessibilityLabel(t(title))
        .accessibilityValue(value)
        .help(value)
        .onChange(of: enabled) { _, active in if !active { open = false } }
        .onChange(of: open) { _, visible in if !visible && enabled { focused = true } }
        .popover(isPresented: $open, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            ChoicePanel(t: t, title: title, list: options()) { id in
                guard open, enabled else { return }
                open = false
                if let id { select(id) } else { footerAction?() }
            }
            .environment(\.typography, type)
            .environment(\.colorScheme, scheme)
            .preferredColorScheme(scheme)
        }
    }
}

struct ChoicePanel: View {
    let t: Words
    let title: String
    let list: ChoiceList
    var action: (String?) -> Void
    @State private var query: String
    @State private var cursor: String?
    @State private var hover: String?
    private enum Target: Hashable { case search, list }
    @FocusState private var focus: Target?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dismiss) private var dismiss
    private var c: Palette { Palette(scheme) }
    private var searchable: Bool { list.search != nil || list.rows.count > 7 }
    private var detailed: Bool { list.rows.contains { !$0.detail.isEmpty } }
    private var height: CGFloat { (detailed ? ChoiceMetrics.twoLines : ChoiceMetrics.row) * type.factor }
    private var wide: Bool { detailed || type.factor > 1 || searchable }

    init(t: Words, title: String, list: ChoiceList, query: String = "", action: @escaping (String?) -> Void) {
        self.t = t
        self.title = title
        self.list = list
        self.action = action
        _query = State(initialValue: query)
    }

    var body: some View {
        let rows = list.matching(query)
        VStack(alignment: .leading, spacing: ChoiceMetrics.margin) {
            HStack(spacing: 8) {
                Text(t(title)).font(type.section).accessibilityAddTraits(.isHeader)
                Spacer()
                if searchable {
                    if (CGFloat(rows.count) * (height + ChoiceMetrics.gap) - ChoiceMetrics.gap) > ChoiceMetrics.listHeight {
                        Glyph("chevrons-up-down", size: 14).foregroundStyle(c.hint)
                    }
                    Text(query.isEmpty ? "\(list.rows.count)" : "\(rows.count) / \(list.rows.count)").font(type.caption)
                        .monospacedDigit().foregroundStyle(c.hint)
                }
            }.padding(.horizontal, 9).padding(.top, 7)
            if searchable {
                search(rows).padding(.horizontal, 3)
            }
            if rows.isEmpty {
                empty
            } else {
                choices(rows)
            }
            if let footer = list.footer {
                Line()
                Button {
                    action(nil)
                } label: {
                    HStack(spacing: 9) {
                        Glyph("settings", size: 16)
                        Text(t(footer)).font(type.label)
                        Spacer()
                        Arrow()
                    }.padding(.horizontal, 10).frame(minHeight: 32).contentShape(Rectangle())
                }.buttonStyle(BrandButton(.text))
            }
        }
        .padding(ChoiceMetrics.margin)
        .frame(width: wide ? ChoiceMetrics.expandedWidth : ChoiceMetrics.width)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(c.ink).tint(c.accent)
        .background {
            ZStack {
                if !solid && contrast != .increased { Rectangle().fill(.regularMaterial) }
                LinearGradient(
                    colors: [c.active.opacity(c.dark ? 0.58 : 0.66), c.page.opacity(0.88), c.raised.opacity(0.9)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
            }.background(solid || contrast == .increased ? c.page : .clear)
        }
        .onExitCommand { dismiss() }
        .onAppear { focus = searchable ? .search : .list }
        .onChange(of: query) { _, _ in
            hover = nil
            cursor = list.matching(query).first(where: \.enabled)?.id
        }
        .onKeyPress(.downArrow) {
            move(1, in: rows)
            return .handled
        }
        .onKeyPress(.upArrow) {
            move(-1, in: rows)
            return .handled
        }
    }

    private func move(_ direction: Int, in rows: [Choice]) {
        hover = nil
        cursor = ChoiceList.move(direction, cursor: cursor ?? list.selected, in: rows)
    }

    private func accept(_ rows: [Choice]) {
        if let id = cursor ?? list.selected, rows.contains(where: { $0.id == id && $0.enabled }) {
            action(id)
        } else if let id = rows.first(where: \.enabled)?.id {
            action(id)
        }
    }

    private func search(_ rows: [Choice]) -> some View {
        let label = t(list.search ?? "搜索选项")
        return HStack(spacing: 8) {
            Glyph("search", size: 17).foregroundStyle(c.hint)
            TextField(label, text: $query).font(type.body).textFieldStyle(.plain)
                .accessibilityLabel(label).focused($focus, equals: .search)
                .onSubmit { accept(rows) }
            if !query.isEmpty {
                Button {
                    query = ""
                    focus = .search
                } label: {
                    Glyph("x", size: 14).frame(width: 24, height: 24)
                }.buttonStyle(.plain).accessibilityLabel(t("清空搜索"))
            }
        }
        .padding(.horizontal, 11).frame(height: 37 * type.factor)
        .background(c.raised, in: RoundedRectangle(cornerRadius: Grid.controlRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Grid.controlRadius).strokeBorder(
                focus == .search ? c.accent.opacity(0.64) : c.edge)
        }
    }

    private var empty: some View {
        VStack(spacing: Grid.gap) {
            Glyph("search", size: 24)
            Text(t(query.isEmpty ? "没有可用选项" : "没有匹配的选项")).font(type.label)
            if !query.isEmpty {
                Button(t("清空搜索")) {
                    query = ""
                    focus = .search
                }.buttonStyle(BrandButton(.text))
            }
        }.frame(maxWidth: .infinity, minHeight: 147).foregroundStyle(c.hint)
    }

    private func choices(_ rows: [Choice]) -> some View {
        let contentHeight = (height + ChoiceMetrics.gap) * CGFloat(max(1, rows.count)) - ChoiceMetrics.gap
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: ChoiceMetrics.gap) {
                    ForEach(rows) { row in
                        option(row).id(row.id)
                    }
                }
            }
            .scrollIndicators(.visible)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(ChoiceMetrics.listHeight, contentHeight))
            .focusable(!searchable)
            .focusEffectDisabled()
            .focused($focus, equals: .list)
            .onKeyPress(.return) {
                guard !searchable else { return .ignored }
                accept(rows)
                return .handled
            }
            .onAppear { if let selected = list.selected { proxy.scrollTo(selected, anchor: .center) } }
            .onChange(of: cursor) { _, id in if let id { proxy.scrollTo(id) } }
            .onChange(of: query) { _, _ in if let id = rows.first?.id { proxy.scrollTo(id, anchor: .top) } }
        }
    }

    private func option(_ row: Choice) -> some View {
        let selected = row.id == list.selected
        let active = (hover ?? cursor) == row.id
        let shape = RoundedRectangle(cornerRadius: Grid.controlRadius, style: .continuous)
        return Button {
            action(row.id)
        } label: {
            HStack(spacing: 12) {
                if !row.icon.isEmpty {
                    Glyph(row.icon, size: ChoiceMetrics.icon).foregroundStyle(c.accent).frame(width: 23)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.label).font(selected ? type.button : type.label).lineLimit(1)
                        .truncationMode(.middle)
                    if !row.detail.isEmpty {
                        Text(row.detail).font(type.caption).foregroundStyle(c.hint).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                if selected { Glyph("check", size: 18).foregroundStyle(c.accent) }
            }
            .padding(.horizontal, 12)
            .frame(height: height)
            .contentShape(shape)
            .background {
                if selected {
                    shape.fill(
                        LinearGradient(
                            colors: [c.active, c.amber.opacity(c.dark ? 0.22 : 0.44)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                    shape.strokeBorder(c.highlight)
                } else if active {
                    shape.fill(c.accent.opacity(0.075))
                }
                if active || (contrast == .increased && selected) {
                    shape.strokeBorder(c.accent.opacity(0.64), lineWidth: ChoiceMetrics.ring)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside && row.enabled { hover = row.id } else if hover == row.id { hover = nil }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(!row.enabled)
        .help([row.label, row.detail, row.keywords].filter { !$0.isEmpty }.joined(separator: " · "))
    }
}
