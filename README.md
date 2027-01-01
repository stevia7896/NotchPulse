<div align="center">
  <img src="assets/icon.png" width="112" height="112" alt="NotchPulse" />

  <h1>NotchPulse</h1>

  <p>Minimal native macOS Dynamic Island.</p>

  <p>
    <a href="https://github.com/stevia7896/NotchPulse/releases/latest">
      <img src="https://img.shields.io/github/v/release/stevia7896/NotchPulse?style=flat-square&color=007AFF" alt="Release" />
    </a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-black?style=flat-square" alt="macOS 14.0+" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square" alt="Swift" />
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-MIT-green?style=flat-square" alt="MIT License" />
    </a>
  </p>

  <br />
  <img src="assets/demo-v7.gif" width="760" alt="NotchPulse Demo" />
</div>

---

## Features

- **Universal Media**: Works with Spotify, Apple Music, browsers (Chrome, Safari, YouTube, Bilibili), and any macOS Now Playing source — compact album art and live waveform, hover to expand full playback controls.
- **Volume & Brightness HUD**: Smooth real-time system volume, mute, and display brightness bars with drag-to-adjust support.
- **Coding Agents**: Task-completion and attention alerts for Claude Code, Codex, Grok Build, and Antigravity with official logos and one-click focus.
- **Native & Lightweight**: Built with SwiftUI and AppKit (~30 MB RAM), stays across all Spaces, and passes clicks through outside the notch so menu bar managers (e.g. Ice) never conflict.

## Install

Download the latest `.dmg` from [Releases](https://github.com/stevia7896/NotchPulse/releases/latest), drag `NotchPulse.app` into `/Applications`, and run once:

```bash
xattr -cr /Applications/NotchPulse.app
```

Or build from source (Command Line Tools only, no Xcode required):

```bash
git clone https://github.com/stevia7896/NotchPulse.git
cd NotchPulse
./scripts/build-app.sh
open /Applications/NotchPulse.app
```

## Agent Hooks

Install the local socket notifier (`/tmp/notchpulse.sock`) for Claude Code and Codex:

```bash
./scripts/install-hooks.sh
```

## License

[MIT](LICENSE)
