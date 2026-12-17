# Record Meet

**Records your meetings and turns them into text, from the Mac menu bar.** Record Meet notices when a call starts in Microsoft Teams, Zoom, Slack or Google Meet and offers to record it. When you stop, you get one MP3 and a transcript that says who spoke: you or the other participants.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png">
    <img src="docs/screenshots/hero-light.png" alt="The question shown when a meeting starts in Microsoft Teams, with Record and Not Now buttons, and the small recording window with the time, pause, microphone and stop buttons" width="860">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/amorkovin/record-meet/releases/latest"><b>⬇ Download Record Meet for macOS</b></a>
  &nbsp;·&nbsp; Apple Silicon &nbsp;·&nbsp; macOS 14.4 or later
</p>

<table>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/feature-apps-dark.png">
        <img src="docs/screenshots/feature-apps-light.png" alt="The names Microsoft Teams, Zoom, Slack, Google Meet and any other app, with an arrow down to the recording window" width="400">
      </picture>
      <br><b>Records any meeting</b><br>
      Microsoft Teams, Zoom, Slack huddles, Google Meet in the browser, or any other app: switch to <b>All computer audio</b> and everything the Mac plays is recorded. Both sides of the call end up in one MP3.
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/feature-quiet-dark.png">
        <img src="docs/screenshots/feature-quiet-light.png" alt="A call window with four participants and the line: No bot in the call, no recording notice" width="400">
      </picture>
      <br><b>Nobody sees that you are recording</b><br>
      No bot joins the call and the meeting app shows no recording notice, because the sound is taken on your Mac. The others know about the recording only if you tell them (and often <a href="#privacy">the law says you must</a>).
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/feature-prompts-dark.png">
        <img src="docs/screenshots/feature-prompts-light.png" alt="Two questions: Meeting in Google Meet, record it? and The meeting has ended, stop recording?" width="400">
      </picture>
      <br><b>Notices when a meeting starts and ends</b><br>
      When a call begins, a small question offers to record it: one click and it is running. When the meeting ends, another one reminds you to stop.
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/feature-transcript-dark.png">
        <img src="docs/screenshots/feature-transcript-light.png" alt="A transcript with time stamps and the speakers Me and Participants, and the four engines: Whisper and Apple speech recognition on the Mac, OpenAI and Google Gemini in the cloud" width="400">
      </picture>
      <br><b>Transcribes in the cloud or on your Mac</b><br>
      Turns the recording into text through the API of OpenAI or Google Gemini with your own key, or locally with Whisper or Apple's speech recognition, so that nothing leaves your Mac.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/feature-microphone-dark.png">
        <img src="docs/screenshots/feature-microphone-light.png" alt="The recording window with the microphone on, then with the microphone off, and the shortcut Control-Option-Command-M" width="400">
      </picture>
      <br><b>Your microphone off in one click</b><br>
      Noisy room and nothing to say? Press the microphone button in the recording window, or <code>⌃⌥⌘M</code>, and your side stays out of the recording while the participants are still recorded. Press it again when you speak.
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/feature-source-dark.png">
        <img src="docs/screenshots/feature-source-light.png" alt="A list: the meeting app is recorded; music, notifications and videos in other apps are left out" width="400">
      </picture>
      <br><b>Only the meeting, not your music</b><br>
      By default just the meeting app is captured, so music and notification sounds from other apps stay out of the recording.
    </td>
  </tr>
</table>

And also:

- **Records both sides.** The participants' voices come from the meeting app's own audio, your voice from the microphone. The result is a single MP3.
- **No audio driver to install.** App audio is captured through a Core Audio process tap. There is no virtual device, and your sound settings stay as they are.
- **A transcript with speakers.** Each line is marked "Me" or "Participants" and has a time stamp. The labels come from the two tracks, so they are never guessed.
- **Stays out of the way.** It lives in the menu bar and has no Dock icon. A small window shows the time while recording, floats over full-screen meetings and never takes the focus.
- **Private by default.** With a local engine nothing leaves your Mac. API keys are stored in the macOS Keychain.

## Transcription engines

Choose the engine in **Settings → Transcription**. If the chosen engine cannot run (for example the Whisper model is not downloaded), Record Meet uses another one that can.

| Engine | Where it runs | What it needs |
|---|---|---|
| **Apple built-in speech recognition** | On your Mac | macOS 26 or later; one fixed language |
| **Whisper (local model)** | On your Mac | A one-time model download of about 630 MB |
| **OpenAI (cloud)** | OpenAI's servers | An [OpenAI API key](https://platform.openai.com/api-keys) |
| **Google Gemini (cloud)** | Google's servers | A [Google AI Studio key](https://aistudio.google.com/apikey) |

