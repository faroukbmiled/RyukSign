//
//  RepoMakerView.swift
//  RyukSign
//
//  Settings > Sources > Repo Maker (also in the Sources
//  tab options menu): your source drafts. Create from a
//  template, or import an existing source — from a URL,
//  pasted JSON, a file, or one of My Sources — then edit,
//  validate and export it as AltStore-compatible JSON.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import NimbleExtensions
import NukeUI
import UniformTypeIdentifiers

struct RepoMakerView: View {
	@ObservedObject private var _store = RepoMakerStore.shared
	@State private var _search = ""
	@State private var _importMode: ImportMode?
	@State private var _isImportingFromSources = false
	@State private var _showsJailbreakImport = false
	@State private var _openDraft: RepoDraft?
	@State private var _pullRefresh = HomePullRefreshModel()

	private enum ImportMode: String, Identifiable {
		case url, paste
		var id: String { rawValue }
	}

	private var _filtered: [RepoDraft] {
		guard !_search.isEmpty else { return _store.drafts }
		return _store.drafts.filter {
			$0.name.localizedCaseInsensitiveContains(_search)
				|| $0.subtitle.localizedCaseInsensitiveContains(_search)
				|| $0.apps.contains { $0.name.localizedCaseInsensitiveContains(_search) }
				|| $0.tweaks.contains { $0.name.localizedCaseInsensitiveContains(_search) }
		}
	}

