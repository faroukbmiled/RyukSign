//
//  AppIconView.swift
//  RyukSign
//
//  Created by samara on 19.06.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View extension: Model
extension AppIconView {
	struct AltIcon: Identifiable {
		var displayName: String
		var author: String
		var key: String?
		var image: UIImage
		var id: String { key ?? displayName }

		init(displayName: String, author: String, key: String? = nil) {
			self.displayName = displayName
			self.author = author
			self.key = key
			self.image = altImage(key)
		}
	}

	private static let _imageCache = NSCache<NSString, UIImage>()

	static func altImage(_ name: String?) -> UIImage {
		let key = (name ?? "WasmTeal") as NSString
		if let cached = _imageCache.object(forKey: key) { return cached }
		let base = Bundle.main.bundleURL.appendingPathComponent(name ?? "WasmTeal").path
		let image = UIImage(contentsOfFile: base + "@3x.png")
			?? UIImage(contentsOfFile: base + "@2x.png")
			?? UIImage(contentsOfFile: base + ".png") ?? UIImage()
		// Never cache the empty placeholder: a preview that
		// failed to load once (file not yet in place) would
		// stay blank for the whole session instead of
		// retrying on the next render.
		if image.size != .zero {
			_imageCache.setObject(image, forKey: key)
		}
		return image
	}
}

// MARK: - View
struct AppIconView: View {
	// The checkmark is driven by local state updated optimistically on tap:
	// `alternateIconName` can lag behind `setAlternateIconName`'s completion,
	// and re-reading it there used to leave the indicator on the old icon.
	@State private var _currentIcon = AppIconView._normalized(UIApplication.shared.alternateIconName)
	@State private var _pendingIcon: String?? = nil
	/// When the last change was confirmed by the system. For a
	/// few seconds after that, `alternateIconName` can still read
	/// the old value (e.g. when the system alert dismisses and
	/// the scene reactivates), so sync must not revert the
	/// checkmark during that window.
	@State private var _lastConfirmedAt: Date?
	// Mirror + revision so other surfaces observing these keys refresh too.
	@AppStorage("wasm.selectedAppIcon") private var _storedIcon = ""
	@AppStorage("wasm.selectedAppIconRevision") private var _iconRevision = ""
	@Environment(\.scenePhase) private var _scenePhase

	/// The primary icon is the teal mark; an older build could
	/// have left "WasmTeal" as the alternate name, which matches
	/// no row (the teal row's key is nil) and would leave the
	/// list with no checkmark at all.
	static func _normalized(_ name: String?) -> String? {
		name == "WasmTeal" ? nil : name
	}

	private func _syncFromSystem() {
		guard _pendingIcon == nil else { return }
		let actual = Self._normalized(UIApplication.shared.alternateIconName)
		if _currentIcon != actual {
			if let confirmed = _lastConfirmedAt,
			   Date().timeIntervalSince(confirmed) < 10 {
				// System value still lagging behind a confirmed
				// change: keep the checkmark, re-check shortly.
				Task { @MainActor in
					try? await Task.sleep(nanoseconds: 2_000_000_000)
					_syncFromSystem()
				}
				return
			}
			withAnimation(.easeInOut(duration: 0.2)) { _currentIcon = actual }
		}
		_storedIcon = actual ?? ""
	}

	private func _select(_ icon: AltIcon) {
		// Preflight against the INSTALLED bundle: an icon added
		// in an update that the older signing copy stripped
		// from CFBundleAlternateIcons can never apply, and the
		// generic system error hid that for versions. Say so.
		if let key = icon.key {
			let declared = ["CFBundleIcons", "CFBundleIcons~ipad"].contains { section in
				((Bundle.main.infoDictionary?[section] as? [String: Any])?["CFBundleAlternateIcons"]
					as? [String: Any])?[key] != nil
			}
			guard declared else {
				Toast.error(String.localized("This icon is not in the installed copy. Update WasmSign again to fix it"))
				return
			}
		}
		guard UIApplication.shared.supportsAlternateIcons else {
			Toast.error(String.localized("Alternate icons are not supported on this device"))
			return
		}
		// Re-tapping the checked row re-applies it when the system
		// value disagrees (checkmark moved but icon never changed).
		guard _pendingIcon == nil else { return }
		if _currentIcon == icon.key,
		   Self._normalized(UIApplication.shared.alternateIconName) == icon.key {
			return
		}
		_pendingIcon = .some(icon.key)
		withAnimation(.easeInOut(duration: 0.2)) { _currentIcon = icon.key }
		// Watchdog: if the completion never arrives, don't leave
		// every row disabled with a stuck spinner.
		Task { @MainActor in
			try? await Task.sleep(nanoseconds: 45_000_000_000)
			if _pendingIcon == .some(icon.key) {
				_pendingIcon = nil
				_syncFromSystem()
			}
		}
		_apply(icon, attempt: 0)
	}

