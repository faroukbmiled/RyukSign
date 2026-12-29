//
//  AppFont.swift
//  RyukSign
//
//  App-wide font choice. Rounded is the default. Design presets
//  (rounded/system/serif/monospaced) flow through SwiftUI's
//  fontDesign environment so every system text style follows.
//  Named-family presets cannot ride that environment — an
//  explicit .font(.headline) anywhere would stay SF — so every
//  explicit text style in the app goes through Font.wasm(_:),
//  which resolves the chosen family at the style's own size.
//  Arabic presets use families that ship with iOS, so nothing
//  is bundled or downloaded.
//

import SwiftUI
import UIKit

enum AppFont: String, CaseIterable {
	case rounded
	case system
	case serif
	case monospaced
	// Arabic families shipped with iOS.
	case sfArabic = "SFArabic"
	case geeza = "GeezaPro"
	case damascus = "Damascus"
	case baghdad = "Baghdad"
	case alNile = "AlNile"
	// English families shipped with iOS.
	case avenir = "AvenirNext"
	case futura = "Futura"
	case georgia = "Georgia"
	case palatino = "Palatino"
	case gillSans = "GillSans"

	static let storageKey = "wasm.appFont"

	/// Font.wasm reads this for every text in every row;
	/// hitting UserDefaults each time showed up in scroll.
	/// Cached, invalidated when defaults change.
	private static var _cachedCurrent: AppFont?
	private static var _cacheObserver: NSObjectProtocol?

	static var current: AppFont {
		if let _cachedCurrent { return _cachedCurrent }
		if _cacheObserver == nil {
			_cacheObserver = NotificationCenter.default.addObserver(
				forName: UserDefaults.didChangeNotification, object: nil, queue: nil
			) { _ in AppFont._cachedCurrent = nil }
		}
		let value = UserDefaults.standard.string(forKey: storageKey)
			.flatMap(AppFont.init(rawValue:)) ?? .rounded
		_cachedCurrent = value
		return value
	}

	var title: String {
		switch self {
		case .rounded: .localized("Rounded")
		case .system: .localized("System")
		case .serif: .localized("Serif")
		case .monospaced: .localized("Monospaced")
		case .sfArabic: "SF Arabic"
		case .geeza: "Geeza Pro"
		case .damascus: "Damascus"
		case .baghdad: "Baghdad"
		case .alNile: "Al Nile"
		case .avenir: "Avenir Next"
		case .futura: "Futura"
		case .georgia: "Georgia"
		case .palatino: "Palatino"
		case .gillSans: "Gill Sans"
		}
	}

	/// Section the picker lists this preset under.
	var isArabicPreset: Bool {
		switch self {
		case .sfArabic, .geeza, .damascus, .baghdad, .alNile: true
		default: false
		}
	}

	var isEnglishPreset: Bool {
		switch self {
		case .avenir, .futura, .georgia, .palatino, .gillSans: true
		default: false
		}
	}

	var design: Font.Design {
		switch self {
		case .rounded: .rounded
		case .serif, .georgia, .palatino: .serif
		case .monospaced: .monospaced
		default: .default
		}
	}

	/// iOS family name for named presets; nil for design presets.
	/// Font.custom falls back to the system font if a family is
	/// missing on a given iOS version, so this never breaks text.
	var familyName: String? {
		switch self {
		case .rounded, .system, .serif, .monospaced: nil
		case .sfArabic: "SF Arabic"
		case .geeza: "Geeza Pro"
		case .damascus: "Damascus"
		case .baghdad: "Baghdad"
		case .alNile: "Al Nile"
		case .avenir: "Avenir Next"
		case .futura: "Futura"
		case .georgia: "Georgia"
		case .palatino: "Palatino"
		case .gillSans: "Gill Sans"
		}
	}

	/// Font for picker previews and default body text.
	func font(size: CGFloat = 17, weight: Font.Weight = .regular) -> Font {
		if let familyName {
			return .custom(familyName, size: size, relativeTo: .body).weight(weight)
		}
		return .system(size: size, weight: weight, design: design)
	}

	/// The chosen font at a text style's own size, scaling with
	/// Dynamic Type exactly like the system style it replaces.
	/// Headline keeps its semibold weight; a .weight()/.bold()
	/// chained at the call site still wins over it.
	func font(style: Font.TextStyle) -> Font {
		guard let familyName else {
			return .system(style, design: design)
		}
		let base = Font.custom(familyName, size: style.wasmPointSize, relativeTo: style)
		return style == .headline ? base.weight(.semibold) : base
	}

	/// The chosen font at a fixed size (hero titles, badges,
	/// symbols), preserving the size the call site picked.
	func font(fixedSize size: CGFloat, weight: Font.Weight = .regular) -> Font {
		if let familyName {
			return .custom(familyName, fixedSize: size).weight(weight)
		}
		return .system(size: size, weight: weight, design: design)
	}

