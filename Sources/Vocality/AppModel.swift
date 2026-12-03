import AVFoundation
import AppKit
import Carbon.HIToolbox
import Combine
import ApplicationServices
import ServiceManagement
import SwiftUI

/// Ties together the hotkey, microphone, speech model and paste.
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case recording
        case transcribing
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var modelState: Transcriber.State = .notDownloaded
    @Published private(set) var level: Float = 0
    /// The last dictation, kept in memory only (for "Copy Last Dictation").
    @Published private(set) var lastText: String?
    @Published private(set) var micGranted = false
    @Published private(set) var accessibilityGranted = false
    @Published private(set) var customHotkey: KeyCombo? = Settings.customHotkey
    @Published private(set) var hotkeyError: String?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet { setLaunchAtLogin(launchAtLogin) }
    }

    let overlay = RecorderOverlay()
    let vocabulary: VocabularyStore
    let history: HistoryStore
    let inputDevices = InputDeviceList()
    private let transcriber = Transcriber()
    private let capture = AudioCapture()
    private let hotkey = HotkeyMonitor()
    private var permissionTimer: Timer?
    private var preview: LivePreview?
    /// Done once every earlier preview has released the speech model.
    private var previewShutdown: Task<Void, Never>?
    /// Bumped per recording, so a late update from an old preview can't show in a new one.
    private var previewSession = 0
    private var historyChanges: AnyCancellable?
    private var recordingTimer: Timer?

    /// Recordings stop and send automatically at this length.
    static let maxRecordingSeconds: TimeInterval = 120

    var isReady: Bool { modelState == .ready && micGranted && accessibilityGranted }

    /// `snapshot: true` builds a passive model for offscreen rendering: no hotkey, mic or model loading.
    init(snapshot: Bool = false) {
        Settings.registerDefaults()
        vocabulary = snapshot ? VocabularyStore(url: nil, terms: Self.sampleTerms) : VocabularyStore()
        history = snapshot ? HistoryStore(url: nil, entries: Self.sampleHistory) : HistoryStore()
        // The menu bar reads history through this model, so it needs to hear about changes.
        historyChanges = history.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        refreshPermissions()
        if snapshot {
            modelState = .ready
            return
        }

        capture.onLevel = { [weak self] level in
            guard let self else { return }
            self.level = level
            self.overlay.update(level: level)
        }
        hotkey.isRecording = { [weak self] in self?.phase == .recording }
        hotkey.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        hotkey.start()
        if let combo = customHotkey {
            let status = hotkey.setCustom(combo)
            if status != noErr { hotkeyError = Self.hotkeyMessage(combo, status) }
        }

        // Permissions can be granted while the app runs; keep the checklist fresh.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPermissions() }
        }

        Task { await prepareModel() }
    }

    /// Fixed terms so snapshot renders don't depend on the user's own list.
    private static let sampleTerms = [
        VocabularyTerm(term: "BuilderHub", soundsLike: ["builder hub", "build a hub"]),
        VocabularyTerm(term: "Kubernetes", soundsLike: ["cooper netties"]),
        VocabularyTerm(term: "Parakeet"),
    ]

    private static let sampleHistory: [Dictation] = {
        let now = Date()
        return [
            Dictation(text: "Add a dark mode toggle to the settings page, then run the tests.",
                date: now.addingTimeInterval(-600), app: "Claude Code", seconds: 4),
            Dictation(text: "Thanks for the review. I'll fix both nits and push again today.",
                date: now.addingTimeInterval(-3_900), app: "Slack", seconds: 5),
            Dictation(text: String(repeating: "We should move the launch to Thursday so the docs can catch up. ", count: 4),
                date: now.addingTimeInterval(-90_000), app: "Mail", seconds: 21),
        ]
    }()

    // MARK: - Model

    func prepareModel() async {
        await transcriber.prepare { [weak self] state in
            Task { @MainActor in self?.modelState = state }
        }
    }

    // MARK: - Permissions

    func refreshPermissions() {
        micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let trusted = AXIsProcessTrusted()
        if trusted && !accessibilityGranted { hotkey.start() }  // monitors need re-adding after trust
        accessibilityGranted = trusted
    }

    func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                Task { @MainActor in self.refreshPermissions() }
            }
        } else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    // MARK: - Recording flow

    func toggleRecording() {
        handle(phase == .recording ? .finish : .start)
    }

    private func handle(_ event: HotkeyMonitor.Event) {
        switch event {
        case .start: startRecording()
        case .finish: finishRecording()
        case .cancel: cancelRecording()
        }
    }

    private func startRecording() {
        guard phase == .idle else { return }
        guard micGranted else {
            requestMicrophone()
            return
        }
        if Settings.livePreview && modelState == .ready {
            previewSession &+= 1
            let session = previewSession
            let preview = LivePreview(transcriber: transcriber, after: previewShutdown) { [weak self] text in
                guard let self, self.previewSession == session else { return }
                self.overlay.update(preview: text)
            }
            self.preview = preview
            capture.onBuffer = { preview.feed($0) }
        }
        do {
            try capture.start()
            phase = .recording
            Sounds.start()
            overlay.show(.recording)
            startRecordingTimer()
        } catch {
            stopPreview()
            overlay.flash(.error(error.localizedDescription))
        }
    }

    /// Detaches the preview from the microphone. The returned task finishes once this and every
    /// earlier preview have released the speech model, so the final pass can wait for it.
    @discardableResult
    private func stopPreview() -> Task<Void, Never> {
        capture.onBuffer = nil
        let preview = self.preview
        self.preview = nil
        let previous = previewShutdown
        let shutdown = Task {
            await previous?.value
            await preview?.stop()
        }
        previewShutdown = shutdown
        return shutdown
    }

    /// Drives the ring around the send button and enforces the maximum length.
    private func startRecordingTimer() {
        recordingTimer?.invalidate()
        let started = Date()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase == .recording else { return }
                let elapsed = Date().timeIntervalSince(started)
                self.overlay.update(progress: elapsed / Self.maxRecordingSeconds)
                if elapsed >= Self.maxRecordingSeconds { self.finishRecording() }
            }
        }
    }

    private func stopRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = nil
    }

    private func finishRecording() {
        guard phase == .recording else { return }
        stopRecordingTimer()
        let previewStopped = stopPreview()
        let samples: [Float]
        do {
            samples = try capture.stop()
        } catch {
            phase = .idle
            overlay.flash(.error(error.localizedDescription))
            return
        }
        Sounds.stop()

        // Ignore accidental taps with almost no audio.
        guard samples.count > 16_000 / 4 else {
            phase = .idle
            overlay.hide()
            return
        }

        phase = .transcribing
        overlay.show(.transcribing)

        Task {
            do {
                await previewStopped.value
                var raw = try await transcriber.transcribe(samples)
                if Settings.aiCleanup { raw = await Refiner.refine(raw) }
                // Vocabulary runs last so its casing survives the cleanup pass.
                var text = TextCleanup.apply(raw, terms: vocabulary.terms)
                guard !text.isEmpty else {
                    phase = .idle
                    overlay.hide()
                    return
                }
                if Settings.trailingSpace { text += " " }
                // The overlay is click-through and non-activating, so it can stay up while pasting.
                let target = NSWorkspace.shared.frontmostApplication
                let sent = await Paster.paste(text)
                lastText = text
                history.add(Dictation(
                    text: text.trimmingCharacters(in: .whitespaces),
                    app: target?.localizedName,
                    appPath: target?.bundleURL?.path,
                    seconds: Double(samples.count) / 16_000))
                phase = .idle
                if !Settings.showSentBadge {
                    overlay.hide()
                } else if sent {
                    overlay.flash(.sent(
                        Settings.enterKey.glyph,
                        app: target?.localizedName,
                        iconPath: target?.bundleURL?.path))
                } else {
                    overlay.flash(.pasted)
                }
            } catch {
                phase = .idle
                overlay.flash(.error(error.localizedDescription))
            }
        }
    }

    private func cancelRecording() {
        guard phase == .recording else { return }
        stopRecordingTimer()
        stopPreview()
        capture.cancel()
        phase = .idle
        overlay.hide()
    }

    // MARK: - Custom shortcut

    /// Saves the shortcut only if it can be registered, so a taken combo is never silently stored.
    func setHotkey(_ combo: KeyCombo?) {
        let status = hotkey.setCustom(combo)
        if status == noErr {
            customHotkey = combo
            Settings.customHotkey = combo
            hotkeyError = nil
        } else {
            hotkeyError = combo.map { Self.hotkeyMessage($0, status) }
            hotkey.setCustom(customHotkey)
        }
    }

    private static func hotkeyMessage(_ combo: KeyCombo, _ status: OSStatus) -> String {
        status == OSStatus(eventHotKeyExistsErr)
            ? "\(combo.display) is already used by another app."
            : "macOS wouldn't register \(combo.display) (error \(status)). Try another combination."
    }

    /// Lifts the shortcut while the recorder listens, so pressing the current combo records it
    /// instead of starting a dictation.
    func suspendHotkey(_ suspended: Bool) {
        hotkey.setCustom(suspended ? nil : customHotkey)
    }

    // MARK: - Clipboard

    func copyLast() {
        guard let lastText else { return }
        copy(lastText)
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Re-pastes a past dictation into the app that was in front before Vocality's window.
    /// Never presses Return: an old message going out again by surprise would be worse than a missing send.
    func pasteAgain(_ text: String) {
        NSApp.hide(nil)
        Task {
            // Give macOS a moment to hand focus back to the previous app.
            try? await Task.sleep(for: .milliseconds(350))
            _ = await Paster.paste(text, send: false)
        }
    }

    // MARK: - Launch at login

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Vocality: launch at login failed: \(error.localizedDescription)")
        }
    }
}
