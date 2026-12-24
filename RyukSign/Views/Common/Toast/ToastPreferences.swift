//
//  ToastPreferences.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

enum ToastKind: String, CaseIterable, Codable {
	case success, info, error, undo

	var title: String {
		switch self {
		case .success: .localized("Success")
		case .info: .localized("Info")
		case .error: .localized("Errors")
		case .undo: .localized("Undo")
		}
	}

	var systemImage: String {
		switch self {
		case .success: "checkmark.circle.fill"
		case .info: "info.circle.fill"
		case .error: "exclamationmark.triangle.fill"
		case .undo: "trash.fill"
		}
	}

	var tint: Color {
		switch self {
		case .success: .green
		case .info: .userTint
		case .error: .red
		case .undo: .red
		}
	}

	var enabledKey: String { "RyukSign.toast.show.\(rawValue)" }
}

enum ToastColor: String, CaseIterable {
	case system, dark, light, tint, status, custom

	static let defaultCustomHex = "#5E5CE6"

	var title: String {
		switch self {
		case .system: .localized("System")
		case .dark: .localized("Dark")
		case .light: .localized("Light")
		case .tint: .localized("App Color")
		case .status: .localized("Match Status")
		case .custom: .localized("Custom")
		}
	}

	func surface(for kind: ToastKind, custom: String) -> Color {
		switch self {
		case .system: Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? Self._dark : .white })
		case .dark: Color(uiColor: Self._dark)
		case .light: .white
		case .tint: .userTintDeep
		case .status: kind.tint.deepened
		case .custom: Color(hex: custom)
		}
	}

	/// The icon's own color can disappear on these
	var invertsIcon: Bool { self == .status || self == .custom }

	private static let _dark = UIColor(red: 0.173, green: 0.173, blue: 0.18, alpha: 1)
}

/// Raw values predate the size setting
enum ToastSize: String, CaseIterable {
	case regular = "solid"
	case compact = "minimal"

	var title: String {
		switch self {
		case .regular: .localized("Regular")
		case .compact: .localized("Compact")
		}
	}
}

enum ToastShape: String, CaseIterable {
	case pill, rounded

	var title: String {
		switch self {
		case .pill: .localized("Pill")
		case .rounded: .localized("Rounded")
		}
	}
}

enum ToastPosition: String, CaseIterable {
	case top, bottom

	var title: String {
		switch self {
		case .top: .localized("Top")
		case .bottom: .localized("Bottom")
		}
	}
}

enum ToastPace: String, CaseIterable {
	case quick, normal, relaxed

	var title: String {
		switch self {
		case .quick: .localized("Quick")
		case .normal: .localized("Normal")
		case .relaxed: .localized("Relaxed")
		}
	}

	var scale: Double {
		switch self {
		case .quick: 0.6
		case .normal: 1
		case .relaxed: 1.6
		}
	}
}

enum ToastStacking: String, CaseIterable {
	case queue, replace

	var title: String {
		switch self {
		case .queue: .localized("Queue")
		case .replace: .localized("Replace")
		}
	}
}

enum ToastPreferences {
	static let sizeKey = "RyukSign.toast.style"
	static let colorKey = "RyukSign.toast.color"
	static let customColorKey = "RyukSign.toast.customColor"
	static let shapeKey = "RyukSign.toast.shape"
	static let iconKey = "RyukSign.toast.icon"
	static let positionKey = "RyukSign.toast.position"
	static let paceKey = "RyukSign.toast.pace"
	static let stackingKey = "RyukSign.toast.stacking"
	static let timerBarKey = "RyukSign.toast.timerBar"
	static let hapticsKey = "RyukSign.toast.haptics"

	private static var _defaults: UserDefaults { .standard }

	static func isEnabled(_ kind: ToastKind) -> Bool {
		_defaults.object(forKey: kind.enabledKey) as? Bool ?? true
	}

	static var size: ToastSize { _value(sizeKey) ?? .regular }
	static var color: ToastColor { _value(colorKey) ?? .system }
	static var customColor: String { _defaults.string(forKey: customColorKey) ?? ToastColor.defaultCustomHex }
	static var shape: ToastShape { _value(shapeKey) ?? .pill }
	static var showsIcon: Bool { _defaults.object(forKey: iconKey) as? Bool ?? true }
	static var position: ToastPosition { _value(positionKey) ?? .top }
	static var pace: ToastPace { _value(paceKey) ?? .normal }
	static var stacking: ToastStacking { _value(stackingKey) ?? .queue }
	static var showsCountdown: Bool { _defaults.bool(forKey: timerBarKey) }
	static var hapticsEnabled: Bool { _defaults.object(forKey: hapticsKey) as? Bool ?? true }

	static func reset() {
		let keys = [sizeKey, colorKey, customColorKey, shapeKey, iconKey, positionKey, paceKey, stackingKey, timerBarKey, hapticsKey]
		(keys + ToastKind.allCases.map(\.enabledKey)).forEach(_defaults.removeObject)
	}

	private static func _value<T: RawRepresentable>(_ key: String) -> T? where T.RawValue == String {
		_defaults.string(forKey: key).flatMap(T.init(rawValue:))
	}
}
