import Carbon.HIToolbox
import SwiftUI

struct MainView: View {
    var body: some View {
        ScrollView { Content() }
            .scrollContentBackground(.hidden)
            .background(WindowBackdrop())
            .frame(minWidth: 460, minHeight: 480)
    }
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, vocabulary, history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .vocabulary: return "Vocabulary"
        case .history: return "History"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .vocabulary: return "character.book.closed"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

extension MainView {
    struct Content: View {
        @EnvironmentObject private var app: AppModel
        @State private var section: SettingsSection
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        init(section: SettingsSection = .general) {
            _section = State(initialValue: section)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                header
                SectionBar(selection: $section)
                Group {
                    switch section {
                    case .general: GeneralSection()
                    case .vocabulary: VocabularySection(store: app.vocabulary)
                    case .history: HistorySection(store: app.history)
                    }
                }
                .id(section)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .offset(y: 14).combined(with: .opacity),
                    removal: .opacity))
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: section)
            .padding(24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .foregroundStyle(Theme.ink)
        }

        // MARK: Header

        private var header: some View {
            HStack(spacing: 12) {
                LogoMark(size: 36)
                Text("Vocality").font(.system(size: 22, weight: .heavy, design: .rounded))
                Spacer()
                statusChip
            }
        }

        private var statusChip: some View {
            let (text, color): (String, Color) = {
                switch app.modelState {
                case .ready: return app.isReady ? ("Ready", Theme.accent600) : ("Setup needed", Theme.warning)
                case .downloading(let p): return ("Downloading \(Int(p * 100))%", Theme.accent500)
                case .loading: return ("Loading", Theme.accent500)
                case .notDownloaded: return ("Starting", Theme.accent500)
                case .failed: return ("Model error", Theme.warning)
                }
            }()
            return HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.chipText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassSurface(Capsule(), tint: Theme.accent500.opacity(0.18))
        }
    }
}

/// Model status, permissions, shortcuts and preferences.
private struct GeneralSection: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage(SettingsKey.autoEnter) private var autoEnter = true
    @AppStorage(SettingsKey.enterKey) private var enterKey = EnterKey.enter.rawValue
    @AppStorage(SettingsKey.showSentBadge) private var showSentBadge = true
    @AppStorage(SettingsKey.playSounds) private var playSounds = true
    @AppStorage(SettingsKey.trailingSpace) private var trailingSpace = false
    @AppStorage(SettingsKey.restoreClipboard) private var restoreClipboard = true
    @AppStorage(SettingsKey.livePreview) private var livePreview = true
    @AppStorage(SettingsKey.typeDirectly) private var typeDirectly = true
    @AppStorage(SettingsKey.inputDevice) private var inputDevice = ""
    @AppStorage(SettingsKey.aiCleanup) private var aiCleanup = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !app.isReady { setupCard }
            shortcutsCard
            inputCard
            cleanupCard
            settingsCard
        }
    }

    // MARK: Cleanup

    private var cleanupCard: some View {
        let reason = Refiner.unavailableReason
        return Card(title: "Cleanup") {
            HStack(spacing: 12) {
                Image(systemName: "apple.intelligence")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.iconGradient)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Theme.chip))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Polish with Apple Intelligence").font(.system(size: 13))
                    Text(reason ?? "Removes filler words and fixes punctuation on device. Falls back to the raw text after \(Int(Refiner.timeout.components.seconds)) seconds.")
                        .font(.system(size: 12))
                        .foregroundStyle(reason == nil ? Theme.slate : Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("Polish with Apple Intelligence", isOn: $aiCleanup)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.action)
                    .disabled(reason != nil)
            }
        }
    }

    // MARK: Input and insertion

    private var inputCard: some View {
        Card(title: "Microphone and typing") {
            MicrophonePicker(selection: $inputDevice, devices: app.inputDevices)
            Divider().overlay(Theme.line)
            SettingToggle("Type directly into the app", isOn: $typeDirectly)
            Text(typeDirectly
                ? "Uses Accessibility so the clipboard is untouched. Falls back to pasting in apps that don't support it, such as terminals."
                : "Always pastes through the clipboard.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.slate)
                .fixedSize(horizontal: false, vertical: true)
            SettingToggle("Restore clipboard after pasting", isOn: $restoreClipboard)
        }
        .tint(Theme.action)
    }

    // MARK: Setup

    private var setupCard: some View {
        Card(title: "Setup") {
            SetupRow(title: "Speech model", detail: modelDetail, done: app.modelState == .ready, action: modelAction)
            Divider().overlay(Theme.line)
            SetupRow(
                title: "Microphone", detail: "Required to record.", done: app.micGranted,
                action: ("Allow", { app.requestMicrophone() }))
            Divider().overlay(Theme.line)
            SetupRow(
                title: "Accessibility", detail: "Required for the fn shortcut and pasting.",
                done: app.accessibilityGranted,
                action: ("Open Settings", { app.requestAccessibility() }))
        }
    }

    private var modelDetail: String {
        switch app.modelState {
        case .ready: return "Parakeet V3, on device"
        case .downloading(let p): return "Parakeet V3, 450 MB · \(Int(p * 100))%"
        case .loading: return "Parakeet V3 · loading"
        case .notDownloaded: return "Parakeet V3, 450 MB"
        case .failed(let message): return message
        }
    }

    private var modelAction: (String, () -> Void)? {
        if case .failed = app.modelState { return ("Retry", { Task { await app.prepareModel() } }) }
        return nil
    }

    // MARK: Shortcuts

    private var shortcutsCard: some View {
        Card(title: "Shortcuts") {
            KeyRow(keys: "fn", text: "Hold to record, release to paste")
            KeyRow(keys: "fn  fn", text: "Tap to start, tap again to stop")
            KeyRow(keys: "esc", text: "Cancel")
            Divider().overlay(Theme.line)
            HotkeyRecorder()
            Text("If fn opens the emoji picker: System Settings › Keyboard › Press 🌐 key to › Do Nothing.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.slate)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Settings

    private var settingsCard: some View {
        Card(title: "Settings") {
            SettingToggle("Press Return after pasting", isOn: $autoEnter)
            if autoEnter {
                Picker("Key", selection: $enterKey) {
                    ForEach(EnterKey.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                SettingToggle("Send animation", isOn: $showSentBadge)
            }
            Divider().overlay(Theme.line)
            SettingToggle("Live preview while speaking", isOn: $livePreview)
            SettingToggle("Sounds", isOn: $playSounds)
            SettingToggle("Trailing space", isOn: $trailingSpace)
            SettingToggle("Launch at login", isOn: $app.launchAtLogin)
        }
        .tint(Theme.action)
    }
}

/// The section switcher: a glass capsule with a thermal pill that slides to the selection.
private struct SectionBar: View {
    @Binding var selection: SettingsSection
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SettingsSection.allCases) { section in
                let selected = section == selection
                Button {
                    selection = section
                } label: {
                    Label(section.title, systemImage: section.symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .foregroundStyle(selected ? Color.white : Theme.slate)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(Theme.iconGradient)
                                    .shadow(color: Color(hex: 0xED6925).opacity(0.35), radius: 8, y: 3)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .glassSurface(Capsule(), tint: Theme.glassTint)
        .overlay(IridescentRim(shape: Capsule(), lineWidth: 1, opacity: 0.25))
    }
}

// MARK: - Building blocks

struct Card<Content: View>: View {
    let title: String
    var trailing: (String, () -> Void)? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.slate)
                Spacer()
                if let trailing {
                    Button(trailing.0, action: trailing.1).buttonStyle(.borderless).foregroundStyle(Theme.accent600)
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous), tint: Theme.glassTint)
        .overlay(IridescentRim(shape: RoundedRectangle(cornerRadius: 20, style: .continuous), lineWidth: 1, opacity: 0.3))
    }
}

private struct SetupRow: View {
    let title: String
    let detail: String
    let done: Bool
    var action: (String, () -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18))
                .foregroundStyle(done ? Theme.accent600 : Theme.accent300)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.slate)
            }
            Spacer()
            if !done, let action {
                Button(action.0, action: action.1)
                    .glassProminentButton()
                    .tint(Theme.action)
                    .controlSize(.small)
            }
        }
    }
}

