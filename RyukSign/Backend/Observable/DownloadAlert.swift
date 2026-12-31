//
//  DownloadAlert.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import UserNotifications

/// System notifications about downloads, imports and signing, only sent from the background
enum DownloadAlert: String, CaseIterable {
	case finished, review, problem

	var key: String { "RyukSign.downloadAlert.\(rawValue)" }
	var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

	private var _mark: String {
		switch self {
		case .finished: "✅"
		case .review: "⚠️"
		case .problem: "❌"
		}
	}

	var title: String {
		switch self {
		case .finished: .localized("Finished")
		case .review: .localized("Needs Review")
		case .problem: .localized("Failed or Paused")
		}
	}

	var systemImage: String {
		switch self {
		case .finished: "checkmark.circle"
		case .review: "exclamationmark.shield"
		case .problem: "exclamationmark.triangle"
		}
	}

	func send(_ status: String, body: String, id: String) {
		send(title: body, body: status, id: id)
	}

	func send(title: String, body: String, id: String) {
		guard isOn else { return }
		let content = UNMutableNotificationContent()
		content.title = title
		content.body = body
		content.sound = .default
		content.interruptionLevel = .timeSensitive
		NotificationRouter.configure(content, kind: .download, route: .downloads)

		UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
	}

	static func reportSigning(signed: [String] = [], failed: [String] = [], held: [String] = []) {
		guard DownloadManager.shared.isAppInBackground else { return }
		let (alert, status, names): (Self, String, [String]) = if !held.isEmpty {
			(.review, .localized("Needs Review"), held)
		} else if !failed.isEmpty {
			(.problem, .localized("Signing failed"), failed)
		} else {
			(.finished, .localized("Signed"), signed)
		}
		guard !names.isEmpty else { return }
		alert.send(title: names.count == 1 ? names[0] : "WasmSign", body: names.count == 1 ? status : "\(status): \(names.joined(separator: ", "))", id: "signing_\(alert.rawValue)")
	}
}
