<div align="center">

# VyseTV Previous Episodes Plugin

Go back to earlier episodes in [VyseTV](https://github.com/ayman700-UX/VyseTV) without backing out of the video player.

[![Release](https://img.shields.io/github/v/release/2wnontop/vysetv-previous-episodes-plugin?label=download&color=ffa53a)](https://github.com/2wnontop/vysetv-previous-episodes-plugin/releases/latest)
[![Platforms](https://img.shields.io/badge/platforms-Mac%20%7C%20Windows%20%7C%20Android%20%7C%20iOS%20%7C%20Linux-2a2d3d)](#direct-downloads)

[Preview](#preview) · [What it does](#what-it-does) · [Quick Patch Script](#quick-patch-script) · [Direct Downloads](#direct-downloads) · [FAQ](#faq)

</div>

> [!NOTE]
> This is only up for people who want this right now. Once the VyseTV devs add a Previous Episode button and earlier anime episodes to the official app, you won't need this anymore.
>
> Because this is a community build, VyseTV account login/sync and Watch Party won't connect (VyseTV keeps its account server private). Everything else works normally without signing in.

## Preview

<p align="center">
  <img src="assets/player-previous-button.png" alt="Previous episode button in the player bar" width="420" />
  <img src="assets/episodes-drawer.png" alt="Episodes drawer showing earlier episodes above Now playing" width="420" />
</p>

## What it does

- **Previous Episode button**: adds a back-episode button (`|<`) right next to Next Episode on Mac, Windows, Linux, iPhone/iPad, Android, and TV remotes. Works across seasons too (going back from Season 2 Episode 1 jumps to the last episode of Season 1).
- **Keyboard shortcut**: press **`P`** (or your media Previous key) to jump back an episode.
- **Full anime episode list**: opening the **Episodes** panel while watching an anime now shows every episode from Episode 1 onward instead of hiding episodes before the one you're watching, and scrolls straight to your current episode even in long 200+ episode anime.

## Quick Patch Script

Already have VyseTV installed on **Mac**, **Windows**, or **Linux**? You don't need to uninstall or re-download the app. Run the script below and it updates your VyseTV in place without touching your watch history, settings, addons, or any other VyseTV plugins you installed. Whenever VyseTV releases an update later, just run it again.

<details>
<summary><b>Mac</b> (Terminal, requires Xcode from the App Store)</summary>

```bash
curl -fsSL https://raw.githubusercontent.com/2wnontop/vysetv-previous-episodes-plugin/main/install.sh | bash
```

</details>

<details>
<summary><b>Windows</b> (PowerShell)</summary>

```powershell
irm https://raw.githubusercontent.com/2wnontop/vysetv-previous-episodes-plugin/main/install.ps1 | iex
```

</details>

<details>
<summary><b>Linux</b> (Terminal, works on x86_64 and ARM64)</summary>

```bash
curl -fsSL https://raw.githubusercontent.com/2wnontop/vysetv-previous-episodes-plugin/main/install.sh | bash
```

</details>

## Direct Downloads

On **Android, iPhone/iPad, Linux**, or prefer grabbing a ready-to-use file instead of running the script? Download the file for your device from the **[Latest Release](https://github.com/2wnontop/vysetv-previous-episodes-plugin/releases/latest)**:

| Device | File | How to install |
| --- | --- | --- |
| **Mac** | `VyseTV-prev-episodes-macos.dmg` | Open it and drag VyseTV to Applications *(first open: right-click -> Open)* |
| **Windows** | `VyseTV-prev-episodes-windows-x64.zip` | Unzip and open `vyse_tv.exe` |
| **Android / Android TV** | `VyseTV-prev-episodes-android-arm64.apk` | Install the APK *(use `armv7` on older devices)* |
| **iPhone / iPad** | `VyseTV-prev-episodes-ios-unsigned.ipa` | Sideload with AltStore, SideStore, Sideloadly, or TrollStore |
| **Linux** | `VyseTV-prev-episodes-linux-x86_64.AppImage` | Download and run it *(or `aarch64` on ARM)* |

Your watch history, settings, and addons are safe. *(On Android, you may need to uninstall normal VyseTV first before installing this one.)*

## FAQ

<details>
<summary><b>Why would someone need this?</b></summary>

Normally in VyseTV, the player only has a Next Episode button, and opening the Episodes list on an anime only shows the episode you're on and the ones after it. If you want to rewatch an earlier episode or accidentally skip ahead, you have to back all the way out of the player. This fixes both.

</details>

<details>
<summary><b>Why isn't this on the VyseTV Addons / Plugins page?</b></summary>

The Addons page inside VyseTV can only add new sites to watch shows from. It can't change the video player or add new buttons, so this has to be installed as its own app update until the VyseTV devs add it officially.

</details>

<details>
<summary><b>Does account sync / Watch Party work in this build?</b></summary>

Because this is a community build and not signed by the official VyseTV devs, account sync, Watch Party, and built-in auto-updates aren't included. Everything else works like normal.

</details>

<details>
<summary><b>Can I use this with the Defaults plugin too?</b></summary>

Yes. Just run both install scripts in any order. They save your active plugins and automatically keep both installed together without overwriting each other (pass `--remove` / `-Remove` later to remove one).

</details>
