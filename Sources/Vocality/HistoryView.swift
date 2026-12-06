import AppKit
import SwiftUI

/// Settings › History: past dictations as a heat-trail timeline.
/// Each dot glows hotter the more you said, and the rail fades from one dot's heat to the next.
struct HistorySection: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var store: HistoryStore
    @AppStorage(SettingsKey.historyEnabled) private var enabled = false
    @State private var search = ""
    @State private var confirmClear = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Card(title: "History") {
                SettingToggle("Save dictations on this Mac", isOn: $enabled)
                Text("Kept for \(HistoryStore.retentionDays) days in Application Support. Nothing leaves your Mac.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.slate)
                    .fixedSize(horizontal: false, vertical: true)
                if !store.entries.isEmpty {
                    Button("Delete All History…", role: .destructive) { confirmClear = true }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.warning)
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .tint(Theme.action)
            .confirmationDialog("Delete all saved dictations?", isPresented: $confirmClear) {
                Button("Delete All", role: .destructive) { store.clear() }
            } message: {
                Text("This removes \(store.entries.count) dictations from this Mac. It can't be undone.")
            }

            if store.entries.isEmpty {
                Card(title: "Timeline") { EmptyHistory(enabled: enabled) }
            } else {
                Card(title: "Timeline") {
                    SearchField(text: $search, prompt: "Search dictations")
                    timeline
                }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: store.entries)
    }

    private var filtered: [Dictation] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return store.entries }
        return store.entries.filter {
            $0.text.localizedCaseInsensitiveContains(query) || ($0.app?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var days: [(day: Date, entries: [Dictation])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: filtered) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!.sorted { $0.date > $1.date }) }
    }

    @ViewBuilder private var timeline: some View {
        if filtered.isEmpty {
            Text("No dictations match “\(search)”.").font(.system(size: 12)).foregroundStyle(Theme.slate)
        }
        VStack(alignment: .leading, spacing: 14) {
            ForEach(days, id: \.day) { group in
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.dayLabel(group.day))
                        .font(.system(size: 11, weight: .bold))
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.slate)
                        .padding(.leading, 26)
                        .padding(.bottom, 6)
                    ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                        let next = index + 1 < group.entries.count ? group.entries[index + 1] : nil
                        TimelineRow(
                            entry: entry,
                            nextHeat: next.map(Self.heat),
                            onCopy: { app.copy(entry.text) },
                            onPaste: { app.pasteAgain(entry.text) },
                            onDelete: { store.remove(entry.id) })
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }

    /// Longer dictations run hotter, from violet through orange to amber.
    static func heat(_ entry: Dictation) -> CGFloat {
        0.3 + 0.62 * min(1, CGFloat(entry.wordCount) / 60)
    }

    private static func dayLabel(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month().day())
    }
}

private struct TimelineRow: View {
    let entry: Dictation
    let nextHeat: CGFloat?
    let onCopy: () -> Void
    let onPaste: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false
    @State private var expanded = false
    @State private var copied = false

    private var heat: CGFloat { HistorySection.heat(entry) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            rail
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.text)
                    .font(.system(size: 13))
                    .lineLimit(expanded ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .onTapGesture { expanded.toggle() }
                HStack(spacing: 6) {
                    if let path = entry.appPath {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                            .resizable()
                            .frame(width: 14, height: 14)
                    }
                    Text(meta)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.slate)
                    Spacer(minLength: 6)
                    actions
                        .opacity(hovering ? 1 : 0)
                }
            }
            .padding(.bottom, 14)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.2), value: hovering)
        .accessibilityElement(children: .contain)
    }

    /// The dot and the line down to the next entry: the line blends this dot's heat into the next one's.
    private var rail: some View {
        ZStack(alignment: .top) {
            if let nextHeat {
                LinearGradient(colors: [Thermal.color(heat), Thermal.color(nextHeat)], startPoint: .top, endPoint: .bottom)
                    .frame(width: 2)
                    .opacity(0.55)
                    .padding(.top, 10)
            }
            Circle()
                .fill(Thermal.color(heat))
                .frame(width: 10, height: 10)
                .shadow(color: Thermal.color(heat).opacity(0.6), radius: 5)
                .padding(.top, 4)
        }
        .frame(width: 14)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var meta: String {
        var parts = [entry.date.formatted(date: .omitted, time: .shortened)]
        if let app = entry.app { parts.append(app) }
        parts.append(entry.wordCount == 1 ? "1 word" : "\(entry.wordCount) words")
        parts.append("\(Int(entry.seconds.rounded()))s")
        return parts.joined(separator: " · ")
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                onCopy()
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }
            .help("Copy")
            .accessibilityLabel("Copy")
            Button(action: onPaste) { Image(systemName: "arrow.uturn.left.circle") }
                .help("Paste into the previous app")
                .accessibilityLabel("Paste again")
            Button(action: onDelete) { Image(systemName: "trash") }
                .help("Delete")
                .accessibilityLabel("Delete")
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Theme.slate)
    }
}

private struct EmptyHistory: View {
    let enabled: Bool

    var body: some View {
        HStack(spacing: 14) {
            HeatTrailGlyph()
            VStack(alignment: .leading, spacing: 3) {
                Text(enabled ? "Nothing yet" : "History is off").font(.system(size: 13, weight: .semibold))
                Text(enabled
                    ? "Your next dictation shows up here, hotter the more you say."
                    : "Turn it on to keep a searchable trail of what you dictated.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.slate)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
    }
}

/// Three dots warming from violet to amber, joined by a fading rail.
private struct HeatTrailGlyph: View {
    var body: some View {
        VStack(spacing: 3) {
            ForEach([0.3, 0.6, 0.9], id: \.self) { heat in
                Circle().fill(Thermal.color(heat)).frame(width: 8, height: 8)
                    .shadow(color: Thermal.color(heat).opacity(0.5), radius: 3)
            }
        }
        .frame(width: 26)
        .accessibilityHidden(true)
    }
}
