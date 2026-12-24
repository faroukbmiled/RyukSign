//
//  UIUserInterfaceStyle+cases.swift
//  RyukSign
//
//  Created by samara on 14.06.2025.
//

import UIKit

extension UIUserInterfaceStyle: @retroactive CaseIterable {
	public static var allCases: [UIUserInterfaceStyle] {
		[.unspecified, .dark, .light]
	}
	
	var label: String {
		switch self {
		case .unspecified: .localized("Default")
		case .dark: .localized("Dark")
		case .light: .localized("Light")
		@unknown default: .localized("Unknown")
		}
	}
}

extension UIUserInterfaceStyle {
	static var saved: UIUserInterfaceStyle {
		UIUserInterfaceStyle(rawValue: UserDefaults.standard.integer(forKey: "Feather.userInterfaceStyle")) ?? .unspecified
	}

	// Toasts and the install queue live in their own windows, so every window has to follow
	func apply() {
		for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
			scene.windows.forEach { $0.overrideUserInterfaceStyle = self }
		}
	}
}
