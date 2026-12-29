//
//  TweakExtractionView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import CoreData

// MARK: - Selection + import

struct TweakExtractionView: View {
	@Environment(\.dismiss) private var dismiss
	@ObservedObject private var manager = TweakManager.shared

	let candidates: [TweakCandidate]
	// Removed when done, nil for scans of library apps
	let cleanupURL: URL?

	@State private var _selection: Set<UUID> = []
	@State private var _expanded: Set<String> = []
	@State private var _query = ""
	@State private var _seeded = false
	@State private var _showImportConfirm = false
	@State private var _pendingCombine = false
	@State private var _movePrompt: MovePrompt?

	private struct MovePrompt: Identifiable { let id = UUID(); let ids: Set<UUID> }

	private let _confirmThreshold = 10

	private var _groups: [(folder: String, items: [TweakCandidate])] {
		Dictionary(grouping: candidates, by: { $0.folder })
			.map { (folder: $0.key, items: $0.value) }
			.sorted {
				if $0.folder.isEmpty != $1.folder.isEmpty { return $0.folder.isEmpty }
				return $0.folder.localizedCaseInsensitiveCompare($1.folder) == .orderedAscending
			}
	}

	private var _isSearching: Bool { !_query.trimmingCharacters(in: .whitespaces).isEmpty }

	private var _filtered: [TweakCandidate] {
		let q = _query.trimmingCharacters(in: .whitespaces)
		guard !q.isEmpty else { return [] }
		return candidates.filter {
			$0.name.localizedCaseInsensitiveContains(q)
			|| $0.folder.localizedCaseInsensitiveContains(q)
			|| $0.type.rawValue.localizedCaseInsensitiveContains(q)
		}
	}

