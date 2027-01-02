<div align="center">

<br/>

<img src="docs/images/logo.png" alt="Mine Music app icon" width="140" />

# Mine Music

**YouTube Music for Android, in two looks: Liquid Glass and Material You**

[![Release](https://img.shields.io/github/v/release/KESPREME/MineMusic?style=flat-square&label=release&labelColor=0d1117&color=4f86d8)](https://github.com/KESPREME/MineMusic/releases/latest)
[![Build](https://img.shields.io/github/actions/workflow/status/KESPREME/MineMusic/release.yml?style=flat-square&label=build&labelColor=0d1117)](https://github.com/KESPREME/MineMusic/actions/workflows/release.yml)
[![Downloads](https://img.shields.io/github/downloads/KESPREME/MineMusic/total?style=flat-square&labelColor=0d1117)](https://github.com/KESPREME/MineMusic/releases)
[![Flutter](https://img.shields.io/badge/Flutter-3.47-02569B?style=flat-square&logo=flutter&labelColor=0d1117)](https://flutter.dev)
[![License](https://img.shields.io/badge/license-GPL--3.0-blue?style=flat-square&labelColor=0d1117)](LICENSE)

[**Download**](#install) · [**Features**](#features) · [**Two themes**](#two-themes) · [**AutoMix**](#automix) · [**Build it**](#build-from-source) · [**Contribute**](#contributing)

<br/>

<img src="docs/images/banner.png" alt="Mine Music: a glass ribbon running past the player in Liquid Glass and in Material You" width="100%" />

</div>

## Overview

Mine Music is a free, open source music player for Android. It plays anything on YouTube Music and
the songs already on your phone, shows lyrics that move with the voice, and can mix one song into
the next. It works signed in or signed out, and updates itself from this repository.

> [!IMPORTANT]
> Mine Music is an independent project. It is not affiliated with, endorsed by, or connected to
> YouTube or Google.

## Two themes

One app, two complete designs. Switch any time in **Settings, Appearance, Theme**.

<table>
  <tr>
    <th width="50%">Material You</th>
    <th width="50%">Liquid Glass</th>
  </tr>
  <tr>
    <td valign="top">
      Material 3 Expressive throughout. Colours come from the cover that is playing, your wallpaper
      or a colour you pick. Shapes morph with the music, the seek bar is a wave, and buttons spring
      under your finger. Light, dark, or following the system.
    </td>
    <td valign="top">
      The default. A dark, calm look where the navigation bar and mini player bend the page beneath
      them like real glass, and the background takes its light from the artwork. A pure black mode
      is there for AMOLED screens.
    </td>
  </tr>
</table>

## Screenshots

### Material You, dark

| Home | Player | Lyrics | Artist |
| :---: | :---: | :---: | :---: |
| <img src="docs/images/screens/material-dark-home.jpg" alt="Material You dark: Home" width="200" /> | <img src="docs/images/screens/material-dark-player.jpg" alt="Material You dark: the player" width="200" /> | <img src="docs/images/screens/material-dark-lyrics.jpg" alt="Material You dark: synced lyrics" width="200" /> | <img src="docs/images/screens/material-dark-artist.jpg" alt="Material You dark: an artist page" width="200" /> |

### Material You, light

| Home | Player | Album | Queue |
| :---: | :---: | :---: | :---: |
| <img src="docs/images/screens/material-light-home.jpg" alt="Material You light: Home" width="200" /> | <img src="docs/images/screens/material-light-player.jpg" alt="Material You light: the player" width="200" /> | <img src="docs/images/screens/material-light-album.jpg" alt="Material You light: an album page" width="200" /> | <img src="docs/images/screens/material-light-queue.jpg" alt="Material You light: the queue" width="200" /> |

### Liquid Glass

| Home | Player | Lyrics | Album |
| :---: | :---: | :---: | :---: |
| <img src="docs/images/screens/glass-home.jpg" alt="Liquid Glass: Home" width="200" /> | <img src="docs/images/screens/glass-player.jpg" alt="Liquid Glass: the player" width="200" /> | <img src="docs/images/screens/glass-lyrics.jpg" alt="Liquid Glass: synced lyrics" width="200" /> | <img src="docs/images/screens/glass-album.jpg" alt="Liquid Glass: an album page" width="200" /> |

### The introduction and your year

| Introduction | Pick a look | Your year | Share it |
| :---: | :---: | :---: | :---: |
| <img src="docs/images/screens/intro-automix.jpg" alt="The introduction: two songs becoming one" width="200" /> | <img src="docs/images/screens/intro-looks.jpg" alt="The introduction: picking Liquid Glass or Material You" width="200" /> | <img src="docs/images/screens/year-days.jpg" alt="Your year: a dot for every day with music" width="200" /> | <img src="docs/images/screens/lyric-share.jpg" alt="A lyric line as a picture to share" width="200" /> |

## Features

<table>
  <tr>
    <td width="50%" valign="top">

#### Listen
- Search, browse and play anything on YouTube Music
- AutoMix, crossfade or gapless between songs
- Offline downloads, and the music files on your phone
- Equalizer with 23 presets, your own presets and a profile per output
- Queue you can reorder and save as a playlist
- Shuffle, repeat, autoplay and a sleep timer
- Casting to Chromecast devices
- Separate quality settings for Wi-Fi and mobile data

    </td>
    <td width="50%" valign="top">

#### Follow along
- Lyrics that sweep word by word where a timed source exists
- Several lyrics sources asked at once, the best timed answer wins
- Translation and romanization
- A full player over the lock screen, off until you turn it on
- Animated album art, limited to Wi-Fi if you like
- Hold a line of the lyrics to share it as a picture
- Replay: your months and years of listening, as a story you can share

    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">

#### Your library
- Sign in with Google for your likes, history and playlists, or stay signed out
- Several accounts and channel profiles
- Playlists you can edit, with search, sort and multi-select
- Import a public Spotify playlist from its link
- Backup and restore: playlists, likes, listening and settings in one file you keep

    </td>
    <td width="50%" valign="top">

#### Feel
- An introduction you can play with, and see again in Settings
- Small cards on Home for New Year, Holi, Diwali, Christmas and more, easy to turn off
- Covers fly from the card you tap to the page it opens
- The player follows your finger open and closed
- Fine seeking: slide away from the bar for smaller steps
- Respects reduced motion, large text and screen readers

    </td>
  </tr>
</table>

## AutoMix

AutoMix plays two songs into each other the way a DJ would. It runs entirely on the phone.

```mermaid
flowchart LR
  A[Next song] --> B[Measure beat, key,<br/>loudness and voice]
  B --> C[Plan where to leave<br/>and where to enter]
  C --> D[Render the mix<br/>in native code]
  D --> E[Hand over cover,<br/>title and times]
```

- **On the beat.** Tempo glides so the two songs line up, without changing their pitch.
- **By band.** Bass, mids and highs are handed over separately, so two bass lines never fight.
- **Careful with voices.** Two singers are kept apart where possible.
- **Its own length.** Each pair of songs decides how long the mix lasts.
- **Honest about doubt.** When a song is hard to read, AutoMix falls back to a simpler mix.

Turn it on in **Settings, Song transitions**, or from the switch in the queue. How it works in
detail: [docs/PLAN-automix-v4.md](docs/PLAN-automix-v4.md).

## Install

1. Open the [latest release](https://github.com/KESPREME/MineMusic/releases/latest) on your phone.
2. For a new install, download `MineMusic-<version>.apk` (arm64, recommended for almost all phones)
   or `MineMusic-<version>-all-phones.apk` (universal, runs on any CPU).
3. Open the APK and allow installs from your browser when Android asks.

Already using Mine Music? Use **Settings → Software Update** in your existing app.
It installs the `MineMusic-old-app-update-1.5.0-<abi>.apk` bridge first. Keep both copies
until the new app confirms the transfer. You can defer the move and return to Software Update later.

Mine Music needs Android 7.0 or newer.

### Updates

The app looks for new releases by itself and shows what changed before you download anything. You can
also check in **Settings, Software update**.

- Downloads resume where they stopped after a lost connection.
- The file is compared with its published SHA-256, and its signature with the app you already have,
  before Android's installer opens.
- Automatic checks can be turned off, and there is an opt-in channel for early builds.

Every APK is built and signed by [GitHub Actions](.github/workflows/release.yml) from this
repository. See [docs/RELEASING.md](docs/RELEASING.md).

## Build from source

| You need | Version |
| --- | --- |
| Flutter | 3.47.1 (includes Dart 3.13.1) |
| JDK | 17 |
| Android SDK | compile and target 36, minimum 24 |
| Android NDK | 28.2.13676358, with CMake |

```bash
git clone https://github.com/KESPREME/MineMusic.git
cd MineMusic
flutter pub get
flutter run --release
```

An APK for one phone, signed with your own debug key:

```bash
flutter build apk --release --target-platform android-arm64
```

Android will not install your own build over a published one, because the signing keys differ.
Uninstall first, or use another device.

Before you send a change:

```bash
flutter analyze   # no errors, and no more than the CI budget of hints
flutter test
```

## Tech stack

| Part | Built with |
| --- | --- |
| App | Flutter and Dart, with `provider` for state |
| Playback | `just_audio` (a patched copy in [packages/just_audio](packages/just_audio)) and `audio_service` |
| AutoMix | C++17 renderer with [Signalsmith Stretch](https://github.com/Signalsmith-Audio/signalsmith-stretch), song analysis in Dart |
| Liquid Glass | `liquid_glass_widgets`, `liquid_glass_easy` and painted glass |
| Material You | An own Material 3 Expressive kit in [lib/m3](lib/m3), shapes from AndroidX |
| Storage | `sqflite`, `shared_preferences`, and `flutter_secure_storage` for sign-in |
| Fonts | Plus Jakarta Sans and Google Sans Flex, bundled |
| Delivery | GitHub Actions and GitHub Releases |

<details>
<summary><b>Where things are</b></summary>

```
lib/
  screens/  presentation/  widgets/   Liquid Glass screens and shared widgets
  m3/                                 Material You: components, pages, player, shapes, motion
  design/                             motion and spacing tokens, glass
  providers/                          app state
  services/
    transition/                       AutoMix: analysis, planner, engine
    lyrics/                           sources, timing, cache
    home/  recommendation/            Home feed and Quick picks
    innertube/                        YouTube Music client
    update/                           in-app updates
packages/just_audio/                  playback plugin with the native mixer
tool/                                 release tools, render tests, performance scripts
```

[CONTEXT.md](CONTEXT.md) lists the rules the code keeps, and why.

</details>

## Contributing

Bug reports, ideas and pull requests are welcome.

- Read [CONTRIBUTING.md](CONTRIBUTING.md) first, and [CONTEXT.md](CONTEXT.md) before changing Home,
  lyrics, motion or glass.
- Open an issue to talk through anything large before you build it.
- Add tests for what you change.
- Report security problems privately, as described in [SECURITY.md](SECURITY.md).
- Be kind: [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

## Disclaimer

Mine Music hosts, uploads and stores no music. It plays files on your device and streams from
services you choose to use. It is made for personal use, and you are responsible for following your
local law and the terms of those services. All artwork and names in the screenshots belong to their
owners.

## License

Mine Music is free software under the [GNU General Public License v3.0](LICENSE). You may use,
study, share and change it. If you distribute it, changed or not, you must provide the source under
the same license.
