import AVFoundation
import FluidAudio

/// Streams partial transcripts into the island while recording.
/// Preview only: the pasted text still comes from one pass over the whole clip, which is more
/// accurate than text stitched together from short windows.
final class LivePreview {
    /// Short windows so words show up about two seconds after they are spoken. FluidAudio's
    /// default 11 s window is tuned for accuracy and would leave the island blank for 13 s.
    static let config = SlidingWindowAsrConfig(
        chunkSeconds: 1.5,
        hypothesisChunkSeconds: 1.0,
        leftContextSeconds: 6.0,
        rightContextSeconds: 0.5,
        minContextForConfirmation: 10.0,
        confirmationThreshold: 0.85)

    private let input: AsyncStream<AVAudioPCMBuffer>.Continuation
    private var task: Task<Void, Never>?

    /// Starts at once and buffers audio while the streaming manager loads, so the first
    /// words are not lost. `after` is the previous preview's shutdown, so two previews never
    /// run on the shared models at once.
    init(transcriber: Transcriber, after: Task<Void, Never>?, onText: @escaping @MainActor @Sendable (String) -> Void) {
        let (stream, input) = AsyncStream.makeStream(of: AVAudioPCMBuffer.self)
        self.input = input
        task = Task.detached(priority: .userInitiated) {
            await after?.value
            guard let manager = try? await transcriber.makePreviewManager(config: LivePreview.config) else {
                for await _ in stream {}  // drain, or buffers pile up until the recording ends
                return
            }
            let updates = await manager.transcriptionUpdates
            do {
                try await manager.startStreaming()
            } catch {
                for await _ in stream {}
                return
            }
            let watcher = Task {
                for await _ in updates {
                    let confirmed = await manager.confirmedTranscript
                    let volatile = await manager.volatileTranscript
                    let text = [confirmed, volatile].filter { !$0.isEmpty }.joined(separator: " ")
                    await onText(text)
                }
            }
            // One consumer keeps buffers in order; a Task per buffer could reorder them.
            for await buffer in stream {
                await manager.streamAudio(buffer)
            }
            await manager.cancel()
            watcher.cancel()
        }
    }

    /// Called on the audio thread.
    func feed(_ buffer: AVAudioPCMBuffer) {
        input.yield(buffer)
    }

    /// Waits for the preview to release the speech model, so the final pass never runs
    /// alongside a streaming window on the same CoreML models.
    func stop() async {
        input.finish()
        await task?.value
    }
}
