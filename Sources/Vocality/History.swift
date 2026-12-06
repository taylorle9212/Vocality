import Foundation

/// One finished dictation, kept only on this Mac.
struct Dictation: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var date = Date()
    /// Name and bundle path of the app the text went to, for the timeline label and icon.
    var app: String?
    var appPath: String?
    var seconds: Double

    var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count }
}

/// Opt-in local history in ~/Library/Application Support/Vocality/history.json.
@MainActor
final class HistoryStore: ObservableObject {
    static let limit = 1000
    static let retentionDays = 90

    @Published private(set) var entries: [Dictation] = []
    private let url: URL?

    /// `url: nil` keeps the list in memory only (offscreen snapshots).
    init(url: URL? = AppFiles.url("history.json"), entries: [Dictation]? = nil) {
        self.url = url
        self.entries = entries ?? url.map(Self.load(from:)) ?? []
        if url != nil { prune() }
    }

    private static func load(from url: URL) -> [Dictation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Dictation].self, from: data)) ?? []
    }

    func add(_ dictation: Dictation) {
        guard Settings.historyEnabled else { return }
        entries.insert(dictation, at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        save()
    }

    func remove(_ id: Dictation.ID) {
        entries.removeAll { $0.id == id }
        save()
    }

    func clear() {
        entries.removeAll()
        save()
    }

    private func prune() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -Self.retentionDays, to: Date()) ?? .distantPast
        let before = entries.count
        entries.removeAll { $0.date < cutoff }
        if entries.count != before { save() }
    }

    private func save() {
        guard let url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(entries).write(to: url, options: .atomic)
        } catch {
            NSLog("Vocality: saving history failed: \(error.localizedDescription)")
        }
    }
}
