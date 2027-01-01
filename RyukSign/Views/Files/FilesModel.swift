//
//  FilesModel.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import Combine
import NimbleExtensions

struct FileRoute: Identifiable {
	enum Kind { case plist, text, hex, info, assets }

	let kind: Kind
	let url: URL
	var id: String { "\(kind)\(url.path)" }
}

struct FileBusy: Equatable {
	let message: String
	var progress: Double?
}

struct FileSelection: Identifiable {
	let id = UUID()
	let entries: [StorageEntry]
}

struct FilePrompt: Identifiable {
	enum Kind { case rename(StorageEntry), newFolder, newTextFile, archivePassword(StorageEntry), certificatePassword(p12: URL, provision: URL) }

	let id = UUID()
	let kind: Kind
	var text = ""
}

struct FileSearch {
	static let limit = 300

	let query: String
	var levels: [[StorageEntry]] = []
	var isRunning = true

	var count: Int { levels.reduce(0) { $0 + $1.count } }
}

@MainActor
final class FilesModel: ObservableObject {
	static let sortKey = "RyukSign.filesSort"

	let directory: URL
	let isRoot: Bool

	@Published private(set) var entries: [StorageEntry]?
	@Published private(set) var listed: [StorageEntry] = []
	@Published var busy: FileBusy?
	@Published var route: FileRoute?
	@Published var transfer: FileTransfer?
	@Published var compression: FileSelection?
	@Published var prompt: FilePrompt?
	@Published var revealed: StorageEntry?
	@Published private(set) var search: FileSearch?

	private let _manager = StorageManager.shared
	private var _walk: Task<Void, Never>?
	private var _query = ""
	private var _changes: AnyCancellable?

	init(directory: URL = .documentsDirectory) {
		self.directory = directory
		self.isRoot = directory.standardizedFileURL == URL.documentsDirectory.standardizedFileURL
		_changes = _manager.$entries
			.map { $0[.directory(directory)] }
			.removeDuplicates()
			.sink { [weak self] in self?._show($0) }
	}

	var location: StorageLocation { .directory(directory) }
	var canAddFiles: Bool { StorageManager.canHoldFiles(directory) }

	func reload() async {
		if let search { _find(search.query, quietly: !search.isRunning) }
		await _manager.refreshEntries(at: location)
	}

	// MARK: Listing

	func sort() {
		_show(entries)
		search?.levels = search?.levels.map(_sorted) ?? []
	}

	private func _show(_ new: [StorageEntry]?) {
		let sorted = new.map(_sorted)
		if entries != sorted { entries = sorted }
		let visible = (sorted ?? []).filter { _query.isEmpty || $0.name.localizedCaseInsensitiveContains(_query) }
		if listed != visible { listed = visible }
	}

	private func _sorted(_ entries: [StorageEntry]) -> [StorageEntry] {
		let option = UserDefaults.standard.string(forKey: Self.sortKey).flatMap(ItemSortOption.init) ?? .nameAZ
		let sorted = entries.sorted(by: option.comparator())
		return sorted.filter(\.isDirectory) + sorted.filter { !$0.isDirectory }
	}

	// MARK: Searching

	func find(_ query: String) {
		_query = query
		_show(entries)
		_walk?.cancel()
		search = query.isEmpty ? nil : FileSearch(query: query)
		if !query.isEmpty { _find(query) }
	}

	func reveal(_ entry: StorageEntry) {
		Presentation.afterDismiss { self.revealed = entry }
	}

	private func _find(_ query: String, quietly: Bool = false) {
		_walk?.cancel()
		_walk = Task {
			if !quietly { try? await Task.sleep(nanoseconds: 250_000_000) }
			guard !Task.isCancelled else { return }

			var found = FileSearch(query: query)
			for await level in _manager.search(query, below: directory, limit: FileSearch.limit) {
				guard !Task.isCancelled else { return }
				found.levels.append(_sorted(level))
				if !quietly { search = found }
			}
			guard !Task.isCancelled else { return }
			found.isRunning = false
			search = found
		}
	}

	// MARK: Opening

