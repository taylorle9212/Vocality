import Foundation

/// Files Vocality keeps in ~/Library/Application Support/Vocality. Nothing here leaves the Mac.
enum AppFiles {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Vocality", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func url(_ name: String) -> URL { directory.appendingPathComponent(name) }
}

/// A word the speech model gets wrong, with the casing to use and what it tends to hear instead.
struct VocabularyTerm: Codable, Identifiable, Equatable {
    var id = UUID()
    var term: String
    var soundsLike: [String] = []
    var added = Date()
}

@MainActor
final class VocabularyStore: ObservableObject {
    static let limit = 500

    @Published private(set) var terms: [VocabularyTerm] = []
    private let url: URL?

    /// `url: nil` keeps the list in memory only (offscreen snapshots).
    init(url: URL? = AppFiles.url("vocabulary.json"), terms: [VocabularyTerm]? = nil) {
        self.url = url
        self.terms = terms ?? url.map(Self.load(from:)) ?? []
    }

    var isFull: Bool { terms.count >= Self.limit }

    nonisolated static func load(from url: URL) -> [VocabularyTerm] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([VocabularyTerm].self, from: data)) ?? []
    }

    /// Adds a term, or merges its variants into an existing one with the same spelling.
    /// Returns false when the list is full or the term is empty.
    @discardableResult
    func add(_ term: String, soundsLike: [String] = []) -> Bool {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        let variants = soundsLike
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        guard !term.isEmpty else { return false }
        if let i = terms.firstIndex(where: { $0.term.caseInsensitiveCompare(term) == .orderedSame }) {
            terms[i].term = term
            for v in variants where !terms[i].soundsLike.contains(where: { $0.caseInsensitiveCompare(v) == .orderedSame }) {
                terms[i].soundsLike.append(v)
            }
            save()
            return true
        }
        guard !isFull else { return false }
        terms.insert(VocabularyTerm(term: term, soundsLike: variants), at: 0)
        save()
        return true
    }

    func remove(_ id: VocabularyTerm.ID) {
        terms.removeAll { $0.id == id }
        save()
    }

    /// Imports one term per line: `Term`, or `Term, sounds like, sounds like` (commas or tabs).
    /// Lines starting with # are skipped. Returns how many lines were added or merged.
    func importFile(_ file: URL) throws -> Int {
        let text = try String(contentsOf: file, encoding: .utf8)
        var count = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let separator: Character = line.contains("\t") ? "\t" : ","
            let fields = line.split(separator: separator, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            guard let term = fields.first, !term.isEmpty else { continue }
            // A header row such as "term,sounds like" is not a term.
            if count == 0, term.lowercased() == "term" { continue }
            if add(term, soundsLike: Array(fields.dropFirst())) { count += 1 } else if isFull { break }
        }
        return count
    }

    private func save() {
        guard let url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(terms).write(to: url, options: .atomic)
        } catch {
            NSLog("Vocality: saving vocabulary failed: \(error.localizedDescription)")
        }
    }
}

extension VocabularyTerm {
    /// Ways the term can come out of the speech model: the term itself, its words spaced apart
    /// ("BuilderHub" as "builder hub"), and anything the user listed.
    var spokenForms: [String] {
        var forms = [term, Self.splitWords(term).joined(separator: " ")] + soundsLike
        forms = forms.filter { !$0.isEmpty }
        var seen = Set<String>()
        return forms.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Splits on spaces, hyphens, dots and lower-to-upper case changes.
    static func splitWords(_ s: String) -> [String] {
        var words: [String] = []
        var current = ""
        var previous: Character?
        for c in s {
            if c == " " || c == "-" || c == "." || c == "_" {
                if !current.isEmpty { words.append(current) }
                current = ""
            } else if let p = previous, p.isLowercase, c.isUppercase {
                words.append(current)
                current = String(c)
            } else {
                current.append(c)
            }
            previous = c
        }
        if !current.isEmpty { words.append(current) }
        return words
    }
}
