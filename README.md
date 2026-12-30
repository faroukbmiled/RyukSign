<p align="center"><img alt="RyukSign logo" src=".github/images/logo.svg" width="128"></p>

<h1 align="center">RyukSign</h1>

<p align="center">Sign and install iOS apps on your device, with your own certificate.</p>

<p align="center">
  <a href="https://github.com/faroukbmiled/RyukSign/releases"><img alt="GitHub Release" src="https://img.shields.io/github/v/release/faroukbmiled/RyukSign?include_prereleases"></a>
  <a href="https://github.com/faroukbmiled/RyukSign/blob/main/LICENSE"><img alt="GitHub License" src="https://img.shields.io/github/license/faroukbmiled/RyukSign?color=%23C96FAD"></a>
</p>

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/images/Image-dark.png"><source media="(prefers-color-scheme: light)" srcset=".github/images/Image-light.png"><img alt="RyukSign on iPad and iPhone" src=".github/images/Image-light.png"></picture></p>

## Features

- **Tweaks:** import `.dylib`, `.deb`, `.framework`, `.bundle` and `.appex` files, sort them into folders and auto-inject them into the apps you pick.
- **Downloads:** run in the background with a history, retry and progress in the Dynamic Island.
- **Updates:** see what's outdated in your Library and update everything at once.
- **Batch signing:** sign and install many apps in one go, or automatically after a download.
- **Sources:** open instantly, even offline, with favorites, groups, hidden apps and a grid.
- **Installing:** through a local server, or directly with a pairing file, over the built-in VPN or without one.
- **Web Manager:** upload, sign and install from a browser, or mount your files over WebDAV.
- **Console:** live app and system logs with filters and search.
- **Files:** browse, edit, zip and extract, with a hex editor.
- **Escape Scan:** checks apps for sandbox escape tricks before you install them, and can block them while signing.
- **Signing options:** remove extensions, install a separate copy, change the icon, name, version or entitlements.
- **Offload:** free an app's space and keep it in your Library.
- **Widgets:** certificate, updates and downloads on the Home and Lock Screen, plus a Control Center switch for the VPN.
- **Your layout:** choose the tabs, their order, the theme color and the app icon.

Plus everything from Feather: on-device signing with a `.p12` and `.mobileprovision`, [AltStore](https://faq.altstore.io/distribute-your-apps/make-a-source#apps) repositories, app and certificate details and Liquid Glass options. No tracking or analytics. Available in 14 languages.

## Download

Get the latest `.ipa` from [Releases](https://github.com/faroukbmiled/RyukSign/releases). Needs iOS 16 or later.

## How it works

Apps are signed on device with Zsign using your certificate pair, then installed one of two ways.

**Local server.** RyukSign hosts the IPA on a local HTTPS server and opens `itms-services://?action=download-manifest&url=<PLIST_URL>`. On iOS 18 this needs the `Associated Domains`, `Custom Network Protocol`, `MDM Managed Associated Domains` and `Network Extensions` entitlements. Without them, the manifest can be served by an external server such as [plistserver](https://github.com/nekohaxx/plistserver) while the IPA stays local.

**Pairing.** With a [pairing file](https://github.com/jkcoxson/idevice_pair) and a VPN, RyukSign connects to `10.7.0.1` over AFC, uploads the IPA to `/PublicStaging/` and installs it directly, like `ideviceinstaller` but on device. A computer is needed once to create the pairing file. On iOS 17.4 and later it also works without a VPN, over Wi-Fi or Personal Hotspot.

## Building

Requires Xcode 27. See [CONTRIBUTING.md](.github/CONTRIBUTING.md) for details.

```bash
git clone --recursive https://github.com/faroukbmiled/RyukSign.git
cd RyukSign
open RyukSign.xcworkspace
```

Set your own team in Xcode to sign. Fully Local installs in your own build use the on-device certificate

## Contributing

Read the [contribution guide](.github/CONTRIBUTING.md).

## Acknowledgements

Fork of [Feather](https://github.com/claration/Feather) by [claration](https://github.com/claration).

- [idevice](https://github.com/jkcoxson/idevice), used to talk to `installd`
- [Vapor](https://github.com/vapor/vapor), HTTP server
- [Zsign](https://github.com/zhlynn/zsign), on-device signing
- [ElleKit](https://github.com/tealbathingsuit/ellekit), tweak injection
- [LiveContainer](https://github.com/LiveContainer/LiveContainer), fixes and help
- [StikDebug](https://github.com/StikDebug/StikDebug), inspiration for JIT and Console
- [Nuke](https://github.com/kean/Nuke), image caching
- [Asspp](https://github.com/Lakr233/Asspp), HTTP server reference
- [plistserver](https://github.com/nekohaxx/plistserver), hosted at https://api.palera.in

## License

[GPL-3.0](./LICENSE), the same license as Feather. The full source for every release is this repository. Contributions are licensed under GPL-3.0.

## Disclaimer

RyukSign is only distributed on this GitHub page. Copies hosted elsewhere may be malicious.