	// MARK: UIKit chrome

	/// UIFont twin of the chosen preset, for the UIKit surfaces
	/// SwiftUI environment cannot reach (navigation titles, tab
	/// labels, bar buttons, segmented controls).
	func uiFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
		if let familyName {
			let descriptor = UIFontDescriptor(fontAttributes: [.family: familyName])
			let traits: UIFontDescriptor.SymbolicTraits = weight.rawValue >= UIFont.Weight.semibold.rawValue ? .traitBold : []
			let resolved = descriptor.withSymbolicTraits(traits) ?? descriptor
			return UIFont(descriptor: resolved, size: size)
		}
		let base = UIFont.systemFont(ofSize: size, weight: weight)
		guard let descriptor = base.fontDescriptor.withDesign(design.uiDesign) else { return base }
		return UIFont(descriptor: descriptor, size: size)
	}

	/// Points the UIKit chrome at the chosen font. Only title
	/// text attributes are set — never a background appearance —
	/// so the system glass navigation/tab bars stay untouched.
	/// Appearance proxies reach bars created afterwards; the
	/// root tree rebuild on font change recreates them.
	static func applyToUIKitChrome() {
		let font = current
		UINavigationBar.appearance().largeTitleTextAttributes = [
			.font: font.uiFont(size: 34, weight: .bold)
		]
		UINavigationBar.appearance().titleTextAttributes = [
			.font: font.uiFont(size: 17, weight: .semibold)
		]
		UIBarButtonItem.appearance().setTitleTextAttributes(
			[.font: font.uiFont(size: 17)], for: .normal)
		UIBarButtonItem.appearance().setTitleTextAttributes(
			[.font: font.uiFont(size: 17, weight: .semibold)], for: .highlighted)
		UITabBarItem.appearance().setTitleTextAttributes(
			[.font: font.uiFont(size: 10, weight: .medium)], for: .normal)
		UISegmentedControl.appearance().setTitleTextAttributes(
			[.font: font.uiFont(size: 13, weight: .medium)], for: .normal)
		UISegmentedControl.appearance().setTitleTextAttributes(
			[.font: font.uiFont(size: 13, weight: .semibold)], for: .selected)
	}
}

extension Font {
	/// Every explicit text style in the app resolves through
	/// here, so the chosen font — design or named family —
	/// actually applies everywhere, not just to default text.
	/// Reads the stored choice at render time; the root tree
	/// rebuilds on change, so the switch is live.
	static func wasm(_ style: Font.TextStyle) -> Font {
		AppFont.current.font(style: style)
	}

	/// Fixed-size twin of wasm(_:) for .system(size:) call sites.
	static func wasm(size: CGFloat, weight: Font.Weight = .regular) -> Font {
		AppFont.current.font(fixedSize: size, weight: weight)
	}
}

private extension Font.TextStyle {
	/// Default point size of each style, so a named family sits
	/// at exactly the size the system style would have used.
	var wasmPointSize: CGFloat {
		switch self {
		case .largeTitle: 34
		case .title: 28
		case .title2: 22
		case .title3: 20
		case .headline, .body: 17
		case .callout: 16
		case .subheadline: 15
		case .footnote: 13
		case .caption: 12
		case .caption2: 11
		@unknown default: 17
		}
	}
}

private extension Font.Design {
	var uiDesign: UIFontDescriptor.SystemDesign {
		switch self {
		case .rounded: .rounded
		case .serif: .serif
		case .monospaced: .monospaced
		default: .default
		}
	}
}

/// Language + font environment for every root surface: the main
/// window, sheets, and the separate hosting windows (toasts,
/// install queue) that SwiftUI environment does not reach.
/// Observes both defaults keys, so changing language or font in
/// Settings flips direction and type live, everywhere.
struct WasmRootEnvironment: ViewModifier {
	@AppStorage(AppLanguage.storageKey) private var _languageRaw = AppLanguage.english.rawValue
	@AppStorage(AppFont.storageKey) private var _fontRaw = AppFont.rounded.rawValue

	private var _language: AppLanguage { AppLanguage(rawValue: _languageRaw) ?? .english }
	private var _font: AppFont { AppFont(rawValue: _fontRaw) ?? .rounded }

	func body(content: Content) -> some View {
		content
			.environment(\.locale, _language.locale)
			.environment(\.layoutDirection, _language.layoutDirection)
			.font(_font.font())
			.id(_languageRaw + "|" + _fontRaw)
			.onAppear { AppFont.applyToUIKitChrome() }
			.onChange(of: _fontRaw) { _ in AppFont.applyToUIKitChrome() }
	}
}

extension View {
	func wasmRootEnvironment() -> some View {
		modifier(WasmRootEnvironment())
	}
}
