<p align="center"><img alt="WasmSign icon" src=".github/images/wasm-icon.jpg" width="128"></p>

<h1 align="center">WasmSign</h1>

<p align="center">Sign and install iOS apps on your device, with your own certificate — your mark, your apps.<br>
<strong>Version 5.5</strong> — personal fork of <a href="https://github.com/faroukbmiled/RyukSign">RyukSign by faroukbmiled</a>.</p>

<p align="center">
  <a href="https://github.com/MustafaMohammed12/RyukSign/releases"><img alt="GitHub Release" src="https://img.shields.io/github/v/release/MustafaMohammed12/RyukSign?include_prereleases"></a>
  <a href="https://github.com/MustafaMohammed12/RyukSign/blob/main/LICENSE"><img alt="GitHub License" src="https://img.shields.io/github/license/MustafaMohammed12/RyukSign?color=%23C96FAD"></a>
</p>

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/images/Image-dark.png"><source media="(prefers-color-scheme: light)" srcset=".github/images/Image-light.png"><img alt="WasmSign icons" src=".github/images/Image-light.png"></picture></p>

WasmSign keeps every upstream RyukSign feature and adds its own layer on top: an
App Store-style Home, IPAs from your own Telegram account, GitHub repositories as
sources, self-updates from this repo's releases, and one-tap re-signing of many
apps onto a new certificate after a revoke.

## What's in this fork

- **Home:** an App Store-style front page — featured and newest apps from your
  sources, categories, search across apps/sources/channels, certificate health,
  pending updates and your pinned Telegram channels, all in one place.