	/// Applies the icon, with bounded retries only: activation
	/// waits are capped (attempt), POSIX 35 backoff is capped
	/// (errorRetries), and a stale attempt whose pending slot
	/// the watchdog already cleared (or a newer tap replaced)
	/// must not apply or move the checkmark afterwards.
	private func _apply(_ icon: AltIcon, attempt: Int, errorRetries: Int = 0) {
		guard _pendingIcon == .some(icon.key) else { return }
		// LSIconAlertManager refuses (POSIX 35) while the app is
		// not fully active; wait for activation instead of
		// failing — but at most ~10s, then give up honestly
		// instead of retrying forever behind the watchdog.
		guard UIApplication.shared.applicationState == .active else {
			guard attempt < 20 else {
				_pendingIcon = nil
				Toast.error(String.localized("The icon did not change. Try again"))
				withAnimation(.easeInOut(duration: 0.2)) {
					_currentIcon = Self._normalized(UIApplication.shared.alternateIconName)
				}
				return
			}
			Task { @MainActor in
				try? await Task.sleep(nanoseconds: 500_000_000)
				_apply(icon, attempt: attempt + 1, errorRetries: errorRetries)
			}
			return
		}
		UIApplication.shared.setAlternateIconName(icon.key) { error in
			DispatchQueue.main.async {
				guard _pendingIcon == .some(icon.key) else { return }
				if let error {
					// POSIX 35 "Resource temporarily unavailable" is
					// transient on current iOS: back off and retry
					// instead of surfacing the raw system error.
					let nsError = error as NSError
					let isTransient = nsError.domain == NSPOSIXErrorDomain && nsError.code == 35
					if isTransient, errorRetries < 5 {
						Task { @MainActor in
							let delay = UInt64(600_000_000) << UInt64(errorRetries)
							try? await Task.sleep(nanoseconds: delay)
							_apply(icon, attempt: attempt, errorRetries: errorRetries + 1)
						}
						return
					}
					_pendingIcon = nil
					// Carry the system code: a bare "try again"
					// hid the actual refusal reason for versions.
					Toast.error(String.localized("The icon did not change. Try again") + " (\(nsError.domain) \(nsError.code))")
					withAnimation(.easeInOut(duration: 0.2)) {
						// Nil is the primary icon, a real value —
						// never fall back to the pre-tap row when
						// the system says primary is current.
						_currentIcon = Self._normalized(UIApplication.shared.alternateIconName)
					}
					return
				}
				// System accepted the change: it DID change (user
				// confirmed) even when alternateIconName lags for
				// seconds. Clear pending now, keep checkmark, no
				// false error banner / stuck spinner.
				_pendingIcon = nil
				_lastConfirmedAt = Date()
				withAnimation(.easeInOut(duration: 0.2)) { _currentIcon = icon.key }
				_storedIcon = icon.key ?? ""
				_iconRevision = UUID().uuidString

			}
		}
	}

