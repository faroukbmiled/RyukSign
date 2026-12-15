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
		case .info: .accentColor
		case .error: .red
		case .undo: .red
		}
	}

	var enabledKey: String { "RyukSign.toast.show.\(rawValue)" }
}

enum ToastStyle: String, CaseIterable {
	case glass, solid, minimal

	var title: String {
		switch self {
		case .glass: .localized("Glass")
		case .solid: .localized("Solid")
		case .minimal: .localized("Minimal")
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
	static let styleKey = "RyukSign.toast.style"
	static let positionKey = "RyukSign.toast.position"
	static let paceKey = "RyukSign.toast.pace"
	static let stackingKey = "RyukSign.toast.stacking"
	static let timerBarKey = "RyukSign.toast.timerBar"
	static let hapticsKey = "RyukSign.toast.haptics"

	private static var _defaults: UserDefaults { .standard }

	static func isEnabled(_ kind: ToastKind) -> Bool {
		_defaults.object(forKey: kind.enabledKey) as? Bool ?? true
	}

	static var style: ToastStyle { _value(styleKey) ?? .glass }
	static var position: ToastPosition { _value(positionKey) ?? .top }
	static var pace: ToastPace { _value(paceKey) ?? .normal }
	static var stacking: ToastStacking { _value(stackingKey) ?? .queue }
	static var showsCountdown: Bool { _defaults.bool(forKey: timerBarKey) }
	static var hapticsEnabled: Bool { _defaults.object(forKey: hapticsKey) as? Bool ?? true }

	private static func _value<T: RawRepresentable>(_ key: String) -> T? where T.RawValue == String {
		_defaults.string(forKey: key).flatMap(T.init(rawValue:))
	}
}
