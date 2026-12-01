# Contributing to QoL Notch

Thanks for helping! QoL Notch is a small, friendly project: first-time contributors are very welcome, and no change is too small (a typo, a translation, a bug report with a screen recording all count).

## Quick start (5 minutes)

You need a Mac with **macOS 14+** and the **Xcode command line tools** (`xcode-select --install`). A Mac with a notch is nice but not required: the island also works under the menu bar.

```bash
git clone https://github.com/u6610909/QoL-notch.git
cd QoL-notch
swift build          # compile
swift test           # run the tests (fast, no UI)
./scripts/bundle.sh  # build "build/QoL Notch.app"
open "build/QoL Notch.app"
```

`bundle.sh` signs with your first "Apple Development" certificate if you have one (so macOS permissions survive rebuilds), and falls back to ad-hoc signing if you don't. Set `QOL_SIGN_ID` to choose a certificate.

## Where things live

| Path | What it is |
| --- | --- |
| `Sources/QoLNotch/QoLNotchApp.swift` | App entry, menus, launch wiring |
| `Sources/QoLNotch/PrompterModel.swift`, `PrompterView.swift` | The teleprompter: script, state, the panel at the notch |
| `Sources/QoLNotch/SpeechTracker.swift`, `Matcher.swift`, `Tokenizer.swift` | Voice Follow: speech recognition and matching spoken words to the script (Thai word splitting lives here) |
| `Sources/QoLNotch/AutoScroll.swift` | Auto Scroll mode |
| `Sources/QoLNotch/Island/` | The Dynamic Island: `IslandState` (tabs, open/close), `IslandView`, one file per group of tools, `Motion.swift` (every spring and transition), `Peek.swift` (short messages in the resting notch) |
| `Sources/QoLNotch/Island/SystemHUD.swift`, `MediaKeyTap.swift` | Volume and brightness in the notch |
| `Sources/QoLNotch/Theme*.swift` | Themes and `.qoltheme` files |
| `Sources/QoLNotch/RemoteServer.swift` | The phone remote (local web page over Wi-Fi) |
| `Resources/` | `Info.plist`, app icon, the now-playing helper |
| `Tests/QoLNotchTests/` | Unit tests for everything that can be tested without a screen |
| `scripts/` | Build, bundle and logo scripts |

## Good first issues

Look for the [`good first issue`](https://github.com/u6610909/QoL-notch/labels/good%20first%20issue) label. Comment on one to claim it; if you get stuck, ask in the issue, no question is silly.

Ideas that are always welcome:
- **Translations** of the app's text (Thai, Japanese, Chinese, Spanish…)
- **New island tools**: a small self-contained view in `Island/`, added to `IslandTab`
- **Bug reports** with your macOS version, Mac model and a short screen recording

## Making a pull request

1. Fork, then create a branch: `git checkout -b my-change`.
2. Keep the change focused: one fix or feature per PR.
3. Run `swift build && swift test` before pushing. CI runs the same.
4. For anything visual, add a screenshot or a short GIF to the PR.
5. Write the PR description in plain words: what changed and why.

### Style

- SwiftUI first, AppKit only where SwiftUI can't do it.
- Motion goes through `IslandMotion` in `Motion.swift`, so the whole app moves the same way.
- Comments explain *why*, not what. User-facing text is short and plain.
- No new dependencies without discussing it in an issue first.

### Licensing: please read

QoL Notch is **MIT** licensed. Please **don't copy code from GPL projects** (for example Atoll or Boring Notch, which are GPL-3.0); ideas are fine, code isn't. By opening a PR you agree your contribution is released under the MIT licence.

## Code of conduct

Be kind and patient. See [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