	var body: some View {
		NBNavigationView(String.localized("Extract Tweaks")) {
			Group {
				if candidates.isEmpty {
					NBContentUnavailable(
						String.localized("Nothing Found"),
						systemImage: "magnifyingglass",
						description: .localized("No dylibs, frameworks or bundles were found inside.")
					)
					.frame(maxWidth: .infinity, maxHeight: .infinity)
					.background(Color(.systemGroupedBackground).ignoresSafeArea())
				} else {
					NBList(String.localized("Extract Tweaks")) {
						if _isSearching {
							_searchResults
						} else {
							_groupedList
						}
					}
					.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text(verbatim: .localized("Search tweaks")))
				}
			}
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					Button(String.localized("Cancel")) { _finish() }
				}
				if !candidates.isEmpty {
					ToolbarItem(placement: .topBarTrailing) {
						if _selection.count > 1 {
							Menu {
								Button {
									_confirmOrImport(combine: false)
								} label: {
									Label(String.localized("Import as Separate Tweaks"), systemImage: "square.on.square")
								}
								Button {
									_confirmOrImport(combine: true)
								} label: {
									Label(String.localized("Combine Into One Tweak"), systemImage: "square.stack.3d.down.right")
								}
							} label: {
								Text(verbatim: .localized("Import")).fontWeight(.semibold)
							}
						} else {
							Button(String.localized("Import")) { _confirmOrImport(combine: false) }
								.fontWeight(.semibold)
								.disabled(_selection.isEmpty)
						}
					}
					if !_isSearching && _groups.count > 1 {
						ToolbarItem(placement: .topBarTrailing) {
							Menu {
								Button {
									withAnimation(.smooth) { _expanded = Set(_groups.map { $0.folder }) }
								} label: {
									Label(String.localized("Expand All"), systemImage: "chevron.down")
								}
								Button {
									withAnimation(.smooth) { _expanded = [] }
								} label: {
									Label(String.localized("Collapse All"), systemImage: "chevron.right")
								}
							} label: {
								Image(systemName: "list.bullet.indent")
									.accessibilityLabel(String.localized("Options"))
							}
						}
					}
					ToolbarItem(placement: .bottomBar) {
						HStack {
							Button(_selection.count == candidates.count ? String.localized("Deselect All") : String.localized("Select All")) {
								withAnimation(.smooth) {
									if _selection.count == candidates.count { _selection.removeAll() }
									else { _selection = Set(candidates.map { $0.id }) }
								}
							}
							Spacer()
							Text(verbatim: .localized("%lld selected", arguments: _selection.count))
								.font(.wasm(.footnote))
								.foregroundStyle(Color.primary.opacity(0.6))
						}
					}
				}
			}
		}
		.interactiveDismissDisabled(true)
		.sheet(item: $_movePrompt, onDismiss: { _finish() }) { prompt in
			TweakFolderPickerView(currentFolderId: nil) { target in
				manager.moveTweaks(prompt.ids, toFolder: target)
				if let folder = manager.folder(target) {
					Toast.success(String.localized("Moved %lld to %@", arguments: prompt.ids.count, folder.name), systemImage: "folder.fill")
				}
			}
		}
		.alert(String.localized("Add Tweaks?"), isPresented: $_showImportConfirm) {
			Button(String.localized("Cancel"), role: .cancel) {}
			Button(String.localized("Add %lld", arguments: _selection.count)) { _import(combine: _pendingCombine) }
		} message: {
			Text(verbatim: .localized("You're about to add %lld items to your Tweak Manager. Many of these are usually part of the app, not tweaks.", arguments: _selection.count))
		}
		.onAppear {
			guard !_seeded else { return }
			_expanded = Set(_groups.filter { $0.items.count <= 10 }.map { $0.folder })
			_seeded = true
		}
	}

	// MARK: Lists

	private func _expansion(_ folder: String) -> Binding<Bool> {
		Binding(
			get: { _expanded.contains(folder) },
			set: { open in
				withAnimation(.smooth(duration: 0.25)) {
					if open { _expanded.insert(folder) } else { _expanded.remove(folder) }
				}
			}
		)
	}

	@ViewBuilder
	private var _groupedList: some View {
		NBSection(String.localized("Found"), secondary: "\(candidates.count)") {
			ForEach(_groups, id: \.folder) { group in
				DisclosureGroup(isExpanded: _expansion(group.folder)) {
					ForEach(group.items) { candidate in
						_row(candidate, showFolder: false)
							.padding(.leading, 4)
					}
				} label: {
					_folderLabel(group)
				}
			}
		} footer: {
			Text(verbatim: .localized("Tap a folder to expand it, then pick the tweaks to import. Most items here are part of the app — choose only what you need."))
		}
	}

	@ViewBuilder
	private var _searchResults: some View {
		if _filtered.isEmpty {
			NBSection(String.localized("Results")) {
				Text(verbatim: .localized("No matches."))
					.font(.wasm(.footnote))
					.foregroundColor(.disabled())
			}
		} else {
			NBSection(String.localized("Results"), secondary: "\(_filtered.count)") {
				ForEach(_filtered) { _row($0, showFolder: true) }
			}
		}
	}

	@ViewBuilder
	private func _folderLabel(_ group: (folder: String, items: [TweakCandidate])) -> some View {
		let selectedInFolder = group.items.filter { _selection.contains($0.id) }.count
		let allSelected = selectedInFolder == group.items.count
		HStack(spacing: 10) {
			Button {
				withAnimation(.smooth) {
					if allSelected { group.items.forEach { _selection.remove($0.id) } }
					else { group.items.forEach { _selection.insert($0.id) } }
				}
			} label: {
				Image(systemName: allSelected ? "checkmark.circle.fill" : (selectedInFolder > 0 ? "minus.circle.fill" : "circle"))
					.font(.wasm(size: 18))
					.foregroundStyle(selectedInFolder > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
			}
			.buttonStyle(.plain)

			Image(systemName: _expanded.contains(group.folder) ? "folder.fill" : "folder")
				.foregroundStyle(.tint)
				.frame(width: 24)

			VStack(alignment: .leading, spacing: 1) {
				Text(verbatim: group.folder.isEmpty ? String.localized("Root") : _folderName(group.folder))
					.foregroundStyle(.primary)
					.lineLimit(1)
					.truncationMode(.middle)
				Text(verbatim: _folderSubtitle(count: group.items.count, selected: selectedInFolder))
					.font(.wasm(.caption2))
					.foregroundStyle(Color.primary.opacity(0.55))
			}
		}
	}

	private func _folderName(_ folder: String) -> String {
		folder.split(separator: "/").last.map(String.init) ?? folder
	}

	private func _folderSubtitle(count: Int, selected: Int) -> String {
		let items = String.localized("%lld items", arguments: count)
		guard selected > 0 else { return items }
		return items + " · " + String.localized("%lld selected", arguments: selected)
	}

	@ViewBuilder
	private func _row(_ candidate: TweakCandidate, showFolder: Bool) -> some View {
		let isOn = _selection.contains(candidate.id)
		Button {
			if isOn { _selection.remove(candidate.id) } else { _selection.insert(candidate.id) }
		} label: {
			HStack(spacing: 12) {
				Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
					.foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
				Image(systemName: candidate.type.systemImage)
					.foregroundStyle(.tint)
					.frame(width: 26)
				VStack(alignment: .leading, spacing: 2) {
					Text(candidate.name)
						.lineLimit(1)
					Text(verbatim: _subtitle(candidate, showFolder: showFolder))
						.font(.wasm(.caption))
						.foregroundStyle(Color.primary.opacity(0.6))
						.lineLimit(1)
						.truncationMode(.middle)
				}
				Spacer()
			}
			.foregroundStyle(Color.primary)
		}
	}

	private func _subtitle(_ candidate: TweakCandidate, showFolder: Bool) -> String {
		let size = candidate.size.formattedFileSize
		if showFolder {
			let folder = candidate.folder.isEmpty ? String.localized("Root") : candidate.folder
			return "\(folder) · \(size)"
		}
		return size
	}

	private func _confirmOrImport(combine: Bool) {
		_pendingCombine = combine
		if _selection.count >= _confirmThreshold {
			_showImportConfirm = true
		} else {
			_import(combine: combine)
		}
	}

	private func _import(combine: Bool) {
		let chosen = candidates.filter { _selection.contains($0.id) }
		guard !chosen.isEmpty else { _finish(); return }

		var addedIds: Set<UUID> = []
		if combine {
			let name = chosen.first?.url.deletingPathExtension().lastPathComponent ?? String.localized("Tweak")
			if let tweak = manager.addTweak(name: name, fromFiles: chosen.map { $0.url }) {
				addedIds.insert(tweak.id)
			}
		} else {
			for candidate in chosen {
				if let tweak = manager.addTweak(name: candidate.url.deletingPathExtension().lastPathComponent, from: candidate.url) {
					addedIds.insert(tweak.id)
				}
			}
		}

		guard !addedIds.isEmpty else {
			Toast.error(String.localized("Couldn't import tweak"), duration: .sticky)
			_finish()
			return
		}
		let message = combine
			? String.localized("Imported %@", arguments: manager.tweak(addedIds.first!)?.name ?? "")
			: (addedIds.count == 1
				? String.localized("Imported %@", arguments: chosen.first?.name ?? "")
				: String.localized("Imported %lld tweaks", arguments: addedIds.count))
		Toast.success(message, systemImage: "wrench.and.screwdriver.fill")

		if !manager.folders.isEmpty {
			_movePrompt = MovePrompt(ids: addedIds)
		} else {
			_finish()
		}
	}

	private func _finish() {
		if let cleanupURL { try? FileManager.default.removeItem(at: cleanupURL) }
		dismiss()
	}
}

