//
//  CertificateReminders.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import UserNotifications

enum CertificateReminders {
	static let enabledKey = "RyukSign.certificateExpiryReminders"
	private static let _prefix = "certificate-expiry."
	private static let _warningLead: TimeInterval = 3 * 24 * 60 * 60
	private static let _limit = 40

	private static var _pending: DispatchWorkItem?
	private static var _queue: Task<Void, Never>?

	private struct _Entry {
		let uuid: String
		let nickname: String?
		let provision: URL?
		let expiration: Date
	}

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
		let entries: [_Entry] = isEnabled ? Storage.shared.getAllCertificates().compactMap { cert in
			guard let uuid = cert.uuid, let expiration = cert.expiration, !cert.revoked, expiration > .now else { return nil }
			return _Entry(uuid: uuid, nickname: cert.nickname, provision: Storage.shared.getFile(.provision, from: cert), expiration: expiration)
		} : []

		// Chained so an older pass can never re-add reminders a newer pass just removed.
		_queue = Task.detached(priority: .utility) { [previous = _queue] in
			await previous?.value
			await _schedule(entries)
		}
	}

	private static func _schedule(_ entries: [_Entry]) async {
		let center = UNUserNotificationCenter.current()
		let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(_prefix) }
		center.removePendingNotificationRequests(withIdentifiers: stale)

		guard
			!entries.isEmpty,
			(try? await center.requestAuthorization(options: [.alert, .sound])) == true
		else {
			return
		}

		var requests: [(Date, UNNotificationRequest)] = []
		for entry in entries {
			let name = entry.nickname ?? entry.provision.flatMap { CertificateReader($0).decoded?.Name } ?? .localized("Your certificate")
			let warning = entry.expiration.addingTimeInterval(-_warningLead)

			let earlyWarning = entry.expiration.addingTimeInterval(-7 * 24 * 60 * 60)
			if earlyWarning > .now {
				requests.append((earlyWarning, _request(
					id: entry.uuid + ".week",
					title: .localized("Certificate Expiring Soon"),
					body: .localized("%@ expires in 7 days.", arguments: name),
					date: earlyWarning
				)))
			}
			if warning > .now {
				requests.append((warning, _request(
					id: entry.uuid + ".soon",
					title: .localized("Certificate Expiring Soon"),
					body: .localized("%@ expires in 3 days.", arguments: name),
					date: warning
				)))
			}
			requests.append((entry.expiration, _request(
				id: entry.uuid + ".expired",
				title: .localized("Certificate Expired"),
				body: .localized("%@ has expired. Import a new certificate to keep signing.", arguments: name),
				date: entry.expiration
			)))
		}

		// iOS caps pending notifications at 64.
		for (_, request) in requests.sorted(by: { $0.0 < $1.0 }).prefix(_limit) {
			try? await center.add(request)
		}
	}

	private static func _request(id: String, title: String, body: String, date: Date) -> UNNotificationRequest {
		let content = UNMutableNotificationContent()
		content.title = title
		content.body = body
		content.sound = .default
		NotificationRouter.configure(content, kind: .certificate, route: .certificates)

		let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
		return UNNotificationRequest(
			identifier: _prefix + id,
			content: content,
			trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
		)
	}
}
