# Vocality

![Vocality](Resources/banner.png)

On-device dictation for macOS. Hold fn, speak, release: the text is pasted into the frontmost app, and Return can be pressed for you.

Speech recognition uses NVIDIA Parakeet TDT 0.6B v3 through [FluidAudio](https://github.com/FluidInference/FluidAudio) (CoreML, Apple Neural Engine). Audio never leaves the Mac, and neither does anything else: vocabulary and history are local files, and the optional Apple Intelligence cleanup runs on device.

Website: https://taylorle9212.github.io/Vocality/

## Usage

| Key | Action |
| --- | --- |
| fn (hold) | Record; release to paste |
| fn, fn (tap) | Start recording; tap again to stop |
| Custom shortcut (optional) | Works like fn: hold to record, tap for hands-free. Set it in Settings › General |
| esc | Cancel |
| ⇧⌘E (menu bar) | Toggle Return after pasting |

Recordings stop and send automatically after 2 minutes; the ring around the send button shows the time used.

## Features

- **Live preview.** Words appear in the recorder as you speak, and the particles ripple as each one arrives. The pasted text still comes from one full pass over the recording.
- **Types directly.** Text is inserted through the Accessibility API, so the clipboard is untouched. Apps that don't accept it, such as terminals, get a paste instead, and the clipboard is restored with every item and type it held.
- **Custom vocabulary.** Add up to 500 terms with the casing you want and what the model hears instead, or import them from a text or CSV file (`Term, sounds like, sounds like`).
- **History.** Off by default. When on, dictations are kept for 90 days in `~/Library/Application Support/Vocality`, shown as a searchable timeline, and can be copied or pasted again.
- **Microphone picker.** Choose a device or follow the system default; the list updates as devices come and go.
- **Apple Intelligence cleanup.** Optional, on macOS 26 with Apple Intelligence on. Removes filler words and fixes punctuation on device, and falls back to the raw text if it fails or takes more than 4 seconds.

The first launch downloads the model (about 450 MB). Vocality needs Microphone and Accessibility permission.

If fn opens the emoji picker, set System Settings › Keyboard › Press 🌐 key to › Do Nothing.

## Install

Download `Vocality-4.1.0.zip` from [Releases](https://github.com/taylorle9212/Vocality/releases), unzip it and move `Vocality.app` to Applications. The build is not notarized: the first time, right-click the app and choose Open.

## Build

Requires macOS 15 and Xcode 16 or later.

```bash
make app       # builds and signs Vocality.app into ~/Downloads
make run       # builds, then opens it
make validate  # build + speech test + UI snapshots + HTML report
```

`scripts/bundle.sh` signs with your Apple Development identity if you have exactly one, and falls back to ad-hoc signing. Set `CODESIGN_IDENTITY` to choose one.

## Development workflow

1. Draft the change on a branch.
2. Run `make validate`. It builds, transcribes a generated speech clip and checks the text, then renders the settings window and every recorder state in light and dark mode to `build/validate/report.html`.
3. Review the report, fix, and re-run until it passes.
4. Commit and push.

## Layout

```
site/                    website (Vite + VGPU), deployed to GitHub Pages
Sources/Vocality/
  VocalityApp.swift      app entry, menu bar, test flags
  AppModel.swift         record → transcribe → paste flow
  HotkeyMonitor.swift    fn, esc and the custom shortcut (Carbon hot keys)
  AudioCapture.swift     microphone capture, device selection, 16 kHz resampling
  AudioDevices.swift     Core Audio input device list
  Transcriber.swift      Parakeet model download, load and inference
  LivePreview.swift      streaming partial transcripts while recording
  Refiner.swift          optional Apple Intelligence cleanup
  Paster.swift           Accessibility insertion, paste fallback, clipboard restore, word fixes
  Vocabulary.swift       custom terms, stored in Application Support
  History.swift          opt-in dictation history
  RecorderOverlay.swift  floating recorder, live preview ticker and send animation
  ParticleEngine.swift   Metal particles for the recorder
  MainView.swift         settings window: General section and shared building blocks
  VocabularyView.swift   Settings › Vocabulary
  HistoryView.swift      Settings › History timeline
  Snapshot.swift         offscreen rendering for validation
  Settings.swift, Theme.swift
scripts/
  bundle.sh              builds the .app
  validate.sh            validation pipeline
  make-icon.swift        renders Resources/AppIcon.icns
```

## License

MIT. See [LICENSE](LICENSE).

Parakeet TDT 0.6B v3 is by NVIDIA (CC-BY-4.0). FluidAudio is Apache-2.0.
