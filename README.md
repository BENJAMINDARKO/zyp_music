<p align="center">
  <img src="assets/branding/zyp-music-icon.svg" width="96" alt="ZYP Music logo">
</p>

<h1 align="center">ZYP Music</h1>

<p align="center">
  <b>An Android music player with a built-in DJ.</b><br>
  It streams from YouTube Music, keeps your music on your phone, and mixes one song into the next like a DJ would.
</p>

<p align="center">
  <a href="https://github.com/BENJAMINDARKO/zyp_music/releases/latest"><img src="https://img.shields.io/github/v/release/BENJAMINDARKO/zyp_music?style=flat-square&label=latest&color=2ea043" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platform-Android-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Android">
  <img src="https://img.shields.io/badge/built_with-Flutter-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter">
</p>

<p align="center">
  <a href="https://github.com/BENJAMINDARKO/zyp_music/releases/latest"><b>⬇️ Download the latest APK</b></a>
</p>

---

## What it does

### 🎧 Auto DJ: it picks what plays next
When your queue runs out, Auto DJ keeps the music going. Choose how:

| Mode | What it plays |
|---|---|
| **Similar Songs** | Songs like the one playing. Tapping a song starts this by default |
| **Same Genre** | More of the same genre, ready in seconds |
| **Same Artist** | More songs by the artist playing |
| **Time Travel** | Songs from the same era, in any genre |
| **Country Tour** | Songs from the same country, in any genre |
| **Deep Cuts** | Artists you haven't heard much who still fit your taste |
| **Shuffle Library** | Random songs from your library, online or offline |

Auto DJ stays anchored to the song you started from and plans 10 songs ahead. Its genre knowledge is **African-first**: highlife, hiplife, asakaa, afrobeats, amapiano and many more are understood properly, not lumped together as "world music". Artists it doesn't know yet are looked up in the background.

### 🎛️ Smart DJ: it mixes the songs
Turn on Smart DJ and the songs blend into each other instead of stopping and starting:
- **Beat-matched blends** that line up the beats of both songs
- **Transitions** like echo out, backspin, reverb wash and scratch cuts, plus airhorns and other drops on big changes
- Works with any Auto DJ mode, or just with your own queue
- **Never silent:** if a mix gets stuck, the music comes back on its own

### 🎤 Lyrics and karaoke
- Synced lyrics that **fill in word by word** as they're sung
- **Duets** show the two singers facing each other
- **Karaoke mode** with a countdown, and a **vocal remover** that takes out most of the voice
- Share a few lines as a styled lyric card

### 📊 Your listening, your story
- **Listening stats** worked out on your phone: your 24 hours, your rituals, your sound passport, keepers and passers, and more
- **Week, month and year stories** that play with your own songs behind them, and can be shared as pictures or a video
- Bring in your **YouTube Music history** from Google Takeout, and back up your ZYP history to move it to a new phone
- Plays can be sent to **ListenBrainz** if you want

Nothing about your listening leaves your phone unless you choose to share it.

### 🔊 Sound
- A **16-band equalizer** with presets, your own saved presets, and settings remembered for each speaker or pair of headphones
- Choose where it plays: the phone speaker, wired headphones, or a Bluetooth device

### 📥 Offline
- Download songs, albums and playlists, in the quality you choose
- Covers are kept on the phone, so your downloads look right without internet
- Export albums and playlists as files or as one ZIP

### 🏠 Discover
- A **Home** page shaped by the country, artists and genres you pick when you first open the app
- **New releases** from your artists, your region's chart, and **13 moods** to pick from
- Your picks can come from YouTube Music, Apple Music and Deezer

### 🔔 Everything else
- A full **notification player** with cover art, seek bar and controls
- **Updates inside the app**, with release notes, when a new version comes out

---

## Install

1. Download `app-release.apk` from the [latest release](https://github.com/BENJAMINDARKO/zyp_music/releases/latest).
2. Open it on your Android phone. If asked, allow your browser or file manager to install apps.
3. Open ZYP Music, pick your country, artists and genres (or skip), and press play.

Later updates are offered inside the app.

---

## Build it yourself

You'll need the **Flutter SDK** (Dart 3.12 or newer) and an Android device or emulator.

```bash
git clone https://github.com/BENJAMINDARKO/zyp_music.git
cd zyp_music
flutter pub get
flutter run                    # run on a connected device
flutter build apk --release    # build the APK
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk`. Run the tests with `flutter test`.

The project includes its own patched copy of `just_audio` in `packages/just_audio`. It's used automatically, so there's nothing extra to set up.

<details>
<summary><b>How the code is laid out</b></summary>
<br>

| Folder | What's in it |
|---|---|
| `lib/core/audio` | The mixing engine: crossfades, beat grids, gapless playback, scratches and drops |
| `lib/core/services` | Auto DJ routing, genre knowledge, listening stats and stories, caching, lyrics, updates |
| `lib/data` | YouTube Music and lyrics sources, the local database, and repositories |
| `lib/presentation` | App state (providers) for the player, playlists, downloads, equalizer and settings |
| `lib/ui` | Screens, widgets and the animated story films |
| `android/.../kotlin` | Native audio analysis, the equalizer, output switching and story video export |
| `assets/data` | The genre map, artist matrix and country-to-region data Auto DJ uses |

</details>

---

## What's new

See the **[changelog](CHANGELOG.md)** for every release, or the [releases page](https://github.com/BENJAMINDARKO/zyp_music/releases) for downloads.

---

## Credits

ZYP Music started as a fork of [ytmusix-flowos](https://github.com/niiabe/ytmusix-flowos) by niiabe, and its early look was inspired by [Monochrome](https://monochrome.tf). It has since grown into its own app, with its own DJ engine, design and features.

Made by [Benjamin Akuffo Darko](https://github.com/BENJAMINDARKO).

ZYP Music is a personal project for personal and educational use. It isn't affiliated with YouTube, Google, Apple or Deezer.
