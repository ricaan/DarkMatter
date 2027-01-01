import AppKit
import SwiftUI

/// Rich blocks the model can write inside a normal Markdown answer.
enum ResponseFormat {
    static let instructions = """
    Answer formats (write labels in the user's language):
    - When reporting results with several areas or checks, use a Markdown table whose last column is the status, with only one of: Aprobado, En evaluación, Pendiente, No aprobado (or Passed, In progress, Pending, Failed).
    - When a task ends and there are real next steps, finish with one block like this. `( )` = pick one, `[ ]` = pick several, `(x)`/`[x]` = recommended. Never use it for a finished chat with nothing left to do. Always write the ```options line before it and ``` after it, also later in the chat.
    ```options
    # ¿Cómo seguimos?
    Siguiente paso:
    (x) First option
    ( ) Second option
    También:
    [ ] Extra
    ```
    - When the user asks for a prompt, message, email or other text to reuse, put only that text inside a ```prompt block.
    """

    static func isOptions(_ lang: String) -> Bool { ["options", "opciones"].contains(lang.lowercased()) }

    static func isWriting(_ lang: String) -> Bool {
        ["prompt", "writing", "texto", "email", "mensaje", "message"].contains(lang.lowercased())
    }

    struct Fence: Equatable {
        var lang: String
        var body: String
        var closed: Bool
        var nextLine: Int
    }

    /// Reads the fenced block that opens at `start`. Writing blocks may hold nested code fences.
    static func readFence(_ lines: [String], at start: Int) -> Fence {
        let open = lines[start].trimmingCharacters(in: .whitespaces)
        let ticks = open.prefix { $0 == "`" }.count
        let lang = String(open.dropFirst(ticks)).trimmingCharacters(in: .whitespaces)
        var body: [String] = []
        var depth = 0
        var i = start + 1
        while i < lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            let n = t.prefix { $0 == "`" }.count
            if n >= 3 {
                let bare = t.count == n
                if bare && n >= ticks && depth == 0 {
                    return Fence(lang: lang, body: body.joined(separator: "\n"), closed: true, nextLine: i + 1)
                }
                if isWriting(lang) { depth = bare ? max(0, depth - 1) : depth + 1 }
            }
            body.append(lines[i])
            i += 1
        }
        return Fence(lang: lang, body: body.joined(separator: "\n"), closed: false, nextLine: i)
    }

    private static func isOption(_ line: String) -> Bool {
        line.range(of: #"^([-*•]\s+)?(\([ xX]?\)|\[[ xX]?\])\s+(?!=>)\S"#, options: .regularExpression) != nil
    }

    /// Models often forget the fence. Reads the choices that start at `start`, with their titles, when it is clear
    /// that they are choices: round marks, or boxes under a question. A plain task list stays a list.
    static func readLooseOptions(_ lines: [String], at start: Int) -> (body: String, nextLine: Int)? {
        func line(_ i: Int) -> String { lines[i].trimmingCharacters(in: .whitespaces) }
        func isHeading(_ t: String) -> Bool { t.range(of: #"^#{1,6}\s+\S"#, options: .regularExpression) != nil }
        func isTitle(_ t: String) -> Bool {
            let bare = t.replacingOccurrences(of: "*", with: "")
            return t.count <= 90 && !t.hasPrefix("- ") && !t.hasPrefix("* ") && (bare.hasSuffix(":") || (bare.hasPrefix("¿") && bare.hasSuffix("?")))
        }
        let first = line(start)
        guard isOption(first) || isHeading(first) || isTitle(first) else { return nil }
        var body: [String] = [], end = start, options = 0, round = false, asks = false, kept = 0, i = start
        while i < lines.count {
            let t = line(i)
            if isOption(t) {
                options += 1
                round = round || t.contains(where: { $0 == "(" }) && t.range(of: #"^([-*•]\s+)?\("#, options: .regularExpression) != nil
                body.append(t)
                end = i + 1
                kept = body.count
            } else if isHeading(t) {
                guard options == 0, body.isEmpty else { break }
                asks = t.hasSuffix("?")
                body.append(t)
            } else if isTitle(t) {
                asks = asks || t.replacingOccurrences(of: "*", with: "").hasSuffix("?")
                body.append(t.replacingOccurrences(of: "**", with: ""))
            } else if !t.isEmpty {
                break
            }
            i += 1
        }
        guard options >= 2, round || asks else { return nil }
        return (body.prefix(kept).joined(separator: "\n"), end)
    }

    /// The same text without the choices written outside a fence.
    static func removingLooseOptions(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        var kept: [String] = [], i = 0, found = false
        while i < lines.count {
            if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                let next = readFence(lines, at: i).nextLine
                kept += lines[i..<next]
                i = next
            } else if let loose = readLooseOptions(lines, at: i) {
                found = true
                i = loose.nextLine
            } else {
                kept.append(lines[i])
                i += 1
            }
        }
        return found ? kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) : text
    }
}

// MARK: - Status table

enum StatusTone: Equatable {
    case success, warning, danger

    private static let words: [String: StatusTone] = {
        var map: [String: StatusTone] = [:]
        for w in ["aprobado", "aprobada", "completado", "completada", "completo", "hecho", "listo", "correcto", "ok", "passed", "pass", "done", "complete", "completed", "success"] { map[w] = .success }
        for w in ["pendiente", "en evaluacion", "en progreso", "en curso", "parcial", "sin probar", "omitido", "pending", "in progress", "partial", "not tested", "skipped"] { map[w] = .warning }
        for w in ["no aprobado", "no aprobada", "fallo", "fallido", "fallida", "error", "bloqueado", "bloqueada", "failed", "fail", "not passed", "blocked"] { map[w] = .danger }
        return map
    }()

    static func label(_ cell: String) -> String {
        cell.trimmingCharacters(in: CharacterSet.letters.union(.decimalDigits).inverted)
    }

    /// Only whole-cell statuses count, so ordinary text is never painted.
    static func of(_ cell: String) -> StatusTone? {
        words[label(cell).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))]
    }

    static func hasStatus(headers: [String], rows: [[String]]) -> Bool {
        headers.count > 1 && rows.contains { $0.dropFirst().contains { of($0) != nil } }
    }

    var foreground: Color {
        switch self {
        case .success: return DMTheme.adaptive(light: 0x2E7D32, dark: 0x8FDCAB)
        case .warning: return DMTheme.adaptive(light: 0x8A3B12, dark: 0xF5BF7C)
        case .danger: return DMTheme.adaptive(light: 0xB3261E, dark: 0xFF9A94)
        }
    }

    var background: Color {
        switch self {
        case .success: return DMTheme.adaptive(light: 0xE6F4E7, dark: 0x1F3D2B)
        case .warning: return DMTheme.adaptive(light: 0xFCE9DF, dark: 0x47331C)
        case .danger: return DMTheme.adaptive(light: 0xFBE3E2, dark: 0x4A2424)
        }
    }
}

