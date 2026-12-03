import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Inserts text at the cursor of the frontmost app and optionally presses Return.
/// Tries the Accessibility API first, which leaves the clipboard alone, and falls back to
/// the clipboard and ⌘V for apps that don't accept it (terminals, many web views).
enum Paster {
    /// Returns true if Return (or the chosen send key) was pressed.
    @MainActor
    static func paste(_ text: String, send: Bool = Settings.autoEnter) async -> Bool {
        var saved: (snapshot: ClipboardSnapshot, changeCount: Int)?
        let inserted = Settings.typeDirectly ? await insertWithAccessibility(text) : false
        if !inserted {
            let pasteboard = NSPasteboard.general
            let snapshot = Settings.restoreClipboard ? ClipboardSnapshot(pasteboard) : nil
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            // Clipboard managers skip items marked transient, so dictations don't flood their history.
            pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
            if let snapshot { saved = (snapshot, pasteboard.changeCount) }
            postKey(UInt16(kVK_ANSI_V), flags: .maskCommand)
        }

        var sent = false
        if send {
            // Give the target app a moment to insert the text before sending.
            try? await Task.sleep(for: .milliseconds(150))
            switch Settings.enterKey {
            case .enter: postKey(UInt16(kVK_Return), flags: [])
            case .shiftEnter: postKey(UInt16(kVK_Return), flags: .maskShift)
            case .commandEnter: postKey(UInt16(kVK_Return), flags: .maskCommand)
            }
            sent = true
        }

        if let saved {
            try? await Task.sleep(for: .milliseconds(600))
            // If something else was copied meanwhile, that copy wins over the old contents.
            if NSPasteboard.general.changeCount == saved.changeCount {
                saved.snapshot.restore(to: NSPasteboard.general)
            }
        }
        return sent
    }

    /// Sets the focused element's selected text, which replaces the selection or inserts at the caret.
    @MainActor
    private static func insertWithAccessibility(_ text: String) async -> Bool {
        guard AXIsProcessTrusted(), let field = focusedElement() else { return false }
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &settable) == .success,
            settable.boolValue
        else { return false }
        let before = characterCount(field)
        let selection = selectedRange(field)
        guard AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) == .success
        else { return false }
        // Some apps report success but drop the write. Confirm with what the field reports:
        // its length after replacing the selection, or the caret landing after the new text.
        // Fields that report neither are trusted, since pasting as well could insert twice.
        let inserted = text.utf16.count
        let expectedCount = before.map { $0 - (selection?.length ?? 0) + inserted }
        let expectedCaret = selection.map { $0.location + inserted }
        guard expectedCount != nil || expectedCaret != nil else { return true }
        for _ in 0..<6 {
            if let expectedCount, characterCount(field) == expectedCount, expectedCount != before { return true }
            if let expectedCaret, let now = selectedRange(field), now.location == expectedCaret, now.length == 0,
                expectedCaret != selection?.location
            {
                return true
            }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return false
    }

    private static func selectedRange(_ element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    private static func focusedElement() -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &value)
            == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    /// Uses the character count rather than the full value, which can be huge in a code editor.
    private static func characterCount(_ element: AXUIElement) -> Int? {
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &value) == .success,
            let count = value as? Int
        {
            return count
        }
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
            let string = value as? String
        {
            return string.utf16.count
        }
        return nil
    }

    private static func postKey(_ key: UInt16, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}

/// Every item on the clipboard with every type it carries (rich text, images, files),
/// so restoring after a paste gives back exactly what was there.
struct ClipboardSnapshot {
    private let items: [[(NSPasteboard.PasteboardType, Data)]]

    init(_ pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let restored = items.map { pairs -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
    }
}

/// Fixes developer terms that speech models often mishear.
enum TextCleanup {
    private static let replacements: [(pattern: String, replacement: String)] = [
        ("cloud code|clod code|clawed code", "Claude Code"),
        ("t three code|tea three code", "T3 Code"),
        ("get hub|git hub", "GitHub"),
        ("type script", "TypeScript"),
        ("java script", "JavaScript"),
        ("next js|next dot js", "Next.js"),
        ("node js|node dot js", "Node.js"),
        ("pie torch|py torch", "PyTorch"),
        ("post gress|post gres", "PostgreSQL"),
        ("tail wind", "Tailwind"),
        ("open a i", "OpenAI"),
        ("v s code", "VS Code"),
        ("x code", "Xcode"),
        ("swift u i", "SwiftUI"),
    ]

    private static let compiled: [(NSRegularExpression, String)] = replacements.compactMap { item in
        guard let regex = try? NSRegularExpression(pattern: "\\b(?:\(item.pattern))\\b", options: .caseInsensitive)
        else { return nil }
        return (regex, item.replacement)
    }

    /// User terms run first so their casing wins over the built-in fixes.
    static func apply(_ text: String, terms: [VocabularyTerm] = []) -> String {
        var result = text
        for (regex, replacement) in userRules(terms) + compiled {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(
                in: result, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
        }
        return result
    }

    /// Lookarounds instead of a word boundary, so terms that end in punctuation such as "C++" still match.
    private static func userRules(_ terms: [VocabularyTerm]) -> [(NSRegularExpression, String)] {
        terms.compactMap { term in
            let alternatives = term.spokenForms
                .sorted { $0.count > $1.count }
                .map { form in
                    form.split(whereSeparator: \.isWhitespace)
                        .map { NSRegularExpression.escapedPattern(for: String($0)) }
                        .joined(separator: "[\\s-]+")
                }
            guard !alternatives.isEmpty,
                let regex = try? NSRegularExpression(
                    pattern: "(?<![\\p{L}\\p{N}])(?:\(alternatives.joined(separator: "|")))(?![\\p{L}\\p{N}])",
                    options: .caseInsensitive)
            else { return nil }
            return (regex, term.term)
        }
    }

    /// Shown in Settings so people know which fixes they get without adding anything.
    static var builtInTerms: [String] { replacements.map(\.replacement) }
}
