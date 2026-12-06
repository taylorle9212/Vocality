import AVFoundation
import AudioToolbox
import FluidAudio

/// Captures microphone audio in memory and returns it as 16 kHz mono samples.
final class AudioCapture {
    private var engine = AVAudioEngine()
    /// The device the current engine was set up for; nil is the system default. Compared by ID
    /// rather than UID, because Core Audio can give a replugged mic a new ID.
    private var engineDevice: AudioDeviceID?
    private let lock = NSLock()
    private var samples: [Float] = []
    private var format: AVAudioFormat?
    private(set) var isRunning = false

    /// Called on the main queue with a 0...1 input level, about 20 times a second.
    var onLevel: ((Float) -> Void)?
    /// Called on the audio thread with a copy of each captured buffer, for the live preview.
    /// Locked because the main thread sets it while the audio thread reads it.
    var onBuffer: ((AVAudioPCMBuffer) -> Void)? {
        get { lock.withLock { bufferHandler } }
        set { lock.withLock { bufferHandler = newValue } }
    }
    private var bufferHandler: ((AVAudioPCMBuffer) -> Void)?

    func start() throws {
        guard !isRunning else { return }
        lock.withLock { samples.removeAll(keepingCapacity: true) }

        selectDevice(Settings.inputDevice)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CaptureError.noInput }
        self.format = format

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self, let channel = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            let chunk = Array(UnsafeBufferPointer(start: channel, count: count))
            self.lock.withLock { self.samples.append(contentsOf: chunk) }
            // The engine reuses tap buffers, so the preview gets its own copy.
            if let onBuffer = self.onBuffer, let copy = buffer.copy() as? AVAudioPCMBuffer { onBuffer(copy) }

            var sum: Float = 0
            for s in chunk { sum += s * s }
            let rms = sqrt(sum / Float(max(count, 1)))
            let level = min(1, max(0, (20 * log10(max(rms, 1e-6)) + 50) / 45))
            DispatchQueue.main.async { self.onLevel?(level) }
        }
        engine.prepare()
        try engine.start()
        isRunning = true
    }

    /// Points the input at the chosen microphone. A fresh engine is needed to switch devices,
    /// so the engine is only rebuilt when the choice changes. A missing device (unplugged)
    /// falls back to the system default.
    private func selectDevice(_ uid: String) {
        let deviceID = uid.isEmpty ? nil : AudioDevices.deviceID(forUID: uid)
        guard deviceID != engineDevice else { return }
        engine = AVAudioEngine()
        engineDevice = deviceID
        guard var deviceID, let unit = engine.inputNode.audioUnit else { return }
        let status = AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
            &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size))
        if status != noErr {
            NSLog("Vocality: selecting microphone failed (\(status)), using the system default")
            engine = AVAudioEngine()
            engineDevice = nil
        }
    }

    /// Stops capturing and returns the recording resampled to 16 kHz mono.
    func stop() throws -> [Float] {
        guard isRunning else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false

        let captured = lock.withLock { samples }
        guard let format, !captured.isEmpty,
            let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
            let buffer = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(captured.count))
        else { return [] }

        buffer.frameLength = AVAudioFrameCount(captured.count)
        captured.withUnsafeBufferPointer { src in
            buffer.floatChannelData![0].update(from: src.baseAddress!, count: captured.count)
        }
        return try AudioConverter().resampleBuffer(buffer)
    }

    func cancel() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        lock.withLock { samples.removeAll() }
    }
}

enum CaptureError: LocalizedError {
    case noInput
    var errorDescription: String? { "No microphone input is available." }
}
