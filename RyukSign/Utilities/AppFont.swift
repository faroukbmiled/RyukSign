//
//  AppFont.swift
//  RyukSign
//
//  App-wide font choice. Rounded is the default. Design presets
//  (rounded/system/serif/monospaced) flow through SwiftUI's
//  fontDesign environment so every system text style follows;
//  named-family presets additionally set the default font for
//  text without an explicit style. Arabic presets use families
//  that ship with iOS, so nothing is bundled or downloaded.
//

import SwiftUI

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

	static var current: AppFont {
		UserDefaults.standard.string(forKey: storageKey)
			.flatMap(AppFont.init(rawValue:)) ?? .rounded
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
			.appFontDesign(_font.design)
			.font(_font.font())
			.id(_languageRaw + "|" + _fontRaw)
	}
}

extension View {
	func wasmRootEnvironment() -> some View {
		modifier(WasmRootEnvironment())
	}
}


extension View {
    @ViewBuilder
    func appFontDesign(_ design: Font.Design) -> some View {
        if #available(iOS 16.1, *) {
            self.fontDesign(design)
		} else {
            self
		}
	}
}