/// Every table of an answer. Columns line up, short ones take the room they need and long text wraps.
struct ChatTableView: View {
    let headers: [String]
    let rows: [[String]]
    /// Past this many columns the table scrolls sideways instead of squeezing the text.
    private static let mostColumns = 8

    var body: some View {
        Group {
            if headers.count > Self.mostColumns {
                ScrollView(.horizontal) { table.frame(width: CGFloat(headers.count) * 120) }
            } else {
                table
            }
        }
        .padding(.vertical, 4)
        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
    }

    private var table: some View {
        let hasStatus = StatusTone.hasStatus(headers: headers, rows: rows)
        return TableLayout(columns: headers.count, growing: hasStatus ? 0 : headers.count - 1) {
            ForEach(headers.indices, id: \.self) { c in
                cell(headers[c], font: DMFont.medium(12 * DMFont.chatScale), color: DMTheme.textMuted)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(rows.indices, id: \.self) { r in
                Rectangle().fill(DMTheme.divider).frame(height: 1).layoutValue(key: TableLayout.IsDivider.self, value: true)
                ForEach(headers.indices, id: \.self) { c in
                    let value = c < rows[r].count ? rows[r][c] : ""
                    if c > 0, let tone = StatusTone.of(value) {
                        Text(StatusTone.label(value))
                            .font(DMFont.medium(12 * DMFont.chatScale))
                            .foregroundStyle(tone.foreground)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(tone.background, in: Capsule())
                            .padding(.vertical, 8)
                    } else {
                        cell(value, font: DMFont.regular(13 * DMFont.chatScale), color: c == 0 ? DMTheme.textPrimary : DMTheme.textSecondary)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func cell(_ text: String, font: Font, color: Color) -> some View {
        Text((try? AttributedString(markdown: text)) ?? AttributedString(text))
            .font(font)
            .foregroundStyle(color)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 9)
    }
}

/// Cells in reading order, with a divider before each row. All rows share the same column widths.
struct TableLayout: Layout {
    struct IsDivider: LayoutValueKey { static let defaultValue = false }

    let columns: Int
    /// The column that takes the room left over.
    let growing: Int
    private let gap: CGFloat = 20

    struct Cache {
        var natural: [CGFloat]
        var width: CGFloat = -1
        var widths: [CGFloat] = []
        var heights: [CGFloat] = []
    }

    /// Columns keep their natural width while they fit. Otherwise only the widest ones give up room.
    static func widths(natural: [CGFloat], available: CGFloat, growing: Int) -> [CGFloat] {
        let total = natural.reduce(0, +)
        if total <= available {
            var out = natural
            if out.indices.contains(growing) { out[growing] += available - total }
            return out
        }
        var left = max(0, available), limit: CGFloat = 0
        for (i, width) in natural.sorted().enumerated() {
            limit = left / CGFloat(natural.count - i)
            if width > limit { break }
            left -= width
        }
        return natural.map { min($0, limit) }
    }

    private func cells(_ subviews: Subviews) -> [LayoutSubview] { subviews.filter { !$0[IsDivider.self] } }

    func makeCache(subviews: Subviews) -> Cache {
        var natural = [CGFloat](repeating: 0, count: max(columns, 1))
        for (i, cell) in cells(subviews).enumerated() {
            natural[i % natural.count] = max(natural[i % natural.count], cell.sizeThatFits(.unspecified).width.rounded(.up))
        }
        return Cache(natural: natural)
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }

    private func measure(_ width: CGFloat, _ subviews: Subviews, _ cache: inout Cache) {
        guard cache.width != width else { return }
        let count = cache.natural.count
        cache.width = width
        cache.widths = Self.widths(natural: cache.natural, available: width - gap * CGFloat(count - 1), growing: growing)
        let all = cells(subviews)
        cache.heights = stride(from: 0, to: all.count, by: count).map { start in
            (start..<min(start + count, all.count)).map { all[$0].sizeThatFits(.init(width: cache.widths[$0 - start], height: nil)).height }.max() ?? 0
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let natural = cache.natural.reduce(0, +) + gap * CGFloat(cache.natural.count - 1)
        let width = proposal.width.map { $0.isFinite ? $0 : natural } ?? natural
        measure(width, subviews, &cache)
        return CGSize(width: width, height: cache.heights.reduce(0, +) + CGFloat(max(0, cache.heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        measure(bounds.width, subviews, &cache)
        let count = cache.natural.count, all = cells(subviews), dividers = subviews.filter { $0[IsDivider.self] }
        var y = bounds.minY
        for (r, height) in cache.heights.enumerated() {
            if r > 0 {
                if dividers.indices.contains(r - 1) { dividers[r - 1].place(at: CGPoint(x: bounds.minX, y: y), proposal: .init(width: bounds.width, height: 1)) }
                y += 1
            }
            var x = bounds.minX
            for c in 0..<count where r * count + c < all.count {
                all[r * count + c].place(at: CGPoint(x: x, y: y), proposal: .init(width: cache.widths[c], height: height))
                x += cache.widths[c] + gap
            }
            y += height
        }
    }
}

// MARK: - Options to continue

struct OptionsBlock: Equatable {
    struct Item: Equatable { var text: String; var selected: Bool }
    struct Group: Equatable { var title: String; var multiple: Bool; var items: [Item] }

    var title = ""
    var groups: [Group] = []

    static func parse(_ body: String) -> OptionsBlock {
        var block = OptionsBlock()
        var pendingTitle = ""
        var open = false
        for raw in body.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                block.title = line.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                continue
            }
            let bullet = line.hasPrefix("- ") || line.hasPrefix("* ")
            if bullet { line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) }

            var item: Item?
            var multiple = false
            if let r = line.range(of: #"^(\(.?\)|\[.?\])\s*"#, options: .regularExpression) {
                let mark = line[r]
                multiple = mark.hasPrefix("[")
                let selected = mark.lowercased().contains("x")
                item = Item(text: String(line[r.upperBound...]), selected: selected)
            } else if bullet {
                item = Item(text: line, selected: false)
            }

            guard var item, !item.text.isEmpty else {
                pendingTitle = line.hasSuffix(":") ? String(line.dropLast()) : line
                open = false
                continue
            }
            if !open || block.groups.last?.multiple != multiple {
                block.groups.append(Group(title: pendingTitle, multiple: multiple, items: []))
                pendingTitle = ""
                open = true
            }
            let g = block.groups.count - 1
            if !multiple && block.groups[g].items.contains(where: \.selected) { item.selected = false }
            block.groups[g].items.append(item)
        }
        return block
    }

    mutating func toggle(group g: Int, item i: Int) {
        if groups[g].multiple {
            groups[g].items[i].selected.toggle()
        } else {
            for k in groups[g].items.indices { groups[g].items[k].selected = (k == i) }
        }
    }

    /// Message sent for the user when they press Continue.
    var reply: String {
        groups.compactMap { group in
            let picked = group.items.filter(\.selected).map(\.text)
            guard !picked.isEmpty else { return nil }
            let text = picked.joined(separator: "; ")
            return group.title.isEmpty ? text : "\(group.title): \(text)"
        }.joined(separator: "\n")
    }
}

private struct FollowUpKey: EnvironmentKey {
    static let defaultValue: ((String) -> Void)? = nil
}

extension EnvironmentValues {
    /// Set only on the latest finished answer: older options are read-only.
    var sendFollowUp: ((String) -> Void)? {
        get { self[FollowUpKey.self] }
        set { self[FollowUpKey.self] = newValue }
    }
}

struct OptionsCardView: View {
    private let written: OptionsBlock
    @State private var block: OptionsBlock
    @Environment(\.sendFollowUp) private var sendFollowUp

    init(block: OptionsBlock) {
        written = block
        _block = State(initialValue: block)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !block.title.isEmpty {
                Text(block.title)
                    .font(DMFont.bold(17.5))
                    .foregroundStyle(DMTheme.textPrimary)
            }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(block.groups.indices, id: \.self) { g in
                    if g > 0 { Rectangle().fill(DMTheme.divider).frame(height: 1) }
                    VStack(alignment: .leading, spacing: 4) {
                        if !block.groups[g].title.isEmpty {
                            Text(block.groups[g].title)
                                .font(DMFont.demi(13.5))
                                .foregroundStyle(DMTheme.textPrimary)
                                .padding(.bottom, 2)
                        }
                        ForEach(block.groups[g].items.indices, id: \.self) { i in row(g, i) }
                    }
                }
                if let sendFollowUp {
                    HStack {
                        Spacer()
                        Button { sendFollowUp(block.reply) } label: {
                            Text(L10n.t("Continue", "Continuar"))
                                .font(DMFont.demi(12.5))
                                .foregroundStyle(DMTheme.canvas)
                                .padding(.horizontal, 16)
                                .frame(height: 32)
                                .background(DMTheme.textPrimary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .opacity(block.reply.isEmpty ? 0.4 : 1)
                        .disabled(block.reply.isEmpty)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
        }
        // The same card stays on screen while the answer grows or another one takes its place.
        .onChange(of: written) { _, new in block = new }
    }

    private func row(_ g: Int, _ i: Int) -> some View {
        let item = block.groups[g].items[i]
        return Button { block.toggle(group: g, item: i) } label: {
            HStack(spacing: 10) {
                mark(selected: item.selected, multiple: block.groups[g].multiple)
                Text((try? AttributedString(markdown: item.text)) ?? AttributedString(item.text))
                    .font(DMFont.regular(14))
                    .foregroundStyle(DMTheme.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sendFollowUp == nil)
        .accessibilityAddTraits(item.selected ? .isSelected : [])
    }

    @ViewBuilder
    private func mark(selected: Bool, multiple: Bool) -> some View {
        let fill = selected ? DMTheme.textPrimary : Color.clear
        let line = selected ? Color.clear : DMTheme.textMuted.opacity(0.6)
        ZStack {
            if multiple {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(fill)
                RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(line, lineWidth: 1.2)
            } else {
                Circle().fill(fill)
                Circle().strokeBorder(line, lineWidth: 1.2)
            }
            if selected {
                if multiple {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(DMTheme.canvas)
                } else {
                    Circle().fill(DMTheme.canvas).frame(width: 6, height: 6)
                }
            }
        }
        .frame(width: 18, height: 18)
    }
}

// MARK: - Reusable text box

struct WritingBoxView: View {
    let lang: String
    let text: String
    @State private var copied = false
    @State private var expanded = false

    var body: some View {
        box(expandIcon: "arrow.up.left.and.arrow.down.right", expandLabel: L10n.t("Expand", "Ampliar")) { expanded = true } content: {
            MarkdownBlockView(text: text)
        }
        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DMTheme.border))
        .sheet(isPresented: $expanded) {
            box(expandIcon: "xmark", expandLabel: L10n.t("Close", "Cerrar")) { expanded = false } content: {
                ScrollView { MarkdownBlockView(text: text).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .frame(width: 780, height: 620)
            .background(DMTheme.canvas)
        }
    }

    private func box<Content: View>(
        expandIcon: String, expandLabel: String, action: @escaping () -> Void, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(lang.prefix(1).uppercased() + lang.dropFirst())
                    .font(DMFont.regular(13))
                    .foregroundStyle(DMTheme.textMuted)
                Spacer()
                iconButton(copied ? "checkmark" : "square.on.square", label: L10n.copy) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        copied = false
                    }
                }
                iconButton(expandIcon, label: expandLabel, action: action)
            }
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func iconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13.5))
                .foregroundStyle(DMTheme.textPrimary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