	var body: some View {
		NBList(String.localized("Repo Maker")) {
			WasmPullMarker(model: _pullRefresh, space: "wasmRepoMakerScroll")
			NBSection(String.localized("My Repos"), secondary: _store.drafts.isEmpty
				? nil : String.localized("%lld drafts", arguments: _store.drafts.count)) {
				if _filtered.isEmpty {
					VStack(spacing: 8) {
						Image(systemName: "shippingbox")
							.font(.wasm(size: 34))
							.foregroundStyle(.secondary)
						Text(verbatim: .localized("No repo drafts yet"))
							.font(.wasm(.headline))
						Text(verbatim: .localized("Build your own AltStore or jailbreak source: add apps or tweak packages, then export and host it anywhere — GitHub, a gist, any static host."))
							.font(.wasm(.caption))
							.foregroundStyle(.secondary)
							.multilineTextAlignment(.center)
					}
					.frame(maxWidth: .infinity)
					.padding(.vertical, 12)
				}
				ForEach(_filtered) { draft in
					NavigationLink {
						RepoMakerEditorView(draftID: draft.id)
					} label: {
						_row(draft)
					}
					.swipeActions(edge: .trailing) {
						Button(role: .destructive) {
							_store.remove(draft)
						} label: {
							Label(String.localized("Delete"), systemImage: "trash")
						}
						Button {
							_store.duplicate(draft)
						} label: {
							Label(String.localized("Duplicate"), systemImage: "plus.square.on.square")
						}
						.tint(.indigo)
					}
					.contextMenu {
						Button(String.localized("Duplicate"), systemImage: "plus.square.on.square") {
							_store.duplicate(draft)
						}
						Button(draft.kind == .jailbreak
							? String.localized("Export Repo Zip")
							: String.localized("Export JSON"),
							   systemImage: "square.and.arrow.up") {
							_export(draft)
						}
						Button(String.localized("Copy"), systemImage: "doc.on.doc") {
							UIPasteboard.general.string = draft.kind == .jailbreak
								? RepoMaker.packagesText(for: draft)
								: RepoMaker.jsonString(for: draft)
							Toast.success(String.localized("Copied"), systemImage: "doc.on.doc")
						}
						Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
							_store.remove(draft)
						}
					}
				}
			} footer: {
				Text(verbatim: .localized("Drafts are stored only on this iPhone. Nothing is uploaded — you export the JSON and host it wherever you like."))
			}

			NBSection(String.localized("Create")) {
				ForEach(RepoMaker.Template.allCases) { template in
					Button {
						_openDraft = _store.add(template.makeDraft())
					} label: {
						HStack {
							Label(template.title, systemImage: template.systemImage)
							if template == .jailbreak {
								NewTag(setting: "sources.repoMakerJailbreak")
							}
						}
					}
				}
			}

			NBSection(String.localized("Import Existing Source")) {
				Button {
					_importMode = .url
				} label: {
					Label(String.localized("From URL"), systemImage: "link")
				}
				Button {
					_isImportingFromSources = true
				} label: {
					Label(String.localized("From My Sources"), systemImage: "square.stack.3d.up")
				}
				Button {
					_importMode = .paste
				} label: {
					Label(String.localized("Paste JSON"), systemImage: "doc.on.clipboard")
				}
				Button {
					_showsJailbreakImport = true
				} label: {
					HStack {
						Label(String.localized("Jailbreak Source From URL"),
							  systemImage: "wrench.and.screwdriver")
						NewTag(setting: "sources.repoMakerJailbreak")
					}
				}
				Button {
					DocumentPicker.open([.json, .text]) { urls in
						guard let url = urls.first,
							  let data = try? Data(contentsOf: url),
							  let draft = RepoMaker.draft(fromJSONData: data) else {
							Toast.error(String.localized("That file is not a valid source JSON."))
							return
						}
						_openDraft = _store.add(draft)
					}
				} label: {
					Label(String.localized("From File"), systemImage: "folder")
				}
			} footer: {
				Text(verbatim: .localized("Importing copies the source into an editable draft. The original source is not changed."))
			}
		}
		// navigationDestination(item:) is iOS 17+; the
		// isPresented form keeps iOS 16 push navigation.
		.navigationDestination(isPresented: Binding(
			get: { _openDraft != nil },
			set: { if !$0 { _openDraft = nil } }
		)) {
			if let draft = _openDraft {
				RepoMakerEditorView(draftID: draft.id)
			}
		}
		.wasmPullRefresh(model: _pullRefresh, space: "wasmRepoMakerScroll") { _store.reload() }
		.searchable(text: $_search, placement: .navigationBarDrawer(displayMode: .always),
					prompt: Text(verbatim: .localized("Search drafts and apps")))
		.sheet(item: $_importMode) { mode in
			RepoMakerImportSheet(mode: mode == .url ? .url : .paste) { draft in
				_openDraft = _store.add(draft)
			}
		}
		.sheet(isPresented: $_showsJailbreakImport) {
			RepoMakerJailbreakImportSheet { draft in
				_openDraft = _store.add(draft)
			}
		}
		.sheet(isPresented: $_isImportingFromSources) {
			RepoMakerSourcePickerSheet { repository, sourceURL in
				_openDraft = _store.add(RepoMaker.draft(from: repository, sourceURL: sourceURL))
			}
		}
	}

	private func _row(_ draft: RepoDraft) -> some View {
		let issues = RepoMaker.issues(for: draft)
		let errors = issues.filter { $0.severity == .error }.count
		return HStack(spacing: 12) {
			RepoMakerIcon(urlString: draft.iconURL, size: 44)
			VStack(alignment: .leading, spacing: 2) {
				Text(draft.name.isEmpty ? String.localized("Untitled Repo") : draft.name)
					.font(.wasm(.headline))
					.lineLimit(1)
				Text(_detailLine(draft))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
					.lineLimit(1)
				Text(String.localized("Edited %@", arguments: draft.updatedAt.formatted(date: .abbreviated, time: .shortened)))
					.font(.wasm(.caption2))
					.foregroundStyle(.tertiary)
			}
			Spacer()
			if errors > 0 {
				Label("\(errors)", systemImage: "exclamationmark.triangle.fill")
					.font(.wasm(.caption).bold())
					.foregroundStyle(.red)
			} else if !issues.isEmpty {
				Label("\(issues.count)", systemImage: "exclamationmark.circle")
					.font(.wasm(.caption).bold())
					.foregroundStyle(.orange)
			} else if !draft.apps.isEmpty || !draft.tweaks.isEmpty {
				Image(systemName: "checkmark.seal.fill")
					.foregroundStyle(.green)
			}
		}
		.padding(.vertical, 2)
	}

	private func _detailLine(_ draft: RepoDraft) -> String {
		if draft.kind == .jailbreak {
			var parts = [String.localized("Jailbreak"),
						 String.localized("%lld tweak packages", arguments: draft.tweaks.count)]
			if draft.totalSize > 0 { parts.append(draft.totalSize.formattedFileSize) }
			if !draft.subtitle.isEmpty { parts.append(draft.subtitle) }
			return parts.joined(separator: " · ")
		}
		var parts = [String.localized("%lld apps", arguments: draft.apps.count)]
		if !draft.news.isEmpty {
			parts.append(String.localized("%lld news", arguments: draft.news.count))
		}
		if draft.totalSize > 0 {
			parts.append(draft.totalSize.formattedFileSize)
		}
		if !draft.subtitle.isEmpty {
			parts.append(draft.subtitle)
		}
		return parts.joined(separator: " · ")
	}

	private func _export(_ draft: RepoDraft) {
		let file = draft.kind == .jailbreak
			? RepoMaker.exportJailbreakZip(for: draft)
			: RepoMaker.exportFile(for: draft)
		guard let file else {
			Toast.error(String.localized("Could not create the export file."))
			return
		}
		UIActivityViewController.show(activityItems: [file])
	}
}