	func defaultAction(for entry: StorageEntry) -> (() -> Void)? {
		if entry.isPropertyList, !entry.isProtected { return { self.route = FileRoute(kind: .plist, url: entry.url) } }
		if entry.isEditableText, !entry.isProtected { return { self.route = FileRoute(kind: .text, url: entry.url) } }
		if FileQuickLook.canPreview(entry.url) { return { FileQuickLook.present(entry.url) } }
		return nil
	}

	func open(_ kind: FileRoute.Kind, _ entry: StorageEntry) {
		Presentation.afterDismiss { self.route = FileRoute(kind: kind, url: entry.url) }
	}

	// MARK: Archives

	func extract(_ entry: StorageEntry, password: String? = nil) {
		if password == nil, entry.isExtractable, ZipListing.isEncrypted(entry.url) {
			_ask(.archivePassword(entry))
			return
		}
		_run(.localized("Extracting…")) { progress in
			let url = try await FileOperations.extract(entry.url, into: self._output(for: [entry.url]), password: password, progress: progress)
			return .localized("Extracted to %@", arguments: url.lastPathComponent)
		}
	}

	func package(_ entry: StorageEntry) {
		_run(.localized("Packaging…")) { _ in
			let url = try await FileOperations.packageIPA(appDirectory: entry.url, into: self._output(for: [entry.url]))
			return .localized("Created %@", arguments: url.lastPathComponent)
		}
	}

	func compress(_ entries: [StorageEntry]) {
		Presentation.afterDismiss { self.compression = FileSelection(entries: entries) }
	}

	func compress(_ request: FileCompression) {
		_run(.localized("Compressing…")) { progress in
			let url = try await FileOperations.compress(request, into: self._output(for: request.urls), progress: progress)
			return .localized("Created %@", arguments: url.lastPathComponent)
		}
	}

	// MARK: Imports

	func importToLibrary(_ entry: StorageEntry) {
		DownloadManager.shared.startArchive(from: entry.url, appName: entry.name)
		Toast.info(.localized("Importing %@", arguments: entry.name), systemImage: "square.and.arrow.down")
	}

	func addToTweaks(_ entry: StorageEntry) {
		let name = entry.url.deletingPathExtension().lastPathComponent
		if TweakManager.shared.addTweak(name: name, from: entry.url) != nil {
			Toast.success(.localized("Added to Tweak Manager"), systemImage: "wrench.and.screwdriver.fill")
		} else {
			Toast.error(.localized("Couldn't import tweak"))
		}
	}

