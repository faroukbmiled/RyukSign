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


---

## ⬇️ Download

> Get the latest unsigned **`WasmSign.ipa`** from [**Releases**](https://github.com/MustafaMohammed12/WasmSign/releases) and sign it with your own certificate. **iOS 16+.** New versions can then update themselves from inside the app.

---

## ✨ Why WasmSign?

**Everything RyukSign does — plus a whole layer built on top.** Every addition below is organised by section, with a real screenshot from the app.

### 🏠 Home & Discovery
*البيت والاكتشاف: هيرو زي App Store بيتغير مع التطبيقات، واقتراحات وتصنيفات وتوب 10.*

| App Store hero — banner/artwork or icon, background melts from the app's own colours | Suggested, updates & newest from your top sources | Browse Categories with certificate health |
|---|---|---|
| <img src=".github/images/feature-home-hero.jpg" width="240"> | <img src=".github/images/feature-home-suggested.jpg" width="240"> | <img src=".github/images/feature-home-categories.jpg" width="240"> |

| Top 10 posters | Games To Try & Recently Added |
|---|---|
| <img src=".github/images/feature-home-top10.jpg" width="240"> | <img src=".github/images/feature-home-games.jpg" width="240"> |

- Full Screen / Cards hero, Icons / Artwork, app banner first at full quality, finger-following background, auto-rotate, greeting header, filter chips (For You / Updates / GitHub / Telegram)
- Instant Home from snapshot + unified cache; sections refresh behind, never a blank screen

### 📚 Sources, GitHub & Search
*السورسات: GitHub كمصدر، بحث شامل، وTryBox جاهز جوّه التطبيق.*

| GitHub as a source — paste `owner/repo`, its Releases become apps | TryBox built-in source, updates tracked automatically | Search across everything |
|---|---|---|
| <img src=".github/images/feature-sources-github.jpg" width="240"> | <img src=".github/images/feature-trybox.jpg" width="240"> | <img src=".github/images/feature-search.jpg" width="240"> |

- AltStore repositories + GitHub repos + Telegram, one unified cache (app + jailbreak sources), offline-ready, favorites, groups, hidden apps
- **Repo Maker** — build your own source from Library apps, GitHub releases or IPA links, validate/auto-repair, export JSON or add links
- Spotlight-style Search across sources, Telegram and tweaks

### ✈️ Telegram
*تليجرام: قنواتك وجروباتك كمصدر تطبيقات، والجلسة ما بتطلعش من جهازك.*

| Important channels — pinned first, file counts, sort by date |
|---|
| <img src=".github/images/feature-telegram.jpg" width="360"> |

- Browse your own channels/groups for `.ipa` / `.dylib` / `.deb`, pin what matters, download & import; session never leaves your device

### 🧩 Tweaks & Themes
*التويكس والثيمات: متجر جلبريك بصفحة باكدج زي Sileo، وثيمات أيقونات.*

| Tweak Store — jailbreak sources, real source pictures, All Sources | Icon Themes | Alternate app icons |
|---|---|---|
| <img src=".github/images/feature-tweak-store.jpg" width="240"> | <img src=".github/images/feature-icon-themes.jpg" width="240"> | <img src=".github/images/feature-app-icons.jpg" width="240"> |

- Sileo-style package page with icon, screenshots and details; **every tweak/theme downloads whatever its architecture**, then injects while signing; paid sources use your own purchase
- Saved tweaks, multi-source add (paste many links at once), unified cache so the store opens instantly

### ✍️ Signing & Library
*التوقيع والمكتبة: توقيع على الجهاز بشهادتك، وحالة الشهادة دايمًا قدامك.*

| Library — updates, active installs, certificate health | Certificate card on Home |
|---|---|
| <img src=".github/images/feature-library.jpg" width="240"> | <img src=".github/images/feature-certificate.jpg" width="240"> |

- On-device signing with your `.p12` + `.mobileprovision`, batch sign/install, tweak injection (`.dylib` / `.deb` / `.framework` / `.appex`), per-app remembered settings, Fix File Picker built in
- Library layouts (native / cards / chips), old → new version updates, Escape Scan safety check, revoke rescue to a new certificate in one tap
- Local server or pairing install, background downloads with Live Activity, floating downloads card

### 🔔 Notifications & Updates
*الإشعارات والتحديثات: تنبيهات ذكية، وتحديث ذاتي من جوّه التطبيق.*

| Smart notifications — updates, sources, GitHub, Telegram, certificate | Floating glass What's New card with Try It shortcuts |
|---|---|
| <img src=".github/images/feature-notifications.jpg" width="240"> | <img src=".github/images/feature-whats-new.jpg" width="240"> |

- Deep-linked notifications, no duplicates, per-source control, Check Now with progress
- **Keep WasmSign Running** (optional, off by default) — silent audio or location keep-alive so checks stay fast in the background
- Self-update: new versions download, sign and install from inside the app — no computer

### 🪟 Design & Language
*التصميم واللغة: زجاج سائل شفاف، وعربي مصري كامل.*

- Clear Liquid Glass buttons and tab bar with a Frosted ↔ Clear transparency slider, Separate Tab, custom backgrounds, fonts and tab order
- Full Egyptian Arabic UI with automatic RTL, plus English (default), German, French, Russian, Spanish, Vietnamese, Turkish, Indonesian, Polish, Italian, Simplified Chinese & Japanese
- Backup of certificates, sources, settings & tweaks in one file — secrets only in a password-encrypted backup; Web Manager / WebDAV, file manager + hex editor, offload, widgets & Control Center

🚫 No tracking · 🚫 No analytics · 🚫 No premium upsells — just your certificate, your sources and your mark.

---

## 🧩 Features at a glance

| | |
|---|---|
| ✍️ **Signing** | On-device, batch, tweak injection, per-app settings |
| 📚 **Sources** | AltStore + GitHub + Telegram + TryBox, unified cache, Repo Maker |
| 🏠 **Home** | App Store hero/banner, Top 10, categories, instant snapshot |
| 🧩 **Tweaks** | Tweak Store, Sileo package pages, Icon Themes |
| 🔔 **Updates** | Smart notifications, Keep Running, self-update, What's New card |
| 🌐 **Languages** | English, Egyptian Arabic RTL + 11 more |
| 🎨 **Your layout** | Liquid Glass, tabs, icons, fonts, backgrounds |
| 🧰 **Extras** | Web Manager, file manager, widgets, backup |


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