- **IPAs from Telegram:** connect your own Telegram account (your own
  `api_id`/`api_hash` from [my.telegram.org](https://my.telegram.org)) and browse
  the channels and groups you already follow for `.ipa`, `.dylib` and `.deb`
  files. Pin the channels that matter, download with progress/pause/cancel in the
  Downloads tab, and import straight into your Library or tweak collection.
  Credentials and the session live only on your device (Keychain + app
  container); traffic goes directly to Telegram via TDLib. Personal chats are
  never listed.
- **GitHub sources:** add any GitHub repository as a source with just
  `owner/repo` (or the full URL) — its Releases' IPA assets become installable
  apps. An optional personal access token, stored in the Keychain and sent only
  to `api.github.com`, lifts the API limit from 60 to 5,000 requests/hour and
  unlocks private repositories.
- **Self-update:** WasmSign checks this repo's GitHub Releases for a newer build
  and can sign and install it with your selected certificate, so updating the
  app itself doesn't need a computer either.
- **Re-sign Apps:** certificate revoked or expired? Settings → Certificates →
  Re-sign Apps moves many signed apps to another certificate at once — same
  bundle ID, name, icon, tweaks and signing options — and installs each one over
  itself, so app data stays. Apps stranded on a revoked/expired certificate are
  pre-selected for you.
- **Same settings as last time:** every sign is remembered per app
  (certificate, bundle ID, name, icon, tweaks, options) and reused automatically
  for updates and re-signs.
- **Backup & Restore:** certificates, sources, settings (including favorites,
  hidden apps, pinned channels and update pins), tweaks, and — in a
  password-encrypted backup only — your GitHub token and Telegram sign-in and
  session, all in one file.
- **Languages:** in-app language setting, English by default, with full
  Egyptian Arabic (RTL) one tap away in Settings. Also localized: German,
  French, Russian, Spanish, Vietnamese, Turkish, Indonesian, Polish, Italian,
  Simplified Chinese and Japanese.

## Everything from upstream RyukSign

- **Tweaks:** import `.dylib`, `.deb`, `.framework`, `.bundle` and `.appex` files, sort them into folders and auto-inject them into the apps you pick.
- **Downloads:** run in the background with a history, retry and progress in the Dynamic Island.
- **Updates:** see what's outdated in your Library and update everything at once.
- **Batch signing:** sign and install many apps in one go, or automatically after a download.
- **Sources:** open instantly, even offline, with favorites, groups, hidden apps and a grid.
- **Installing:** through a local server, or directly with a pairing file, over the built-in VPN or without one.
- **Web Manager:** upload, sign and install from a browser, or mount your files over WebDAV.
- **Files:** browse, edit, zip and extract, with a hex editor.
- **Escape Scan:** checks apps for sandbox escape tricks before you install them, and can block them while signing.
- **Signing options:** remove extensions, install a separate copy, change the icon, name, version or entitlements.
- **Offload:** free an app's space and keep it in your Library.
- **Widgets:** certificate, updates and downloads on the Home and Lock Screen, plus a Control Center switch for the VPN.
- **Your layout:** choose the tabs, their order, the theme color and the app icon.

Home design adapted from [Odysseus](https://github.com/mirazbakis/Odysseus) by mbakis (GPL-3.0): midnight theme, featured carousel and 3-row shelves, keeping WasmSign's own features on top.

Plus everything from Feather: on-device signing with a `.p12` and `.mobileprovision`, [AltStore](https://faq.altstore.io/distribute-your-apps/make-a-source#apps) repositories, app and certificate details and Liquid Glass options. No tracking or analytics.

## Download

Get the latest unsigned `.ipa` from [Releases](https://github.com/MustafaMohammed12/RyukSign/releases)
and sign it with your own certificate. Needs iOS 16 or later. Every push to
`main` is built by GitHub Actions and published there automatically.

## How it works

Apps are signed on device with Zsign using your certificate pair, then installed one of two ways.

**Local server.** WasmSign hosts the IPA on a local HTTPS server and opens `itms-services://?action=download-manifest&url=<PLIST_URL>`. On iOS 18 this needs the `Associated Domains`, `Custom Network Protocol`, `MDM Managed Associated Domains` and `Network Extensions` entitlements. Without them, the manifest can be served by an external server such as [plistserver](https://github.com/nekohaxx/plistserver) while the IPA stays local.

**Pairing.** With a [pairing file](https://github.com/jkcoxson/idevice_pair) and a VPN, WasmSign connects to `10.7.0.1` over AFC, uploads the IPA to `/PublicStaging/` and installs it directly, like `ideviceinstaller` but on device. A computer is needed once to create the pairing file. On iOS 17.4 and later it also works without a VPN, over Wi-Fi or Personal Hotspot.

## Building

Requires Xcode 26.6 or later (the version CI builds with).

```bash
git clone --recursive https://github.com/MustafaMohammed12/RyukSign.git
cd RyukSign
open RyukSign.xcworkspace
```

Set your own team in Xcode to sign. Fully Local installs in your own build use the on-device certificate.

## Acknowledgements

Fork of [RyukSign](https://github.com/faroukbmiled/RyukSign) by
[faroukbmiled](https://github.com/faroukbmiled), itself a fork of
[Feather](https://github.com/claration/Feather) by
[claration](https://github.com/claration). All upstream features and credit
remain theirs; this fork only adds to it.

- [idevice](https://github.com/jkcoxson/idevice), used to talk to `installd`
- [Vapor](https://github.com/vapor/vapor), HTTP server
- [Zsign](https://github.com/zhlynn/zsign), on-device signing
- [ElleKit](https://github.com/tealbathingsuit/ellekit), tweak injection
- [LiveContainer](https://github.com/LiveContainer/LiveContainer), fixes and help
- [Nuke](https://github.com/kean/Nuke), image caching
- [Asspp](https://github.com/Lakr233/Asspp), HTTP server reference
- [plistserver](https://github.com/nekohaxx/plistserver), hosted at https://api.palera.in

## License

[GPL-3.0](./LICENSE), the same license as upstream RyukSign and Feather. The full source for every release is this repository. Contributions are licensed under GPL-3.0.

## Disclaimer

This fork is only distributed on this GitHub page. Copies hosted elsewhere may be malicious. You sign apps with your own certificate and are responsible for what you install.
