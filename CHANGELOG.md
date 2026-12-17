# Changelog

Notable changes to Record Meet. Newest first. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.4.0] - 2026-12-17

#### Added

- **About Record Meet in the menu.** Its submenu shows the app's name and version, has **Check for Updates…**, which asks GitHub for the latest release and offers to open its download page, and **Record Meet on GitHub**, which opens the project's page. The app checks for updates only when you ask it to.

## [0.3.0] - 2026-12-17

#### Added

- **Slack huddles are detected and recorded.** A huddle in the Slack app, or in Slack open in a browser, brings up the question with the **Record** button, and **Meeting app only** now captures Slack's audio too. Recording a voice or video clip in Slack also uses the microphone, so it brings up the same question.

## [0.2.1] - 2026-12-07

#### Fixed

- The icons of the transcription queue in the menu (a waveform for the recording in progress, a clock for those waiting, a pause sign) were not drawn on macOS 27, which hides menu icons unless the app asks for them.

## [0.2.0] - 2026-12-07

#### Added

- **A transcription queue, shown in the menu.** Recordings are transcribed one after another, so a recording that ends while the previous one is still being transcribed gets its transcript too. The menu lists the recording in progress and those waiting, by name.
- **Pause and Cancel for each recording in the queue**, in the row's submenu. **Pause** holds the whole queue: the transcription stops after the piece it is working on and goes on from there on **Resume**. Apple's built-in engine cannot stop halfway: it starts the current track over. **Cancel** takes the recording off the list for good: no transcript is written, the MP3 stays. **Cancel All** empties the queue.
- **Transcribe Audio File…** in the menu. It adds one or several audio files of your choice to the same queue.
- **The local Whisper model slows down during a meeting.** While a meeting is detected or a recording is running, it decodes one piece at a time at background priority and rests between pieces, so the meeting app keeps the Neural Engine and the GPU for the camera. It returns to full speed when the meeting ends.
- **A drag handle on the recording window.** Dotted ridges at its left edge show where to take hold of it; the pointer turns into an open hand over them. The whole window still drags as before.

#### Changed

- **Cloud Services is now a section of the Transcription tab** in Settings, not a tab of its own.
- **The install window of the disk image is laid out**: a soft background, the app on the left, the Applications folder on the right, an arrow between them and a hint line; the volume carries the app's icon.
- **A cloud engine without a working API key cannot be chosen.** In the Engine menu it is greyed out and says why: "no API key" or "key rejected".

#### Fixed

- A recording that stopped while another one was being transcribed was left without a transcript.

## [0.1.0] - 2026-12-07: the first release

A macOS menu bar app that records meetings and transcribes them to text (Swift, AppKit + SwiftUI, macOS 14.4+, Apple Silicon).

#### Added

- **Recording both sides of a meeting** into one MP3: the participants' voices from the meeting app (Microsoft Teams, Zoom or the browser that runs the meeting) or from all computer audio, and your voice from the microphone. App audio is captured through a Core Audio process tap, so no virtual audio driver is needed.
- **Meeting detection.** A call in Microsoft Teams, Zoom or Google Meet brings up a question with a **Record** button; when the meeting ends, another one offers to stop.
- **A recording window** with the elapsed time, pause, microphone on or off, and stop. It floats over full-screen meetings and never takes the focus.
- **Transcription with "Me" and "Participants" labels** and time stamps, by one of four engines: Apple's built-in speech recognition (macOS 26+), a local Whisper model, OpenAI or Google Gemini with your own API key.
- **Global keyboard shortcuts** for start and stop, pause, and the microphone; they can be changed in Settings.
- **A settings window** with four tabs: General, Recording, Transcription and Cloud Services.
- **API keys in the macOS Keychain**, checked with the service when saved.
- **The interface is in English.**
- **The recording window can be dragged from anywhere** on it and remembers where you left it.
- **Packaging.** `scripts/package.sh` builds a signed Release app and writes a zip and a dmg.
- **README pictures drawn from the app.** `scripts/screenshots.sh` redraws them, light and dark, without showing a window.
