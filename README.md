# Record Meet

A macOS menu bar app that records meetings and transcribes them to text.

- Records the participants' voices (audio from Microsoft Teams, Zoom, or the browser running the meeting — or all computer audio) and your microphone; the output is a single MP3.
- Notices when a meeting starts in Teams, Zoom, or Google Meet and offers to record it.
- Shows a small panel while recording: elapsed time, pause, mute your own microphone, stop.
- Transcribes the recording with "Me" / "Participants" labels: with Apple's built-in speech recognition, a local Whisper model, or OpenAI / Google Gemini using your own key.

No virtual audio driver is needed: app audio is captured through a Core Audio process tap.

## Requirements

- An Apple Silicon Mac running macOS 14.4 or later (Apple's built-in speech recognition requires macOS 26).
- To build: Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Building

```bash
scripts/build.sh Release
```

The script generates the Xcode project from `project.yml`, builds the app, and prints its path.

The MP3 encoder (LAME, LGPL) is already included in `Vendor/lame`; you can rebuild it from source with `scripts/build-lame.sh`. The app icon is drawn by `swift scripts/make-icon.swift`.

## Permissions

On first launch macOS asks for access to the microphone and to audio from other apps; detecting a meeting in the browser also needs permission to read tab addresses.

## Project layout

| Folder | Contents |
|---|---|
| `RecordMeet/App` | menu, recording panel, settings window |
| `RecordMeet/Audio` | audio recording, meeting detection, MP3 export |
| `RecordMeet/Transcription` | transcription engines |
| `RecordMeet/Support` | logging, keyboard shortcuts, keychain |

Recordings are saved to `~/Music/Record Meet` by default; the log is at `~/Library/Logs/RecordMeet.log`.
