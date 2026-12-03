import AppKit
import Carbon.HIToolbox

/// Watches the Fn (🌐) key system-wide, plus an optional custom shortcut.
/// Hold either to talk and release to finish. A quick tap locks recording on until the next tap.
/// Esc cancels. Needs Accessibility permission to see keys in other apps.
final class HotkeyMonitor {
    enum Event {
        case start
        case finish
        case cancel
    }

    var onEvent: ((Event) -> Void)?
    /// Whether a recording is in progress, so Fn and Esc act on it.
    var isRecording: () -> Bool = { false }

    private var monitors: [Any] = []
    private var fnDown = false
    private var pressedAt = Date.distantPast
    private var locked = false

    private static let fnKeyCode: UInt16 = 63
    private static let escKeyCode: UInt16 = 53
    private static let tapThreshold: TimeInterval = 0.3

    private let custom = CarbonHotkey()

    init() {
        custom.onPress = { [weak self] in self?.press() }
        custom.onRelease = { [weak self] in self?.release() }
    }

    /// Registers the custom shortcut, or removes it with nil. Returns the Carbon status.
    @discardableResult
    func setCustom(_ combo: KeyCombo?) -> OSStatus {
        custom.register(combo)
    }

    func start() {
        stop()
        let flags: (NSEvent) -> Void = { [weak self] in self?.handleFlags($0) }
        let keys: (NSEvent) -> Void = { [weak self] in self?.handleKey($0) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: keys) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { keys($0); return $0 }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func handleFlags(_ event: NSEvent) {
        guard event.keyCode == Self.fnKeyCode else { return }
        let isDown = event.modifierFlags.contains(.function)
        guard isDown != fnDown else { return }
        fnDown = isDown

        if isDown { press() } else { release() }
    }

    private func press() {
        if isRecording() {
            // A tap while locked (or any press while recording) finishes.
            locked = false
            onEvent?(.finish)
            pressedAt = .distantPast
        } else {
            pressedAt = Date()
            onEvent?(.start)
        }
    }

    private func release() {
        guard pressedAt != .distantPast else { return }
        let held = Date().timeIntervalSince(pressedAt)
        pressedAt = .distantPast
        if held < Self.tapThreshold {
            locked = true  // quick tap: keep listening hands-free
        } else if isRecording() {
            onEvent?(.finish)
        }
    }

    private func handleKey(_ event: NSEvent) {
        guard event.keyCode == Self.escKeyCode, isRecording() else { return }
        locked = false
        onEvent?(.cancel)
    }
}

/// A key plus Carbon modifier flags, with a label such as "⌥Space".
struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var display: String
}

/// A global shortcut through Carbon's hot key API, which reports both press and release
/// (needed for hold-to-talk) and needs no Accessibility permission.
final class CarbonHotkey {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    /// Carbon repeats nothing, but a stray second press without a release would double-start.
    private var isDown = false

    func register(_ combo: KeyCombo?) -> OSStatus {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        isDown = false
        guard let combo else { return noErr }
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x564F_4341), id: 1)  // "VOCA"
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return status == noErr ? OSStatus(eventInternalErr) : status }
        hotKey = ref
        return noErr
    }

    private func installHandler() {
        guard handler == nil else { return }
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let hotkey = Unmanaged<CarbonHotkey>.fromOpaque(context).takeUnretainedValue()
            switch Int(GetEventKind(event)) {
            case kEventHotKeyPressed:
                guard !hotkey.isDown else { break }
                hotkey.isDown = true
                hotkey.onPress?()
            case kEventHotKeyReleased:
                guard hotkey.isDown else { break }
                hotkey.isDown = false
                hotkey.onRelease?()
            default:
                return OSStatus(eventNotHandledErr)
            }
            return noErr
        }, 2, &types, context, &handler)
    }
}

extension KeyCombo {
    /// Builds a combo from a key press in the shortcut recorder. Plain keys need ⌘ or ⌃, or
    /// every press of that letter would start a recording, and macOS 15 refuses hot keys whose
    /// only modifiers are ⌥ and ⇧. Function keys are fine alone.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        var glyphs = ""
        if flags.contains(.control) { carbon |= UInt32(controlKey); glyphs += "⌃" }
        if flags.contains(.option) { carbon |= UInt32(optionKey); glyphs += "⌥" }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey); glyphs += "⇧" }
        if flags.contains(.command) { carbon |= UInt32(cmdKey); glyphs += "⌘" }
        let isFunctionKey = Self.functionKeys[Int(event.keyCode)] != nil
        guard carbon & UInt32(controlKey | cmdKey) != 0 || isFunctionKey else { return nil }
        let name = Self.functionKeys[Int(event.keyCode)] ?? Self.namedKeys[Int(event.keyCode)]
            ?? event.charactersIgnoringModifiers?.uppercased() ?? "?"
        self.init(keyCode: UInt32(event.keyCode), modifiers: carbon, display: glyphs + name)
    }

    private static let namedKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19",
    ]
}
