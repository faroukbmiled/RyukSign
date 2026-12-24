//
//  Color+userTint.swift
//  RyukSign
//
//  Created by Ryuk on 24.08.2026.
//

import SwiftUI
import AltSourceKit

extension Color {
	static let defaultUserTintHex = "#B496DC"

	static var userTint: Color {
		Color(hex: UserDefaults.standard.string(forKey: "Feather.userTintColor") ?? defaultUserTintHex)
	}

	/// Darker sibling of the user's tint for secondary states.
	static var userTintDeep: Color { userTint.deepened }

	var deepened: Color { Color(uiColor: UIColor(self).darkened()) }

	/// Whether white text reads better on it than black
	var isDark: Bool {
		var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
		guard UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: nil) else { return true }
		return 0.299 * red + 0.587 * green + 0.114 * blue < 0.62
	}
}

private extension UIColor {
	func darkened() -> UIColor {
		var hue: CGFloat = 0
		var saturation: CGFloat = 0
		var brightness: CGFloat = 0
		var alpha: CGFloat = 0

		guard getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else { return self }

		return UIColor(
			hue: hue,
			saturation: min(saturation * 1.1, 1),
			// Floor keeps a near-black tint from vanishing into a dark background.
			brightness: min(max(brightness * 0.62, 0.32), 0.78),
			alpha: alpha
		)
	}
}