// MARK: - Shared bits

/// Repo/app icon from a URL string, with a placeholder.
struct RepoMakerIcon: View {
	let urlString: String
	var size: CGFloat = 40

	var body: some View {
		Group {
			if let url = URL(string: urlString.trimmingCharacters(in: .whitespaces)),
			   url.scheme != nil {
				LazyImage(url: url) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
					} else {
						_placeholder
					}
				}
				.processors([.resize(width: size * 3)])
			} else {
				_placeholder
			}
		}
		.frame(width: size, height: size)
		.clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
	}

	private var _placeholder: some View {
		ZStack {
			Rectangle().fill(Color.secondary.opacity(0.18))
			Image(systemName: "shippingbox")
				.foregroundStyle(.secondary)
		}
	}
}

/// Capitalization choice for Repo Maker fields. TextInputAutocapitalization
/// is not Equatable, so comparing it directly does not compile; this enum
/// keeps the same call sites (.never / .sentences) and maps to SwiftUI.
enum RepoMakerCapitalization {
	case never, sentences, words, characters

	var swiftUI: TextInputAutocapitalization {
		switch self {
		case .never: return .never
		case .sentences: return .sentences
		case .words: return .words
		case .characters: return .characters
		}
	}
}

/// Labelled single-line field used across Repo Maker forms.
struct RepoMakerField: View {
	let title: String
	@Binding var text: String
	var prompt: String = ""
	var keyboard: UIKeyboardType = .default
	var autocapitalization: RepoMakerCapitalization = .sentences

	var body: some View {
		LabeledContent {
			TextField(prompt.isEmpty ? title : prompt, text: $text)
				.multilineTextAlignment(.trailing)
				.keyboardType(keyboard)
				.textInputAutocapitalization(autocapitalization.swiftUI)
				.autocorrectionDisabled(keyboard == .URL || autocapitalization == .never)
		} label: {
			Text(title)
		}
	}
}

// MARK: - Import sheet (URL / paste)

struct RepoMakerImportSheet: View {
	enum Mode { case url, paste }

	let mode: Mode
	let onImport: (RepoDraft) -> Void

	@Environment(\.dismiss) private var _dismiss
	@State private var _input = ""
	@State private var _isLoading = false
	@State private var _error: String?

	var body: some View {
		NBNavigationView(mode == .url
			? String.localized("Import From URL")
			: String.localized("Paste Source JSON")) {
			NBList(mode == .url
				? String.localized("Import From URL")
				: String.localized("Paste Source JSON")) {
				NBSection(mode == .url ? String.localized("Source URL") : String.localized("JSON")) {
					if mode == .url {
						TextField(String.localized("https://example.com/apps.json"), text: $_input)
							.keyboardType(.URL)
							.textInputAutocapitalization(.never)
							.autocorrectionDisabled()
						if let clipboard = UIPasteboard.general.string,
						   RepoMaker.isValidWebURL(clipboard), _input.isEmpty {
							Button(String.localized("Paste From Clipboard"), systemImage: "doc.on.clipboard") {
								_input = clipboard
							}
						}
					} else {
						TextEditor(text: $_input)
							.frame(minHeight: 220)
							.font(.wasm(.caption).monospaced())
						if let clipboard = UIPasteboard.general.string, _input.isEmpty {
							Button(String.localized("Paste From Clipboard"), systemImage: "doc.on.clipboard") {
								_input = clipboard
							}
						}
					}
					if let _error {
						Label(_error, systemImage: "exclamationmark.triangle.fill")
							.foregroundStyle(.red)
							.font(.wasm(.caption))
					}
					Button {
						Task { await _import() }
					} label: {
						HStack {
							Label(String.localized("Import"), systemImage: "square.and.arrow.down")
							if _isLoading { Spacer(); ProgressView() }
						}
					}
					.disabled(_isLoading || _input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
				} footer: {
					Text(verbatim: .localized("The source is copied into an editable draft. Apps, versions, news and featured picks are kept."))
				}
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Cancel")) { _dismiss() }
				}
			}
		}
	}