The meeting language can be English, Russian or detected automatically (Apple's engine needs a fixed language). Whisper usually gives better Russian than Apple's engine.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-transcription-dark.png">
    <img src="docs/screenshots/settings-transcription-light.png" alt="Settings → Transcription: the Transcribe after recording switch, the engine and meeting language, the Whisper model marked Downloaded, a button to transcribe an existing audio file, and the Cloud Services section with an API key and a model for OpenAI and for Google Gemini" width="560">
  </picture>
</p>

A transcript is a plain text file next to the recording:

```text
[00:04] Participants: Good morning. Can everyone see my screen?

[00:09] Me: Yes, we can see it.

[00:12] Participants: Great. Let's start with the release plan.
```

## Install

1. Download the `.dmg` from the [latest release](https://github.com/amorkovin/record-meet/releases/latest): `RecordMeet-<version>.dmg`, for Apple Silicon (M1 and later). A `.zip` of the same app is there too.
2. Open it and drag **RecordMeet** to **Applications**. With the zip, unzip it and move `RecordMeet.app` to `/Applications`.
3. Record Meet is signed with a self-signed certificate and is not notarized by Apple, so macOS blocks the first launch. Run this once in Terminal, then open Record Meet as usual:

   ```bash
   xattr -cr /Applications/RecordMeet.app
   ```

   Or try to open it, click **Done**, and then click **Open Anyway** in **System Settings → Privacy & Security**.
4. A record circle appears in the menu bar. Start a recording from its menu, or press `⌃⌥⌘R`. macOS asks for the microphone and for audio from other apps (see [macOS permissions](#macos-permissions)).
5. Stop the recording the same way. The MP3 and the transcript appear in `~/Music/Record Meet`.

To update, choose **About Record Meet → Check for Updates…** in the menu. If a newer version is out, Record Meet offers to open its download page; install it the same way. The same submenu shows the version you have.

To build the app yourself, see [Development](#development).

## Features

### Recording

When a meeting starts, a small question appears in the top right corner of the screen. Click **Record**, or ignore it and it goes away. You can also start and stop a recording at any time from the menu-bar menu or with a shortcut.

While recording, a small window shows the time and three buttons: pause, your microphone on or off, and stop. Drag it anywhere, and it will be in the same place next time.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/panel-dark.png">
    <img src="docs/screenshots/panel-light.png" alt="The recording window twice: recording at 12:34, and paused at 25:03 with the microphone turned off" width="530">
  </picture>
</p>

| Shortcut | Action |
|---|---|
| `⌃⌥⌘R` | Start and stop recording |
| `⌃⌥⌘P` | Pause and resume |
| `⌃⌥⌘M` | Record my microphone on or off |

The shortcuts work from any app and can be changed in **Settings → General**.

The menu bar icon shows what Record Meet is doing:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/icons-dark.png">
    <img src="docs/screenshots/icons-light.png" alt="The menu bar icon in five states: idle, recording, paused, saving and transcribing" width="524">
  </picture>
</p>

Quitting during a recording does not lose it: Record Meet stops, saves the MP3 and then quits.

### What is recorded

**Settings → Recording** has two choices:

| What to record | What goes into the recording |
|---|---|
| Meeting app only | Audio from Microsoft Teams, Zoom, Slack and the browser that runs the meeting |
| All computer audio | Everything the Mac plays |

Your microphone is recorded in both cases unless you turn it off. With **Keep separate tracks**, two extra files stay next to the recording: the participants' voices and your microphone.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-recording-dark.png">
    <img src="docs/screenshots/settings-recording-light.png" alt="Settings → Recording: a choice between Meeting app only and All computer audio, and the Keep separate tracks switch" width="560">
  </picture>
</p>

A meeting in a browser is recognized in Google Chrome, Safari, Microsoft Edge, Arc, Brave, Vivaldi and Opera. In Firefox, Record Meet sees that a call is running but cannot tell which service it is.

### Transcription

With **Transcribe after recording** turned on, the transcript is written as soon as the MP3 is saved. To transcribe a recording you already have, choose **Transcribe Audio File…** in the menu and pick one or several audio files.

Recordings are transcribed one at a time. The menu lists the one in progress and those waiting; each row's submenu has **Pause** (it holds the whole queue) and **Cancel**. A cancelled recording leaves the list and gets no transcript; its MP3 stays.

Recordings are transcribed one at a time, in the order they were made; the menu shows how many are waiting. **Pause Transcription** in the menu stops the work until you choose **Resume Transcription**.

Transcribing with the local Whisper model keeps the Mac busy, which can make your camera stutter in a call. So while a meeting is on, Whisper works slowly, and returns to full speed when the meeting ends.

For the cloud engines, Record Meet cuts out the silence and sends only the speech, in short pieces. That keeps the time stamps exact and means you do not pay for silence.

### Settings

One window with three tabs. Changes are saved as you make them.

- **General** — the recordings folder, the question when a meeting starts, and the keyboard shortcuts.
- **Recording** — what to record and whether to keep separate tracks.
- **Transcription** — the engine, the meeting language and the Whisper model. Its **Cloud Services** section holds the API key and model for OpenAI and Google Gemini; a key is checked with the service when you save it.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-general-dark.png">
    <img src="docs/screenshots/settings-general-light.png" alt="Settings → General: the recordings folder, the Offer to record when a meeting starts switch, and three keyboard shortcuts" width="560">
  </picture>
</p>

Record Meet follows the system appearance, light or dark.

## macOS permissions

macOS asks for each permission the first time it is needed.

| Permission | Why |
|---|---|
| Microphone | To record your voice |
| System audio recording | To record the participants' voices from the meeting app |
| Automation (your browser) | To read the addresses of open tabs and tell a meeting from other microphone use |
| Speech recognition | For Apple's built-in transcription |

If you refuse the microphone, Record Meet records the participants only. If you refuse Automation, meetings in the browser are still noticed, but as a generic call.

## Privacy

- **Recordings stay on your Mac.** They are saved to the folder you choose and are never uploaded by Record Meet itself.
- **Local engines send nothing.** With Apple's engine or Whisper, the audio does not leave your Mac. The Whisper model is downloaded once from Hugging Face.
- **Cloud engines get the speech only.** With OpenAI or Google Gemini, the speech from the recording goes to that service over HTTPS, straight from your Mac, and is billed to your key.
- **Keys** are stored in the macOS Keychain, not in the settings file.
- Record Meet has no server of its own and sends no analytics.

Tell the other participants that you are recording. In many places the law requires their consent.

## Development

Requirements: an Apple Silicon Mac with macOS 14.4 or later, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). `RecordMeet.xcodeproj` is generated from `project.yml` and is not committed.

```bash
scripts/build.sh                 # Debug build into build/DerivedData; prints the .app path
scripts/build.sh Release         # Release build
scripts/package.sh               # Release build + build/dist/RecordMeet-<version>.zip and .dmg
scripts/screenshots.sh           # redraws the README pictures in docs/screenshots
```

The scripts sign the app with the self-signed identity "Rekey Local Signing" when the Keychain has it (set `SIGNING_IDENTITY_NAME` to use another one). With a stable identity, macOS keeps the microphone and system audio permissions across rebuilds. Without one, the scripts sign ad hoc, and macOS asks for the permissions again after each build.

The app depends on [WhisperKit](https://github.com/argmaxinc/WhisperKit) (a Swift package, fetched by Xcode) and on the LAME MP3 encoder. A built `libmp3lame.dylib` is in `Vendor/lame`; `scripts/build-lame.sh` rebuilds it from the official sources. LAME is under the LGPL, and its license is in `Vendor/lame/COPYING`.

### Screenshots

The pictures in this README are drawn off screen from the real views with sample settings; no window is shown and your own settings are not changed. After changing the UI, run `scripts/screenshots.sh`.

### Project layout

| Folder | Contents |
|---|---|
| `RecordMeet/App` | menu, recording window, the meeting question, settings window |
| `RecordMeet/Audio` | audio recording, meeting detection, MP3 export |
| `RecordMeet/Transcription` | transcription engines and the transcript format |
| `RecordMeet/Support` | logging, keyboard shortcuts, Keychain |

Project notes are in [CLAUDE.md](CLAUDE.md).

## Settings and data

| What | Where |
|---|---|
| Recordings and transcripts | `~/Music/Record Meet` (change it in **Settings → General**) |
| Settings | macOS preferences, domain `com.andreymorkovin.recordmeet` |
| API keys | Keychain, service `com.andreymorkovin.recordmeet` |
| Log | `~/Library/Logs/RecordMeet.log` |

A recording is named after the time and the meeting app, for example `2026-12-07 10-00-00 Teams.mp3`, with the transcript in a `.txt` file of the same name.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| No question when a meeting starts | **Offer to record when a meeting starts** is off in **Settings → General**, or the call runs in an app Record Meet does not know. Start the recording from the menu. |
| The recording has only your voice | System audio recording is not allowed. Allow Record Meet in **System Settings → Privacy & Security → Screen & System Audio Recording**. |
| The recording has only the participants | The microphone is not allowed or was turned off for this recording. Check **System Settings → Privacy & Security → Microphone**. |
| A browser meeting is called "Call in …" | Record Meet could not read the tab addresses. Allow it to control the browser in **System Settings → Privacy & Security → Automation**. |
| macOS asks for the permissions after every build from source | The app is signed ad hoc. See [Development](#development). |
| "Currently unavailable" under the engine | Apple's engine needs macOS 26, Whisper needs its model downloaded, and a cloud engine needs an API key. |
| A cloud service rejects the key | The key is wrong or revoked, or the account has no credit. **Settings → Transcription → Cloud Services** shows what the service answered. |
| A shortcut does nothing | Another app has taken it. Set a different one in **Settings → General**. |

To see what Record Meet is doing, read `~/Library/Logs/RecordMeet.log`. It contains no audio, no transcript text and no keys.

See also [CHANGELOG.md](CHANGELOG.md).
