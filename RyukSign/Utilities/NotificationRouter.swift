//
//  NotificationRouter.swift
//  RyukSign
//
//  One place for local-notification categories, thread grouping and
//  tap routing. Every notification carries a route payload in userInfo,
//  so tapping it lands on the exact thing it was about — the app, the
//  source, the Telegram channel, Certificates, or the WasmSign update
//  card — instead of just opening the app wherever it was left.
//

import Foundation
import UserNotifications

enum NotificationRouter {
	/// Organized groups: each kind gets its own category (with an Open
	/// action) and thread, so Notification Center stacks them neatly.
	enum Kind: String, CaseIterable {
		case appUpdate = "wasm.app-update"
		case sourceRelease = "wasm.source-release"
		case sourceNews = "wasm.source-news"
		case watchlist = "wasm.watchlist"
		case telegram = "wasm.telegram"
		case certificate = "wasm.certificate"
		case selfUpdate = "wasm.self-update"
		case download = "wasm.download"
		case pairing = "wasm.pairing"

		var thread: String { rawValue }
	}

	/// Where a tap should land. Stored flat in userInfo (strings only,
	/// the only thing UNNotificationContent reliably round-trips).
	enum Route {
		/// Exact app page in its source.
		case app(appID: String, appName: String, sourceID: String?)
		/// The updates list (summary notifications).
		case updates
		/// One source's app list.
		case source(sourceID: String)
		/// One Telegram channel's files.
		case telegram(chatID: Int64)
		case certificates
		/// The floating WasmSign update card.
		case selfUpdate
		case downloads
		case settings

		var payload: [String: String] {
			switch self {
			case .app(let appID, let appName, let sourceID):
				var payload = ["route": "app", "appID": appID, "appName": appName]
				if let sourceID { payload["sourceID"] = sourceID }
				return payload
			case .updates: return ["route": "updates"]
			case .source(let sourceID): return ["route": "source", "sourceID": sourceID]
			case .telegram(let chatID): return ["route": "telegram", "chatID": String(chatID)]
			case .certificates: return ["route": "certificates"]
			case .selfUpdate: return ["route": "selfUpdate"]
			case .downloads: return ["route": "downloads"]
			case .settings: return ["route": "settings"]
			}
		}

		init?(userInfo: [AnyHashable: Any]) {
			switch userInfo["route"] as? String {
			case "app":
				guard let appID = userInfo["appID"] as? String else { return nil }
				self = .app(
					appID: appID,
					appName: userInfo["appName"] as? String ?? "",
					sourceID: userInfo["sourceID"] as? String
				)
			case "updates": self = .updates
			case "source":
				guard let sourceID = userInfo["sourceID"] as? String else { return nil }
				self = .source(sourceID: sourceID)
			case "telegram":
				guard let raw = userInfo["chatID"] as? String, let chatID = Int64(raw) else { return nil }
				self = .telegram(chatID: chatID)
			case "certificates": self = .certificates
			case "selfUpdate": self = .selfUpdate
			case "downloads": self = .downloads
			case "settings": self = .settings
			default: return nil
			}
		}
	}

	static let openActionID = "wasm.open"

	/// Registers every category with a foreground Open action. Safe to
	/// call repeatedly; iOS replaces the set.
	static func registerCategories() {
		let open = UNNotificationAction(
			identifier: openActionID,
			title: .localized("Open"),
			options: [.foreground]
		)
		let categories = Kind.allCases.map {
			UNNotificationCategory(
				identifier: $0.rawValue,
				actions: [open],
				intentIdentifiers: [],
				options: [.customDismissAction]
			)
		}
		UNUserNotificationCenter.current().setNotificationCategories(Set(categories))
	}

	/// Stamps category + thread + route payload onto content before posting.
	static func configure(_ content: UNMutableNotificationContent, kind: Kind, route: Route) {
		content.categoryIdentifier = kind.rawValue
		content.threadIdentifier = kind.thread
		content.userInfo = route.payload
	}

	/// Handles a tap (default or Open action). Returns false for
	/// notifications with no route (legacy ones already delivered),
	/// letting the caller fall back to its old identifier checks.
	@MainActor
	@discardableResult
	static func handle(_ response: UNNotificationResponse) -> Bool {
		guard response.actionIdentifier == UNNotificationDefaultActionIdentifier
			|| response.actionIdentifier == openActionID
		else { return true } // Dismiss etc.: handled, go nowhere.

		let content = response.notification.request.content
		guard let route = Route(userInfo: content.userInfo) else {
			// Legacy notifications posted before routes existed: infer
			// from the category/thread/identifier so old alerts in
			// Notification Center still land somewhere sensible.
			return _handleLegacy(identifier: response.notification.request.identifier, category: content.categoryIdentifier)
		}
		open(route)
		return true
	}

	@MainActor
	static func open(_ route: Route) {
		switch route {
		case .app(let appID, let appName, let sourceID):
			AppNavigationManager.shared.navigateToApp(
				appId: appID, appName: appName, sourceIdentifier: sourceID, opensDetail: true
			)
		case .updates:
			AppRoute.updates.open()
		case .source(let sourceID):
			AppNavigationManager.shared.openSource(sourceID)
		case .telegram(let chatID):
			AppNavigationManager.shared.openTelegram(chatID: chatID)
		case .certificates:
			AppRoute.certificates.open()
		case .selfUpdate:
			Task { await SelfUpdateManager.shared.promptFromNotification() }
		case .downloads:
			AppRoute.downloads.open()
		case .settings:
			TabSelectionObserver.shared.open(.settings)
		}
	}

	@MainActor
	private static func _handleLegacy(identifier: String, category: String) -> Bool {
		if identifier.hasPrefix("certificate-") || category == Kind.certificate.rawValue {
			open(.certificates)
		} else if identifier.hasPrefix("ryuksign-update.") || category == Kind.selfUpdate.rawValue {
			open(.selfUpdate)
		} else if identifier.hasPrefix("telegram.pinned.") {
			let parts = identifier.split(separator: ".")
			if parts.count >= 3, let chatID = Int64(parts[2]) {
				open(.telegram(chatID: chatID))
			} else {
				return false
			}
		} else if identifier.hasPrefix("update.") || identifier.hasPrefix("release.")
			|| identifier.hasPrefix("watchlist.") || identifier.hasPrefix("news.") {
			open(.updates)
		} else {
			return false
		}
		return true
	}
}
