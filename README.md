<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Branding/logo-horizontal-dark.svg">
    <img src="Branding/logo-horizontal-light.svg" alt="QoL Notch" width="520">
  </picture>
</p>

<p align="center">
  <b>Your notch, but useful.</b><br>
  A free, open-source Dynamic Island for the Mac, built around a teleprompter that follows your voice.
</p>

<p align="center">
  <a href="https://github.com/u6610909/QoL-notch/releases/latest"><img src="https://img.shields.io/github/v/release/u6610909/QoL-notch?label=Download&style=for-the-badge&color=0A84FF" alt="Download"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?style=for-the-badge&logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/github/license/u6610909/QoL-notch?style=for-the-badge&color=333" alt="MIT License">
  <a href="https://github.com/u6610909/QoL-notch/stargazers"><img src="https://img.shields.io/github/stars/u6610909/QoL-notch?style=for-the-badge&color=f5c518" alt="GitHub stars"></a>
  <a href="CONTRIBUTING.md"><img src="https://img.shields.io/badge/PRs-welcome-30d158?style=for-the-badge" alt="PRs welcome"></a>
</p>

<p align="center">
  <img src="Branding/demo.gif" alt="QoL Notch: the island scrolling a script on its own, then switching to the app launcher" width="720">
</p>

"QoL" is short for quality of life: lots of small, useful things, right where you already look.

## Download

1. Download the `.zip` from the [latest release](https://github.com/u6610909/QoL-notch/releases/latest) and unzip it.
2. Move **QoL Notch.app** to Applications.
3. The first time, **right-click the app → Open**. It isn't notarized by Apple yet, so a normal double-click is blocked once.

If macOS still won't open it:

```bash
xattr -dr com.apple.quarantine "/Applications/QoL Notch.app"
```

## Teleprompter

- **Voice Follow:** the script moves as you speak and waits when you stop. Recognition stays on your Mac where it's supported.
- **Auto Scroll:** no mic needed. Pick a speed from 60 to 240 words a minute; it pauses a little at commas, sentence ends and new paragraphs.
- **Thai first:** Thai and mixed Thai/English scripts are split into words and followed, even though Thai has no spaces.
- **Hidden from screen sharing:** your script sits at the notch, right under the camera, and doesn't show up in Zoom, Meet or recordings.
- **Team scripts:** start a line with `@Name:` and each speaker gets a "You're next" cue before their turn.
- **Rehearse:** after each run you see your time, words per minute, pauses, time per section and filler words.
- **Phone remote:** scan a QR code and control it from your phone's browser. No app needed.
- **Import notes:** open a Markdown or Obsidian note (⌘O) and only the speakable text is kept.
- Click any word to jump to it, or detach the prompter as a free panel you can drag and resize.

- **Stage notes and countdown:** `[pause]` is shown but skipped by Voice Follow, with a 3-2-1 before you start and live time left.

## The island

The island rests inside the notch and opens when you point at it. Pick up to six tools to sit beside the notch, in your order:

| Tool | What it does |
|---|---|
| **Home** | Music, what's next, weather or system load at a glance |
| **Now playing** | Works with any app, browser tabs too. Drag the progress bar, skip, shuffle; the cover spins as a vinyl record and colours the glow |
| **Calendar** | Today and the days ahead, with a Join button for meeting links |
| **Camera** | A quick mirror before a call, with a flip button |
| **Notes** | A quick note, with an optional Touch ID lock |
| **Timer** | Counts down beside the notch while it rests |
| **Clipboard** | Searchable history that survives restarts, screenshots included, with pinning |
| **Shelf** | Drop files on the notch to hold them, then drag them out, ZIP or AirDrop them |
| **Apps** | A small launcher |
| **Shortcuts** | Run your macOS Shortcuts and keep the Mac awake |

Two-finger swipes switch tools and close the island, and scrolling on the notch changes the volume. New in 0.2: see the [guide](docs/GUIDE-0.2.md).

While it rests, the notch speaks up for a moment when something matters: a timer ending, a meeting a minute away, plugging in, low battery, and (if you want) volume and brightness. New screenshots drop out of the notch so you can drag them straight into a chat.

**Experimental:** music controls on the lock screen. Off by default, because it uses parts of macOS that an update could break.

## Make it yours

Five built-in themes, or build your own: accent colour, glow colour, script font and size. Save themes as small `.qoltheme` files to share with friends.

## Build from source

Requires macOS 14+ and the Xcode command line tools.

```bash
./scripts/bundle.sh
open "build/QoL Notch.app"
```

Run the tests with `swift test`. The logo and app icon are drawn from numbers in `scripts/make_logo.py`; run `./scripts/render_logo.sh` after changing them.

The first time you press Start in Voice Follow, macOS asks for microphone and speech recognition access.

## Roadmap

Help wanted on any of these. Comment on the issue to claim it.

- [ ] Translations of the app (Thai, Japanese, Chinese, Spanish…)
- [ ] Notarized builds, so there's no security warning on first open
- [ ] Homebrew cask: `brew install --cask qol-notch`
- [ ] More island tools: weather details, a pomodoro, a battery widget for AirPods
- [ ] A cloned-voice teleprompter rehearsal mode

## Contributing

First-time contributors are very welcome, whether it's a typo, a translation or a new island tool.

1. Read [CONTRIBUTING.md](CONTRIBUTING.md): build in 5 minutes with `swift build`.
2. Pick a [good first issue](https://github.com/u6610909/QoL-notch/labels/good%20first%20issue).
3. Open a pull request. CI runs the build and tests for you.

Questions, ideas or a theme you made? Share them in [Discussions](https://github.com/u6610909/QoL-notch/discussions).

## Support the project

If QoL Notch is useful to you, **a ⭐ on GitHub** is the best way to help other people find it.

[![Star History Chart](https://api.star-history.com/svg?repos=u6610909/QoL-notch&type=Date)](https://star-history.com/#u6610909/QoL-notch&Date)

## License

MIT. See [LICENSE](LICENSE).
