//
//  HeldApps.swift
//  RyukSign
//
//  Created by Ryuk
//

import Combine
import CoreData
import UIKit
import NimbleExtensions

/// Auto signed apps the escape scan stopped, they wait here for the user
@MainActor
final class HeldApps: ObservableObject {
	static let shared = HeldApps()

	struct Item: Codable, Identifiable, Equatable {
		/// The app's library uuid
		let id: String
		let installs: Bool
	}

	private static let _key = "RyukSign.heldApps"

	@Published private(set) var items: [Item] {
		didSet { UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: Self._key) }
	}
	@Published private(set) var signing: Set<Item.ID> = []
	@Published var isPresented = false

	private var _reports: [Item.ID: EscapeReport] = [:]
	private var _hasNew: Bool
	private var _cancellables = Set<AnyCancellable>()

	var pending: [Item] { items.filter { !signing.contains($0.id) } }
	var names: [String] { items.compactMap { Storage.shared.app(withUuid: $0.id)?.name } }

	private init() {
		let saved = UserDefaults.standard.data(forKey: Self._key).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
		items = saved
		_hasNew = !saved.isEmpty

		let center = NotificationCenter.default
		center.publisher(for: UIApplication.didBecomeActiveNotification).map { _ in }
			.merge(with: $items.map { _ in }, InstallQueue.shared.$isSheetPresented.map { _ in }, DownloadManager.shared.$downloads.map { _ in })
			.debounce(for: .milliseconds(600), scheduler: RunLoop.main)
			.sink { [weak self] in self?._presentIfReady() }
			.store(in: &_cancellables)

		center.publisher(for: .NSManagedObjectContextDidSave, object: Storage.shared.context)
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?._removeDeleted() }
			.store(in: &_cancellables)
		_removeDeleted()
	}

	func add(_ app: AppInfoPresentable, report: EscapeReport, installs: Bool) {
		guard let id = app.uuid else { return }
		_reports[id] = report
		_hasNew = true
		items = items.filter { $0.id != id } + [Item(id: id, installs: installs)]
		DownloadAlert.reportSigning(held: names)
	}

	func remove(_ id: Item.ID?) {
		guard let id, items.contains(where: { $0.id == id }) else { return }
		_reports[id] = nil
		items.removeAll { $0.id == id }
	}

	/// Scans again when the report is from before a restart
	func scanModel(for item: Item, app: AppInfoPresentable) -> EscapeScanModel {
		_reports[item.id].map(EscapeScanModel.init(report:)) ?? EscapeScanPresenter.model(for: app, options: Options.batchBase.resolved(for: app))
	}

	func sign(_ item: Item) {
		guard let app = Storage.shared.app(withUuid: item.id), signing.insert(item.id).inserted else { return }
		let name = app.name ?? String.localized("Unknown")

		Task {
			let result = await AutoSignManager.shared.sign(app, installs: item.installs, skipsEscapeScan: true)
			signing.remove(item.id)

			switch result {
			case .success(let signed):
				DownloadHistory.shared.markSigned(item.id, as: signed.uuid)
				DownloadAlert.reportSigning(signed: [name])
				Toast.success(String.localized("Signed successfully"), systemImage: "checkmark.seal.fill")
			case .failure(let error):
				DownloadAlert.reportSigning(failed: [name])
				Toast.error(error.localizedDescription, duration: .sticky)
			}
		}
	}

	private func _presentIfReady() {
		guard
			_hasNew, !pending.isEmpty,
			UIApplication.shared.applicationState == .active,
			DownloadManager.shared.downloads.allSatisfy(\.isPaused),
			!InstallQueue.shared.isSheetPresented,
			let top = UIApplication.topViewController(), top.presentingViewController == nil
		else { return }
		_hasNew = false
		isPresented = true
	}

	private func _removeDeleted() {
		guard !items.isEmpty else { return }
		let library = Storage.shared.libraryUUIDs
		items.filter { !library.contains($0.id) }.forEach { remove($0.id) }
	}
}