private struct KeyRow: View {
    let keys: String
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            Text(keys)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .frame(minWidth: 64)
                .glassSurface(Capsule(), tint: Theme.chip)
                .foregroundStyle(Theme.chipText)
            Text(text).font(.system(size: 13))
        }
    }
}

struct SettingToggle: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 13))
            Spacer(minLength: 8)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Theme.action)
        }
    }
}

/// The microphone menu. Lists devices as they come and go.
private struct MicrophonePicker: View {
    @Binding var selection: String
    @ObservedObject var devices: InputDeviceList

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "mic.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.iconGradient)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.chip))
            Text("Microphone").font(.system(size: 13))
            Spacer(minLength: 8)
            Picker("Microphone", selection: $selection) {
                Text("System Default").tag("")
                if !devices.devices.isEmpty { Divider() }
                ForEach(devices.devices) { Text($0.name).tag($0.id) }
                // Keep a remembered device selectable while it's unplugged.
                if !selection.isEmpty, !devices.devices.contains(where: { $0.id == selection }) {
                    Text("Unavailable device").tag(selection)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 240)
        }
    }
}

/// Records an extra shortcut that works exactly like fn: hold to talk, tap for hands-free.
private struct HotkeyRecorder: View {
    @EnvironmentObject private var app: AppModel
    @State private var listening = false
    @State private var monitor: Any?
    @State private var hint: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Button(action: toggle) {
                    Text(label)
                        .font(.system(size: 12, weight: .medium, design: listening ? .default : .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .frame(minWidth: 64)
                        .glassSurface(Capsule(), tint: listening ? Color(hex: 0xED6925).opacity(0.18) : Theme.chip)
                        .overlay(Capsule().strokeBorder(Theme.iconGradient, lineWidth: listening ? 1.5 : 0))
                        .foregroundStyle(Theme.chipText)
                        .phaseAnimator(listening && !reduceMotion ? [1.0, 0.55] : [1.0]) { view, value in
                            view.opacity(value)
                        } animation: { _ in .easeInOut(duration: 0.7) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(listening ? "Press the new shortcut" : "Custom shortcut \(app.customHotkey?.display ?? "not set")")
                Text(app.customHotkey == nil ? "Add a shortcut that works like fn" : "Works like fn")
                    .font(.system(size: 13))
                Spacer(minLength: 8)
                if app.customHotkey != nil && !listening {
                    Button("Remove") { app.setHotkey(nil) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.slate)
                }
            }
            if let message = hint ?? app.hotkeyError {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.warning)
                    .transition(.opacity)
            }
        }
        .onDisappear(perform: stop)
    }

    private var label: String {
        if listening { return "Press keys…" }
        return app.customHotkey?.display ?? "Record"
    }

    private func toggle() {
        listening ? stop() : start()
    }

    private func start() {
        hint = nil
        listening = true
        app.suspendHotkey(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
            } else if let combo = KeyCombo(event: event) {
                stop()
                app.setHotkey(combo)
            } else {
                hint = "Include ⌘ or ⌃, or use a function key."
            }
            return nil  // swallow the keys while recording
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if listening { app.suspendHotkey(false) }
        listening = false
    }
}
