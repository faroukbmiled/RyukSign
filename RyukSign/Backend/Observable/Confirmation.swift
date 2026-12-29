//
//  Confirmation.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleExtensions

/// Every question the app asks before acting, each case gets a switch in settings
enum Confirmation: String, CaseIterable, Identifiable {
	case deleteApps, offloadApps, signApps, installApps
	case deleteSources, deleteSourceGroups, clearFavorites
	case deleteTweaks, deleteTweakFolders
	case deleteFiles, deleteCertificates, cancelDownloads, clearHistory, freeUpSpace

	struct Choice {
		let title: String
		var style: UIAlertAction.Style = .destructive
		let action: () -> Void
	}

	enum Area: CaseIterable {
		case library, sources, tweaks, data

		var title: String {
			switch self {
			case .library: .localized("Library")
			case .sources: .localized("Sources")
			case .tweaks: .localized("Tweaks")
			case .data: .localized("Data")
			}
		}
	}

	static let singleKey = "RyukSign.confirms.single"

	var id: String { rawValue }
	var key: String { "RyukSign.confirms.\(rawValue)" }

	var area: Area {
		switch self {
		case .deleteApps, .offloadApps, .signApps, .installApps: .library
		case .deleteSources, .deleteSourceGroups, .clearFavorites: .sources
		case .deleteTweaks, .deleteTweakFolders: .tweaks
		case .deleteFiles, .deleteCertificates, .cancelDownloads, .clearHistory, .freeUpSpace: .data
		}
	}

	var title: String {
		switch self {
		case .deleteApps: .localized("Delete Apps")
		case .offloadApps: .localized("Offload Apps")
		case .signApps: .localized("Sign Selected Apps")
		case .installApps: .localized("Install Selected Apps")
		case .deleteSources: .localized("Delete Repositories")
		case .deleteSourceGroups: .localized("Delete Groups")
		case .clearFavorites: .localized("Clear Favorites")
		case .deleteTweaks: .localized("Delete Tweaks")
		case .deleteTweakFolders: .localized("Delete Folders")
		case .deleteFiles: .localized("Delete Files")
		case .deleteCertificates: .localized("Delete Certificates")
		case .cancelDownloads: .localized("Cancel Downloads")
		case .clearHistory: .localized("Clear History and Logs")
		case .freeUpSpace: .localized("Free Up Space")
		}
	}

	var systemImage: String {
		switch self {
		case .deleteApps, .deleteTweaks, .deleteFiles: "trash"
		case .offloadApps: MenuAction.offloadApp.systemImage
		case .signApps: "signature"
		case .installApps: "square.and.arrow.down"
		case .deleteSources: TabEnum.sources.icon
		case .deleteSourceGroups: "rectangle.stack"
		case .clearFavorites: "star.slash"
		case .deleteTweakFolders: "folder"
		case .deleteCertificates: "checkmark.seal"
		case .cancelDownloads: "xmark.circle"
		case .clearHistory: "clock"
		case .freeUpSpace: "internaldrive"
		}
	}

	private var _isFinal: Bool {
		switch self {
		case .deleteCertificates, .clearFavorites, .clearHistory, .freeUpSpace: true
		default: false
		}
	}

	func isAsked(forOne: Bool = false) -> Bool {
		let defaults = UserDefaults.standard
		return defaults.object(forKey: key) as? Bool ?? true && (!forOne || defaults.bool(forKey: Self.singleKey))
	}

	/// A destructive swipe hides its row before the question is answered
	func swipeRole(forOne: Bool = false) -> ButtonRole? { isAsked(forOne: forOne) ? nil : .destructive }

	/// The last choice is what the button does when the question is off
	func ask(_ title: String, message: String = "", forOne: Bool = false, choices: [Choice]) {
		guard isAsked(forOne: forOne) else { return choices.last?.action() ?? () }
		Presentation.afterDismiss { Self.present(title, message: message, isFinal: _isFinal, choices: choices) }
	}

	func ask(
		_ title: String,
		message: String = "",
		button: String = .localized("Delete"),
		style: UIAlertAction.Style = .destructive,
		forOne: Bool = false,
		then action: @escaping () -> Void
	) {
		ask(title, message: message, forOne: forOne, choices: [Choice(title: button, style: style, action: action)])
	}