	// dont translate
	var sections: [(title: String, icons: [AltIcon])] = [
		("WasmSign", [
			AltIcon(displayName: "WasmSign Teal", author: "Mustafa", key: nil),
			AltIcon(displayName: "WasmSign Dark", author: "Mustafa", key: "WasmDark"),
			AltIcon(displayName: "WasmSign Peach", author: "Mustafa", key: "WasmPeach"),
			AltIcon(displayName: "WasmSign Pastel", author: "Mustafa", key: "WasmPastel"),
			AltIcon(displayName: "WasmSign Mint", author: "Mustafa", key: "WasmMint"),
			AltIcon(displayName: "WasmSign Aurora", author: "Mustafa", key: "WasmAurora"),
			AltIcon(displayName: "WasmSign Sunset", author: "Mustafa", key: "WasmSunset"),
			AltIcon(displayName: "WasmSign Ocean", author: "Mustafa", key: "WasmOcean"),
			AltIcon(displayName: "WasmSign Rose", author: "Mustafa", key: "WasmRose"),
			AltIcon(displayName: "WasmSign Bubble", author: "Mustafa", key: "WasmBubble"),
			AltIcon(displayName: "WasmSign Aqua Light", author: "Mustafa", key: "WasmAquaLight"),
			AltIcon(displayName: "WasmSign Aqua Dark", author: "Mustafa", key: "WasmAquaDark"),
			AltIcon(displayName: "WasmSign Glow Dark", author: "Mustafa", key: "WasmGlowDark"),
			AltIcon(displayName: "WasmSign Glass Light", author: "Mustafa", key: "WasmGlassLight"),
			AltIcon(displayName: "WasmSign Wave Light", author: "Mustafa", key: "WasmWaveLight"),
			AltIcon(displayName: "WasmSign Violet Light", author: "Mustafa", key: "WasmVioletLight"),
			AltIcon(displayName: "WasmSign Mint Light", author: "Mustafa", key: "WasmMintLight")
		]),
		("RyukSign", [
			AltIcon(displayName: "RyukSign", author: "Ryuk", key: "RyukSign"),
			AltIcon(displayName: "RyukSign White", author: "Ryuk", key: "RyukSignWhite"),
			AltIcon(displayName: "RyukSign Black", author: "Ryuk", key: "RyukSignBlack"),
			AltIcon(displayName: "RyukSign V2", author: "Ryuk", key: "RyukSignV2"),
			AltIcon(displayName: "RyukSign Classic", author: "Ryuk", key: "RyukSignClassic"),
			AltIcon(displayName: "RyukSign OG", author: "Ryuk", key: "RyukSignOG")
		]),
		("Feather", [
			AltIcon(displayName: "Feather", author: "claration", key: "Feather"),
			AltIcon(displayName: "Feather (macOS)", author: "claration", key: "V2Mac"),
			AltIcon(displayName: "Feather v1", author: "claration", key: "V1"),
			AltIcon(displayName: "Feather v1 (macOS)", author: "claration", key: "V1Mac"),
			AltIcon(displayName: "Feather v0", author: "claration", key: "V0"),
			AltIcon(displayName: "Feather Donor", author: "claration", key: "Donor")
		]),
		("Wingio", [
			AltIcon(displayName: "Feather", author: "Wingio", key: "Wing")
		])
	]

	// MARK: Body
	var body: some View {
		NBList(String.localized("App Icon")) {
			ForEach(sections, id: \.title) { section in
				NBSection(section.title) {
					ForEach(section.icons) { icon in
						_icon(icon: icon)
					}
				}
			}
		}
		.animation(.easeInOut(duration: 0.2), value: _currentIcon)
		.onAppear { _syncFromSystem() }
		.onChange(of: _scenePhase) { phase in
			if phase == .active { _syncFromSystem() }
		}
	}
}

// MARK: - View extension
extension AppIconView {
	@ViewBuilder
	private func _icon(
		icon: AppIconView.AltIcon
	) -> some View {
		Button {
			_select(icon)
		} label: {
			HStack(spacing: 18) {
				Image(uiImage: icon.image)
					.appIconStyle()

				NBTitleWithSubtitleView(
					title: icon.displayName,
					subtitle: icon.author,
					linelimit: 0
				)

				if ["WasmAurora", "WasmSunset", "WasmOcean", "WasmRose"].contains(icon.key ?? "") {
					NewTag(setting: "appIcon.newIcons")
				}
				if icon.key == "WasmBubble" {
					NewTag(setting: "appIcon.bubbleIcon")
				}
				if ["WasmAquaLight", "WasmAquaDark"].contains(icon.key ?? "") {
					NewTag(setting: "appIcon.aquaIcons")
				}
				if ["WasmGlowDark", "WasmGlassLight", "WasmWaveLight"].contains(icon.key ?? "") {
					NewTag(setting: "appIcon.glowIcons")
				}
				if icon.key == "WasmVioletLight" {
					NewTag(setting: "appIcon.violetIcon")
				}
				if icon.key == "WasmMintLight" {
					NewTag(setting: "appIcon.mintLightIcon")
				}

				Spacer()

				// Always in the layout so the indicator visibly moves
				// instead of popping in after the system catches up.
				ZStack {
					if _pendingIcon == .some(icon.key) {
						ProgressView()
					} else {
						Image(systemName: "checkmark.circle.fill")
							.font(.wasm(.title3))
							.foregroundStyle(Color.accentColor)
							.opacity(_currentIcon == icon.key ? 1 : 0)
							.scaleEffect(_currentIcon == icon.key ? 1 : 0.6)
					}
				}
				.frame(width: 24, height: 24)
				.animation(.easeInOut(duration: 0.2), value: _currentIcon)
			}
			.contentShape(Rectangle())
		}
		.disabled(_pendingIcon != nil)
	}
}
