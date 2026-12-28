//
//  CertificateReminders.swift
//  RyukSign
//
//  Certificate alerts are revocation-only: no expiry reminders are
//  scheduled any more, and reschedule() just clears any stale ones
//  left pending by older versions. The toggle gates the revocation
//  alert posted by UpdateNotifications.
//

import Foundation
import UserNotifications

enum CertificateReminders {
	static let enabledKey = "RyukSign.certificateExpiryReminders"
	private static let _prefix = "certificate-expiry."

	private static var _pending: DispatchWorkItem?
	private static var _queue: Task<Void, Never>?


	static var isEnabled: Bool {
		UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
	}

	static func reschedule() {
		DispatchQueue.main.async {
			_pending?.cancel()
			let work = DispatchWorkItem { _apply() }
			_pending = work
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
		}
	}

	private static func _apply() {
		_queue = Task.detached(priority: .utility) { [previous = _queue] in
			await previous?.value
			let center = UNUserNotificationCenter.current()
			let stale = await center.pendingNotificationRequests()
				.map(\.identifier).filter { $0.hasPrefix(_prefix) }
			center.removePendingNotificationRequests(withIdentifiers: stale)
		}
	}
}
