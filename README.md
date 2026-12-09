<p align="center">
  <img src="docs/banner.png" alt="Tapcast: screen recordings that look edited" width="100%">
</p>

<p align="center">
  <a href="https://github.com/WaliMedugu/tapcast/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/WaliMedugu/tapcast?color=E60023&label=download"></a>
  <a href="https://github.com/WaliMedugu/tapcast/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/WaliMedugu/tapcast/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Android 10+" src="https://img.shields.io/badge/Android-10%2B-3DDC84?logo=android&logoColor=white">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.47%2B-02569B?logo=flutter&logoColor=white">
  <a href="LICENSE"><img alt="License: AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-1F1D1D"></a>
  <a href="https://github.com/WaliMedugu/tapcast/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/WaliMedugu/tapcast?style=social"></a>
</p>

<h3 align="center">Record your Android screen. Get a polished demo video, edited on the phone.</h3>

Tapcast is a free, open-source screen recorder and editor for Android. It
remembers where you tapped while recording, zooms in on those spots with smooth
spring motion, puts the recording inside a phone frame on a wallpaper, and
exports a crisp MP4 that is ready for X, TikTok, Reels, YouTube or your app
store listing. No desktop editor, no watermark, no account and no internet
permission.

**[⬇ Download the latest APK](https://github.com/WaliMedugu/tapcast/releases/latest)**

---

## Why Tapcast

Raw screen recordings are hard to watch: the screen is tiny, taps are
invisible and nothing guides the eye. Making them look good usually means
sending the file to a laptop and spending an hour in an editor. Tapcast does
that work on the phone in a minute.

## Features

**Recording**
- Screen + microphone recording with countdown, pause and resume
- Front-camera webcam bubble recorded alongside the screen
- Tap tracking (optional accessibility service) records where you touch
- Stop from the notification and land straight in the editor
- Doesn't stop the music or audio that is already playing

**Editing**
- **Auto-zoom:** taps become zoom regions with lead-in, hold and exit timing
- Six zoom depths (1.25× to 5×), tap the preview to aim, Focused or Cinematic motion
- Connected zooms glide from one spot to the next without zooming out
- Trim, split, delete and speed up clips; adjust volume; undo and redo
- **Device frames:** Galaxy S24 Ultra, S25 Ultra, S25, iPhone 18, iPhone 15 or frameless
- Optional status bar and navigation bar, frosted and colour-matched to the app you recorded
- Drag and pinch the phone and webcam directly on the canvas
- Tap effects and an on-screen pointer that follows your finger
- 12 wallpapers, 2 animated video backgrounds, gradients, solid colours or your own photo
- Padding, squircle corners, layered shadow and blur
- Aspect ratios for every platform: 9:16, 16:9, 1:1, 4:5, X cover and more, plus crop

**Export**
- 720p, 1080p, 1440p, 4K or original size at 24, 30 or 60 fps
- Hardware H.264 encoding through a GPU compositor
- Exports keep running in the background with progress in the notification
- Saved to *Movies/Tapcast* and ready to share

**App**
- Projects library with search, sort, grid view and a 30-day Trash
- Import any video from your gallery and edit it
- Light and dark themes
- 13 languages: English, Español, Français, Deutsch, Italiano, Nederlands,
  한국어, 日本語, Português (Brasil), Tiếng Việt, 简体中文, 繁體中文, Türkçe

## Install

1. Download `tapcast-v1.0.0.apk` from the [latest release](https://github.com/WaliMedugu/tapcast/releases/latest).
   Phones from the last few years are `arm64-v8a`; the per-ABI APKs are smaller.
2. Open it on your phone and allow installs from that source when asked.
3. Requires Android 10 or newer.

### Turning on auto-zoom

Auto-zoom needs to know where you tapped. Open **Settings → Tap tracking** in
Tapcast and switch on *Tapcast tap tracking* in Android's accessibility
settings. The service only notes touch positions while a recording is running,
and the data never leaves your phone.

## Privacy

Tapcast has no internet permission. Recordings, projects and tap data stay on
your device. There are no analytics, ads or accounts. Full
[privacy policy](https://walimedugu.github.io/tapcast/privacy.html).

## Build from source

You need Flutter 3.47 or newer (Dart 3.13+), the Android SDK and JDK 17.

```powershell
git clone https://github.com/WaliMedugu/tapcast.git
```

```powershell
cd tapcast
```

```powershell
flutter pub get
```

```powershell
flutter run
```

Release builds are signed with the key described in `android/key.properties`.
Without that file they fall back to the debug key, so anyone can build:

```powershell
flutter build apk --release --split-per-abi
```

Run the checks the CI runs:

```powershell
flutter analyze
```

```powershell
flutter test
```

## How it works

| Layer | Where | What it does |
|---|---|---|
| Recording | `android/.../RecorderService.kt` | MediaProjection + MediaRecorder in a foreground service, webcam via Camera2 |
| Tap tracking | `android/.../TapTrackerService.kt` | Accessibility service that writes touch samples next to the video |
| Motion | `lib/core/motion/` | Spring and cubic-bezier easing, zoom strength envelopes, connected zooms, tap → zoom suggestions |
| Scene | `lib/render/scene.dart` | One layout used by both the live preview and the exporter |
| Export | `android/.../Exporter.kt` | MediaCodec decode → single-pass GLES shader compositor → H.264 → MediaMuxer |
| UI | `lib/ui/` | Riverpod state, home library, editor, timeline and panels |

Projects are saved as `.tapcast` JSON files next to the recording, with tap
data in `<video>.cursor.json`.

## Contributing

Bug reports, translations and pull requests are welcome. See
[CONTRIBUTING.md](CONTRIBUTING.md). If Tapcast saved you time, a ⭐ helps other
people find it.

## License

Copyright © 2026 Wali Medugu. Tapcast is released under the
[GNU AGPL-3.0](LICENSE). Third-party fonts, icons and images are listed in
[NOTICE.md](NOTICE.md).
