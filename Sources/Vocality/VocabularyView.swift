import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Vocabulary: teach Vocality the casing of words it mishears.
struct VocabularySection: View {
    @ObservedObject var store: VocabularyStore
    @State private var term = ""
    @State private var soundsLike = ""
    @State private var search = ""
    @State private var notice: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            addCard
            listCard
            builtInCard
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: store.terms)
    }

    // MARK: Add

    private var addCard: some View {
        Card(title: "Add a term") {
            HStack(spacing: 10) {
                TextField("Term, such as BuilderHub", text: $term)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                TextField("Sounds like (optional, comma separated)", text: $soundsLike)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add)
                    .glassProminentButton()
                    .tint(Theme.action)
                    .disabled(term.trimmingCharacters(in: .whitespaces).isEmpty || store.isFull)
            }
            HStack(spacing: 8) {
                CapacityMeter(count: store.terms.count, limit: VocabularyStore.limit)
                Text("\(store.terms.count) of \(VocabularyStore.limit)")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.slate)
                if let notice {
                    Text(notice)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent600)
                        .transition(.opacity)
                }
            }
        }
    }

    private func add() {
        let variants = soundsLike.split(separator: ",").map(String.init)
        if store.add(term, soundsLike: variants) {
            term = ""
            soundsLike = ""
            notice = nil
        } else if store.isFull {
            notice = "The list is full. Remove a term to add another."
        }
    }

    // MARK: List

    private var filtered: [VocabularyTerm] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return store.terms }
        return store.terms.filter { entry in
            entry.term.localizedCaseInsensitiveContains(query)
                || entry.soundsLike.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private var listCard: some View {
        Card(title: "Your terms", trailing: ("Import…", importFile)) {
            if store.terms.isEmpty {
                EmptyVocabulary()
            } else {
                SearchField(text: $search, prompt: "Search terms")
                VStack(spacing: 0) {
                    ForEach(filtered) { entry in
                        TermRow(entry: entry) { store.remove(entry.id) }
                            .transition(.asymmetric(
                                insertion: .move(edge: .top).combined(with: .opacity),
                                removal: .opacity))
                        if entry.id != filtered.last?.id {
                            Divider().overlay(Theme.line)
                        }
                    }
                }
                if filtered.isEmpty {
                    Text("No terms match “\(search)”.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.slate)
                }
            }
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .commaSeparatedText, .tabSeparatedText]
        panel.allowsMultipleSelection = false
        panel.message = "One term per line. Add what it sounds like after a comma: Kubernetes, cooper netties"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try store.importFile(url)
            notice = count == 1 ? "Imported 1 term." : "Imported \(count) terms."
        } catch {
            notice = "Couldn't read that file: \(error.localizedDescription)"
        }
    }

    // MARK: Built in

    private var builtInCard: some View {
        Card(title: "Built in") {
            Text("Fixed for you already. Your terms take priority.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.slate)
            FlowLayout(spacing: 6) {
                ForEach(TextCleanup.builtInTerms, id: \.self) { TermChip(text: $0, muted: true) }
            }
        }
    }
}

// MARK: - Pieces

private struct TermRow: View {
    let entry: VocabularyTerm
    let onDelete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Circle()
                .fill(Theme.iconGradient)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.term).font(.system(size: 13, weight: .semibold))
                if !entry.soundsLike.isEmpty {
                    FlowLayout(spacing: 5) {
                        ForEach(entry.soundsLike, id: \.self) { TermChip(text: $0) }
                    }
                }
            }
            Spacer(minLength: 8)
            Button(action: onDelete) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.slate.opacity(hovering ? 1 : 0.5))
            }
            .buttonStyle(.plain)
            .help("Remove \(entry.term)")
            .accessibilityLabel("Remove \(entry.term)")
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

struct TermChip: View {
    let text: String
    var muted = false

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(muted ? Theme.chip : Theme.accent500.opacity(0.12)))
            .foregroundStyle(muted ? Theme.chipText : Theme.accent600)
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.slate)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.slate) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(Theme.chip))
    }
}

/// A thin bar that fills with the thermal gradient as the list approaches its limit.
private struct CapacityMeter: View {
    let count: Int
    let limit: Int

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.chip)
                Capsule()
                    .fill(Theme.iconGradient)
                    .frame(width: max(4, geo.size.width * CGFloat(count) / CGFloat(max(limit, 1))))
            }
        }
        .frame(width: 90, height: 5)
        .accessibilityHidden(true)
    }
}

private struct EmptyVocabulary: View {
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "text.badge.plus")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Theme.iconGradient)
            VStack(alignment: .leading, spacing: 3) {
                Text("No terms yet").font(.system(size: 13, weight: .semibold))
                Text("Add names, products and jargon. Vocality fixes their spelling and casing after every dictation.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.slate)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
    }
}

/// Lays out chips left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews: subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(subviews: subviews, width: bounds.width)
        for row in rows {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            var row = rows[rows.count - 1]
            if !row.indices.isEmpty, row.width + spacing + size.width > width {
                let y = row.y + row.height + spacing
                rows.append(Row(y: y))
                row = rows[rows.count - 1]
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}
