<p align="center"><img alt="WasmSign icon" src=".github/images/wasm-icon.jpg" width="128"></p>

<h1 align="center">WasmSign</h1>

<p align="center"><strong>Sign and install iOS apps on your device, with your own certificate — your mark, your apps.</strong><br>
Version <strong>6.13</strong> · personal fork of <a href="https://github.com/faroukbmiled/RyukSign">RyukSign</a></p>

<p align="center">
  <a href="https://github.com/MustafaMohammed12/WasmSign/releases"><img alt="Release" src="https://img.shields.io/github/v/release/MustafaMohammed12/WasmSign?include_prereleases&label=release&color=0fb5ae"></a>
  <a href="https://github.com/MustafaMohammed12/WasmSign/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/MustafaMohammed12/WasmSign/total?color=7c5cff"></a>
  <img alt="iOS 16+" src="https://img.shields.io/badge/iOS-16%2B-black?logo=apple">
  <a href="https://github.com/MustafaMohammed12/WasmSign/blob/main/LICENSE"><img alt="License" src="https://img.shields.io/github/license/MustafaMohammed12/WasmSign?color=C96FAD"></a>
</p>

<p align="center"><img alt="WasmSign" src=".github/images/wasmsign-hero.png" width="100%"></p>

<p align="center">
  <a href="#-download">⬇️ Download</a> ·
  <a href="#-why-wasmsign">✨ Why WasmSign</a> ·
  <a href="#-features">🧩 Features</a> ·
  <a href="#-how-it-works">⚙️ How it works</a> ·
  <a href="#-building">🛠️ Building</a>
</p>

<p align="center"><img alt="WasmSign" src=".github/images/wasm-hero.png"></p>

---

## ⬇️ Download

> Get the latest unsigned **`WasmSign.ipa`** from [**Releases**](https://github.com/MustafaMohammed12/WasmSign/releases) and sign it with your own certificate. **iOS 16+.** New versions can then update themselves from inside the app.

---

## ✨ Why WasmSign?

**Everything RyukSign does — plus a whole layer built on top.**

| | Only in WasmSign |
|---|---|
| 🏠 **App Store Home** | Rotating full-bleed hero that melts into the background, Top 10 most-downloaded posters, categories, updates & certificate health — instant from cache, even offline |
| ✈️ **Telegram IPAs** | Browse your own channels/groups for `.ipa` / `.dylib` / `.deb`, pin what matters, download & import — your session never leaves your device |
| 🐙 **GitHub as a source** | Paste `owner/repo` and its Releases become installable apps |
| 🔄 **Self-update** | New WasmSign versions sign & install themselves from inside the app — no computer |
| 🧩 **Tweak Store** | Jailbreak tweak sources with Sileo-style package pages, screenshots and icons — every tweak downloads whatever its architecture, then injects while signing |
| 📰 **What's New card** | Floating glass update card with swipeable What's New / More Features / Fixes pages and Try It shortcuts |
| 🛟 **Revoke rescue** | Certificate revoked? Move many apps to a new certificate in one tap, settings remembered per app |
| 🔔 **Smart notifications** | Updates, source releases, Telegram files, certificate expiry — each deep-links to what it's about |
| 🪟 **Clear Liquid Glass** | Real clear-glass buttons, Apple-style Settings with SF Symbols, alternate icons, custom backgrounds & fonts |
| 🇪🇬 **Egyptian Arabic** | Full Arabic UI in Egyptian dialect with automatic RTL |

🚫 No tracking · 🚫 No analytics · 🚫 No premium upsells — just your certificate, your sources and your mark.

---

## 🧩 Features

| | |
|---|---|
| ✍️ **Signing** | On-device with your `.p12` + `.mobileprovision`, batch sign/install, tweak injection (`.dylib` / `.deb` / `.framework` / `.appex`), per-app remembered settings |
| 📚 **Sources** | AltStore repositories + GitHub repos + Telegram — cached, offline-ready, favorites, groups, hidden apps, cross-source search |
| 📲 **Installing** | Local server or pairing file, built-in VPN or without, background downloads with Live Activity |
| 🛡️ **Safety** | Escape Scan checks apps for sandbox-escape tricks before install |
| 💾 **Backup** | Certificates, sources, settings & tweaks in one file — secrets only in a password-encrypted backup |
| 🌐 **Languages** | English default, Egyptian Arabic (RTL), plus German, French, Russian, Spanish, Vietnamese, Turkish, Indonesian, Polish, Italian, Simplified Chinese & Japanese |
| 🎨 **Your layout** | Choose tabs & order, Separate Tab, theme color, app icon, fonts |
| 🧰 **Extras** | Web Manager / WebDAV, file manager + hex editor, offload, widgets & Control Center |

---

## ⚙️ How it works

Apps are signed on device with **Zsign** using your certificate pair, then installed one of two ways:

- 🌐 **Local server** — WasmSign hosts the IPA on a local HTTPS server and opens an `itms-services://` manifest link. On iOS 18 this needs the `Associated Domains`, `Custom Network Protocol`, `MDM Managed Associated Domains` and `Network Extensions` entitlements; without them, an external manifest server such as [plistserver](https://github.com/nekohaxx/plistserver) can serve the manifest while the IPA stays local.
- 🔗 **Pairing** — with a [pairing file](https://github.com/jkcoxson/idevice_pair) and a VPN, WasmSign uploads the IPA over AFC and installs it directly, like `ideviceinstaller` but on device. A computer is needed once to create the pairing file. On iOS 17.4+ it also works without a VPN, over Wi-Fi or Personal Hotspot.

---

## 🛠️ Building

Requires **Xcode 26.6+** (the version CI builds with).

```bash
git clone --recursive https://github.com/MustafaMohammed12/WasmSign.git
cd WasmSign
open RyukSign.xcworkspace
```

Set your own team in Xcode to sign.

---

## 🙏 Acknowledgements

Fork of [RyukSign](https://github.com/faroukbmiled/RyukSign) by [faroukbmiled](https://github.com/faroukbmiled), itself a fork of [Feather](https://github.com/claration/Feather) by [claration](https://github.com/claration). Home design adapted from [Odysseus](https://github.com/mirazbakis/Odysseus) by mbakis (GPL-3.0). All upstream features and credit remain theirs; this fork only adds to it.

[idevice](https://github.com/jkcoxson/idevice) · [Vapor](https://github.com/vapor/vapor) · [Zsign](https://github.com/zhlynn/zsign) · [ElleKit](https://github.com/tealbathingsuit/ellekit) · [LiveContainer](https://github.com/LiveContainer/LiveContainer) · [Nuke](https://github.com/kean/Nuke) · [Asspp](https://github.com/Lakr233/Asspp) · [plistserver](https://github.com/nekohaxx/plistserver)

## 📄 License

[GPL-3.0](./LICENSE), same as upstream RyukSign and Feather. The full source for every release is this repository.

## ⚠️ Disclaimer

This fork is only distributed on this GitHub page. Copies hosted elsewhere may be malicious. You sign apps with your own certificate and are responsible for what you install.