	func importCertificate(_ entry: StorageEntry) {
		let isKey = entry.fileExtension == "p12"
		let pair: (URL) -> Void = { other in
			self._ask(.certificatePassword(p12: isKey ? entry.url : other, provision: isKey ? other : entry.url))
		}

		let wanted = isKey ? "mobileprovision" : "p12"
		let siblings = (try? FileManager.default.contentsOfDirectory(at: entry.url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
		let matches = siblings.filter { $0.pathExtension.lowercased() == wanted }
		if matches.count == 1 {
			pair(matches[0])
		} else {
			DocumentPicker.open([isKey ? .mobileProvision : .p12]) { urls in
				urls.first.map(pair)
			}
		}
	}

	func importFiles() {
		DocumentPicker.open([.item], multiple: true) { urls in
			self._run(.localized("Working…")) { _ in
				try await FileOperations.copyIn(urls, to: self.directory)
				return nil
			}
		}
	}

	// MARK: Organizing

	func rename(_ entry: StorageEntry) { _ask(.rename(entry), text: entry.name) }
	func newFolder() { _ask(.newFolder, text: .localized("New Folder")) }
	func newTextFile() { _ask(.newTextFile) }

	func duplicate(_ entry: StorageEntry) {
		_run(.localized("Working…")) { _ in
			try await FileOperations.duplicate(entry.url)
			return nil
		}
	}

	func startTransfer(_ entries: [StorageEntry], copying: Bool) {
		Presentation.afterDismiss { self.transfer = FileTransfer(urls: entries.map(\.url), copying: copying) }
	}

	func finish(_ transfer: FileTransfer, to destination: URL) {
		_run(.localized("Working…")) { _ in
			try await FileOperations.transfer(transfer.urls, to: destination, copying: transfer.copying)
			return nil
		}
	}

	func share(_ entries: [StorageEntry]) {
		_run(.localized("Compressing…")) { _ in
			let urls = await Task.detached(priority: .userInitiated) { entries.compactMap { FileExporter.shareableURL(for: $0.url) } }.value
			guard !urls.isEmpty else { throw FileOperationError.cantShare }
			Presentation.afterDismiss { UIActivityViewController.show(activityItems: urls) }
			return nil
		}
	}

	func delete(_ entries: [StorageEntry], completion: @escaping () -> Void = {}) {
		let deletable = entries.filter { !$0.isProtected }
		guard !deletable.isEmpty else { return }

		Confirmation.deleteFiles.ask(
			.localized("Delete %lld", arguments: deletable.count),
			message: deletable.allSatisfy(\.isMeasured) ? deletable.reduce(0) { $0 + $1.size }.formattedFileSize : ""
		) {
			let trash = Trash(deletable.map(\.url))
			let deleted = Set(deletable.map(\.id))
			if let levels = self.search?.levels {
				self.search?.levels = levels.map { $0.filter { !deleted.contains($0.id) } }
			}
			let message: String = deletable.count == 1
				? .localized("Deleted %@", arguments: deletable[0].name)
				: .localized("Deleted %lld items", arguments: deletable.count)
			Toast.undo(message, restore: {
				trash.restore()
				Task { await self.reload() }
			}, commit: trash.empty)
			completion()
			Task { await self.reload() }
		}
	}

	// MARK: Prompts

	func submit(_ prompt: FilePrompt) {
		switch prompt.kind {
		case .rename(let entry):
			_attempt { _ = try FileOperations.rename(entry.url, to: prompt.text) }
		case .newFolder:
			_attempt { _ = try FileOperations.createFolder(named: prompt.text, in: self.directory) }
		case .newTextFile:
			_attempt {
				let url = try FileOperations.createTextFile(named: prompt.text, in: self.directory)
				Presentation.afterDismiss { self.route = FileRoute(kind: .text, url: url) }
			}
		case .archivePassword(let entry):
			extract(entry, password: prompt.text)
		case .certificatePassword(let p12, let provision):
			_addCertificate(p12: p12, provision: provision, password: prompt.text)
		}
	}

	private func _addCertificate(p12: URL, provision: URL, password: String) {
		guard FR.checkPasswordForCertificate(for: p12, with: password, using: provision) else {
			Toast.error(.localized("Please check the password and try again."))
			return
		}
		FR.handleCertificateFiles(p12URL: p12, provisionURL: provision, p12Password: password) { error in
			if let error {
				Toast.error(error.localizedDescription)
			} else {
				Toast.success(.localized("Certificate added"), systemImage: "checkmark.seal.fill")
			}
		}
	}

	// MARK: Helpers

	private func _output(for urls: [URL]) -> URL {
		let folders = Set(urls.map { $0.deletingLastPathComponent() })
		let folder = folders.count == 1 ? folders.first ?? directory : directory
		return StorageManager.canHoldFiles(folder) ? folder : .documentsDirectory
	}

	private func _ask(_ kind: FilePrompt.Kind, text: String = "") {
		Presentation.afterDismiss { self.prompt = FilePrompt(kind: kind, text: text) }
	}

	private func _attempt(_ work: () throws -> Void) {
		do {
			try work()
		} catch {
			Toast.error(error.localizedDescription)
		}
		Task { await reload() }
	}

	private func _run(_ message: String, _ work: @escaping (@escaping (Double) -> Void) async throws -> String?) {
		// Quick jobs finish before the HUD would show, so it never flashes
		let hud = Task {
			try await Task.sleep(nanoseconds: 300_000_000)
			try Task.checkCancellation()
			busy = FileBusy(message: message)
		}
		let progress: (Double) -> Void = { value in
			Task { @MainActor in self.busy?.progress = value }
		}
		Task {
			do {
				if let done = try await work(progress) { Toast.success(done) }
			} catch {
				Toast.error(error.localizedDescription)
			}
			hud.cancel()
			busy = nil
			await reload()
		}
	}
}