// MARK: - IPA extraction loader

struct TweakIPAExtractView: View {
	@Environment(\.dismiss) private var dismiss

	let ipaURL: URL

	@State private var _phase: Phase = .loading
	@State private var _progress: Double = 0

	private enum Phase {
		case loading
		case done(candidates: [TweakCandidate], workDir: URL)
		case failed(String)
	}

	var body: some View {
		switch _phase {
		case .loading:
			VStack(spacing: 16) {
				if _progress > 0 && _progress < 1 {
					ProgressView(value: _progress)
						.progressViewStyle(.linear)
						.frame(maxWidth: 220)
				} else {
					ProgressView()
				}
				Text(verbatim: .localized("Scanning %@…", arguments: ipaURL.lastPathComponent))
					.font(.wasm(.callout))
					.foregroundStyle(Color.primary.opacity(0.6))
			}
			.task { await _run() }
		case let .done(candidates, workDir):
			TweakExtractionView(candidates: candidates, cleanupURL: workDir)
		case let .failed(message):
			NBContentUnavailable(
				String.localized("Couldn't Read IPA"),
				systemImage: "exclamationmark.triangle",
				description: message
			) {
				Button(String.localized("Close")) { dismiss() }
			}
		}
	}

	private func _run() async {
		do {
			let result = try await TweakExtractor.extract(fromIPA: ipaURL) { p in
				DispatchQueue.main.async { _progress = p }
			}
			await MainActor.run { _phase = .done(candidates: result.candidates, workDir: result.workDir) }
		} catch {
			await MainActor.run { _phase = .failed(error.localizedDescription) }
		}
	}
}

// MARK: - Library app picker (for extraction)

struct TweakAppExtractPickerView: View {
	@State private var _scanned: ScannedApp?

	private struct ScannedApp: Identifiable { let id = UUID(); let candidates: [TweakCandidate] }

	var body: some View {
		AppLibraryPicker(showsChevron: true, dismissOnSelect: false) { app in
			_scan(app)
		}
		.sheet(item: $_scanned) { scan in
			TweakExtractionView(candidates: scan.candidates, cleanupURL: nil)
		}
	}

	private func _scan(_ app: AppInfoPresentable) {
		guard let appURL = Storage.shared.getAppDirectory(for: app) else {
			Toast.error(String.localized("Couldn't open that app"), duration: .long)
			return
		}
		_scanned = ScannedApp(candidates: TweakExtractor.candidates(inApp: appURL))
	}
}