	static func present(_ title: String, message: String = "", isFinal: Bool = true, choices: [Choice]) {
		let lines = [message, isFinal ? String.localized("This can't be undone.") : ""].filter { !$0.isEmpty }
		UIAlertController.showAlertWithCancel(
			title: title,
			message: lines.isEmpty ? nil : lines.joined(separator: "\n"),
			style: UIDevice.current.userInterfaceIdiom == .pad ? .alert : .actionSheet,
			actions: choices.map { choice in UIAlertAction(title: choice.title, style: choice.style) { _ in choice.action() } }
		)
	}
}

// MARK: - Library
@MainActor
extension Confirmation {
	static func delete(_ apps: [AppInfoPresentable], isBulk: Bool = false, then finish: @escaping () -> Void = {}) {
		guard !apps.isEmpty else { return }
		let offloadable = apps.filter { !AppOffload.shared.contains($0) }
		var message = ""
		var choices = [Choice(title: .localized("Delete")) {
			finish()
			Storage.shared.trashApps(apps)
		}]
		if !offloadable.isEmpty {
			message = .localized("Offloading only removes the files and keeps your Library as it is.")
			if !offloadable.allSatisfy(AppOffload.shared.canDownload) {
				message += " " + .localized("Apps without a download link would have to be imported again.")
			}
			choices.insert(Choice(title: .localized("Offload"), style: .default) {
				finish()
				AppOffload.shared.offload(offloadable)
			}, at: 0)
		}

		deleteApps.ask(
			_title(apps, one: "Delete %@?", many: "Delete %lld Apps?"),
			message: message,
			forOne: !isBulk,
			choices: choices
		)
	}

	static func offload(_ app: AppInfoPresentable) {
		let canDownload = AppOffload.shared.canDownload(app)
		offloadApps.ask(
			_title([app], one: "Offload %@?", many: ""),
			message: canDownload
				? String.localized("Its files are removed. You can download it again from your Library.")
				: String.localized("Its files are removed and there's no download link, so you'd have to import it again."),
			button: .localized("Offload"),
			style: canDownload ? .default : .destructive
		) {
			AppOffload.shared.offload([app])
		}
	}

	static func start(_ mode: BatchJobRunner.Mode, _ apps: [AppInfoPresentable], then action: @escaping () -> Void) {
		switch mode {
		case .sign:
			signApps.ask(_title(apps, one: "Sign %@?", many: "Sign %lld Apps?"), button: .localized("Sign"), style: .default, then: action)
		case .signAndInstall:
			signApps.ask(_title(apps, one: "Sign and Install %@?", many: "Sign and Install %lld Apps?"), button: .localized("Sign & Install"), style: .default, then: action)
		case .install:
			installApps.ask(_title(apps, one: "Install %@?", many: "Install %lld Apps?"), button: .localized("Install"), style: .default, then: action)
		}
	}

	private static func _title(_ apps: [AppInfoPresentable], one: String, many: String) -> String {
		apps.count == 1
			? String.localized(one, arguments: apps[0].name ?? String.localized("Unknown"))
			: String.localized(many, arguments: apps.count)
	}
}

// MARK: - Sources and tweaks
extension Confirmation {
	static func delete(_ sources: [AltSource], isBulk: Bool = false, then finish: @escaping () -> Void = {}) {
		deleteSources.ask(
			sources.count == 1
				? String.localized("Delete %@?", arguments: sources[0].name ?? String.localized("Unknown"))
				: String.localized("Delete %lld Repositories?", arguments: sources.count),
			forOne: !isBulk
		) {
			finish()
			Storage.shared.trashSources(sources)
		}
	}

	@MainActor
	static func delete(_ tweaks: Set<UUID>, isBulk: Bool = false, then finish: @escaping () -> Void = {}) {
		let manager = TweakManager.shared
		let name = tweaks.count == 1 ? manager.tweaks.first { tweaks.contains($0.id) }?.name : nil
		deleteTweaks.ask(
			name.map { .localized("Delete %@?", arguments: $0) } ?? String.localized("Delete %lld Tweaks?", arguments: tweaks.count),
			forOne: !isBulk
		) {
			finish()
			manager.trashTweaks(tweaks)
		}
	}

	@MainActor
	static func delete(_ folder: TweakFolder, then finish: @escaping () -> Void = {}) {
		deleteTweakFolders.ask(
			String.localized("Delete %@?", arguments: folder.name),
			message: .localized("Its tweaks stay in your library.")
		) {
			TweakManager.shared.deleteFolder(folder.id)
			finish()
		}
	}

	static func delete(_ group: SourceGroup) {
		deleteSourceGroups.ask(String.localized("Delete %@?", arguments: group.name), message: .localized("Its repositories stay.")) {
			SourceCollections.shared.delete(group)
		}
	}
}