	private func _import() async {
		_error = nil
		let input = _input.trimmingCharacters(in: .whitespacesAndNewlines)
		if mode == .paste {
			guard let draft = RepoMaker.draft(fromJSONData: Data(input.utf8)) else {
				_error = String.localized("That is not a valid source JSON.")
				return
			}
			onImport(draft)
			Toast.success(String.localized("Source imported"), systemImage: "square.and.arrow.down")
			_dismiss()
			return
		}
		var urlString = input
		if !urlString.contains("://") { urlString = "https://" + urlString }
		guard let url = URL(string: urlString) else {
			_error = String.localized("That URL is not valid.")
			return
		}
		_isLoading = true
		defer { _isLoading = false }
		do {
			var request = URLRequest(url: url)
			request.setValue("RyukSign", forHTTPHeaderField: "User-Agent")
			let (data, response) = try await URLSession.shared.data(for: request)
			let status = (response as? HTTPURLResponse)?.statusCode ?? -1
			guard status == 200 else {
				_error = String.localized("The server returned error %lld.", arguments: status)
				return
			}
			guard let draft = RepoMaker.draft(fromJSONData: data, sourceURL: urlString) else {
				_error = String.localized("That URL did not return a valid source JSON.")
				return
			}
			onImport(draft)
			Toast.success(String.localized("Source imported"), systemImage: "square.and.arrow.down")
			_dismiss()
		} catch {
			_error = error.localizedDescription
		}
	}
}

// MARK: - Pick one of My Sources

struct RepoMakerSourcePickerSheet: View {
	let onPick: (ASRepository, String) -> Void

	@Environment(\.dismiss) private var _dismiss
	@ObservedObject private var _sourcesVM = SourcesViewModel.shared
	@State private var _search = ""

	private var _items: [(source: AltSource, repository: ASRepository)] {
		_sourcesVM.sources
			.map { (source: $0.key, repository: $0.value) }
			.filter { item in
				_search.isEmpty
					|| (item.repository.name?.localizedCaseInsensitiveContains(_search) ?? false)
			}
			.sorted { ($0.repository.name ?? "") < ($1.repository.name ?? "") }
	}

	var body: some View {
		NBNavigationView(String.localized("From My Sources")) {
			NBList(String.localized("From My Sources")) {
				NBSection(String.localized("Loaded Sources")) {
					if _items.isEmpty {
						Text(verbatim: .localized("No loaded sources yet. Open the Sources tab once so catalogs load, then come back."))
							.foregroundStyle(.secondary)
					}
					ForEach(_items, id: \.source.objectID) { item in
						Button {
							onPick(item.repository, item.source.sourceURL?.absoluteString ?? "")
							_dismiss()
						} label: {
							HStack(spacing: 12) {
								RepoMakerIcon(urlString: item.repository.currentIconURL?.absoluteString ?? "")
								VStack(alignment: .leading, spacing: 2) {
									Text(item.repository.name ?? String.localized("Unknown"))
										.font(.wasm(.headline))
										.foregroundStyle(.primary)
										.lineLimit(1)
									Text(String.localized("%lld apps", arguments: item.repository.apps.count))
										.font(.wasm(.caption))
										.foregroundStyle(.secondary)
								}
								Spacer()
								Image(systemName: "square.and.arrow.down")
									.foregroundStyle(.secondary)
							}
						}
					}
				}
			}
			.searchable(text: $_search, prompt: Text(verbatim: .localized("Search sources")))
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Cancel")) { _dismiss() }
				}
			}
		}
	}
}

// MARK: - Import a jailbreak source

struct RepoMakerJailbreakImportSheet: View {
	let onImport: (RepoDraft) -> Void

	@Environment(\.dismiss) private var _dismiss
	@State private var _input = ""
	@State private var _isLoading = false
	@State private var _error: String?

	var body: some View {
		NBNavigationView(String.localized("Jailbreak Source From URL")) {
			NBList(String.localized("Jailbreak Source From URL")) {
				NBSection(String.localized("Source URL")) {
					TextField(String.localized("https://repo.example.com/"), text: $_input)
						.keyboardType(.URL)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
					if let _error {
						Label(_error, systemImage: "exclamationmark.triangle.fill")
							.foregroundStyle(.red)
							.font(.wasm(.caption))
					}
					Button {
						Task { await _import() }
					} label: {
						HStack {
							Label(String.localized("Import"), systemImage: "square.and.arrow.down")
							if _isLoading { Spacer(); ProgressView() }
						}
					}
					.disabled(_isLoading
						|| _input.trimmingCharacters(in: .whitespaces).isEmpty)
				} footer: {
					Text(verbatim: .localized("Release and Packages are copied into an editable jailbreak draft. Packages keep pointing at the original host until you replace their .deb files or links."))
				}
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Cancel")) { _dismiss() }
				}
			}
		}
	}

	private func _import() async {
		_error = nil
		_isLoading = true
		defer { _isLoading = false }
		do {
			let draft = try await RepoMaker.importJailbreakSource(from: _input)
			onImport(draft)
			Toast.success(String.localized("Source imported"), systemImage: "square.and.arrow.down")
			_dismiss()
		} catch {
			_error = error.localizedDescription
		}
	}
}
