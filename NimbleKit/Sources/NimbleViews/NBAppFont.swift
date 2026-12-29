//
//  NBAppFont.swift
//  NimbleViews
//
//  Mirrors the app's font choice (AppFont in the main target,
//  stored under "wasm.appFont") so section headers and other
//  NimbleViews text follow the same font as the rest of the
//  app, named families included. Keep the raw values in sync
//  with AppFont.
//

import SwiftUI

extension Font {
	static func nbWasm(_ style: Font.TextStyle) -> Font {
		switch UserDefaults.standard.string(forKey: "wasm.appFont") {
		case "system": .system(style, design: .default)
		case "serif": .system(style, design: .serif)
		case "monospaced": .system(style, design: .monospaced)
		case "SFArabic": _nbCustom("SF Arabic", style)
		case "GeezaPro": _nbCustom("Geeza Pro", style)
		case "Damascus": _nbCustom("Damascus", style)
		case "Baghdad": _nbCustom("Baghdad", style)
		case "AlNile": _nbCustom("Al Nile", style)
		case "AvenirNext": _nbCustom("Avenir Next", style)
		case "Futura": _nbCustom("Futura", style)
		case "Georgia": _nbCustom("Georgia", style)
		case "Palatino": _nbCustom("Palatino", style)
		case "GillSans": _nbCustom("Gill Sans", style)
		default: .system(style, design: .rounded)
		}
	}

	static func nbWasm(size: CGFloat, weight: Font.Weight = .regular) -> Font {
		switch UserDefaults.standard.string(forKey: "wasm.appFont") {
		case "system": .system(size: size, weight: weight, design: .default)
		case "serif": .system(size: size, weight: weight, design: .serif)
		case "monospaced": .system(size: size, weight: weight, design: .monospaced)
		case "SFArabic": .custom("SF Arabic", fixedSize: size).weight(weight)
		case "GeezaPro": .custom("Geeza Pro", fixedSize: size).weight(weight)
		case "Damascus": .custom("Damascus", fixedSize: size).weight(weight)
		case "Baghdad": .custom("Baghdad", fixedSize: size).weight(weight)
		case "AlNile": .custom("Al Nile", fixedSize: size).weight(weight)
		case "AvenirNext": .custom("Avenir Next", fixedSize: size).weight(weight)
		case "Futura": .custom("Futura", fixedSize: size).weight(weight)
		case "Georgia": .custom("Georgia", fixedSize: size).weight(weight)
		case "Palatino": .custom("Palatino", fixedSize: size).weight(weight)
		case "GillSans": .custom("Gill Sans", fixedSize: size).weight(weight)
		default: .system(size: size, weight: weight, design: .rounded)
		}
	}

	private static func _nbCustom(_ family: String, _ style: Font.TextStyle) -> Font {
		let size: CGFloat = switch style {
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
		let base = Font.custom(family, size: size, relativeTo: style)
		return style == .headline ? base.weight(.semibold) : base
	}
}
