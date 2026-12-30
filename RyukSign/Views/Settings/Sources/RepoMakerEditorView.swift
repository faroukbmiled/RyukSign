//
//  RepoMakerEditorView.swift
//  RyukSign
//
//  Repo Maker draft editor: identity, apps (manual /
//  Library / My Sources catalogs / GitHub releases / IPA
//  link), featured picks, news, health checks with
//  auto-fix, and publishing (preview, export, copy,
//  add-source links, add to My Sources).
//

import SwiftUI
import AltSourceKit
import NimbleViews
import NimbleExtensions

struct RepoMakerEditorView: View {
	let draftID: UUID

	@ObservedObject private var _store = RepoMakerStore.shared
	@State private var _draft: RepoDraft?
	@State private var _appSearch = ""
	@State private var _addMode: AddMode?
	@State private var _showsPreview = false
	@State private var _showsAddToSources = false

	private enum AddMode: String, Identifiable {
		case library, catalog, gitHub, ipaLink
		var id: String { rawValue }
	}

	var body: some View {
		Group {
			if let draft = _draft {
				_editor(draft)
			} else {
				NBList(String.localized("Repo Maker")) {
					Text(verbatim: .localized("This draft no longer exists."))
						.foregroundStyle(.secondary)
				}
			}
		}
		.onAppear {
			if _draft == nil {
				_draft = _store.drafts.first { $0.id == draftID }
			}
		}
		.onChange(of: _draft) { newValue in
			if let newValue { _store.update(newValue) }
		}
	}

	// Binding into the local draft copy; every change is
	// written through to the store (debounced on disk).
	private func _binding<T>(_ keyPath: WritableKeyPath<RepoDraft, T>) -> Binding<T> {
		Binding(
			get: { _draft![keyPath: keyPath] },
			set: { _draft![keyPath: keyPath] = $0 }
		)
	}

	@ViewBuilder
	private func _editor(_ draft: RepoDraft) -> some View {
		let issues = RepoMaker.issues(for: draft)
		NBList(draft.name.isEmpty ? String.localized("Untitled Repo") : draft.name) {
			_header(draft, issues: issues)
			_identitySection(draft)
			_appsSection(draft)
			_featuredSection(draft)
			_newsSection(draft)
			_healthSection(draft, issues: issues)
			_publishSection(draft, issues: issues)
		}
		.toolbar {
			ToolbarItem(placement: .topBarLeading) {
				EditButton()
			}
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					Button(String.localized("Preview JSON"), systemImage: "curlybraces") {
						_showsPreview = true
					}
					Button(String.localized("Export JSON"), systemImage: "square.and.arrow.up") {
						_export(draft)
					}
					Button(String.localized("Save to Files"), systemImage: "folder") {
						if let file = RepoMaker.exportFile(for: draft) {
							DocumentPicker.export([file])
						}
					}
					Button(String.localized("Copy JSON"), systemImage: "doc.on.doc") {
						UIPasteboard.general.string = RepoMaker.jsonString(for: draft)
						Toast.success(String.localized("Repo JSON copied"), systemImage: "doc.on.doc")
					}
					Divider()
					Button(String.localized("Auto-fix Problems"), systemImage: "wand.and.stars") {
						_autoFix()
					}
					Button(String.localized("Duplicate Draft"), systemImage: "plus.square.on.square") {
						_store.duplicate(draft)
						Toast.success(String.localized("Draft duplicated"), systemImage: "plus.square.on.square")
					}
				} label: {
					Image(systemName: "ellipsis.circle")
						.accessibilityLabel(String.localized("More"))
				}
			}
		}
		.sheet(isPresented: $_showsPreview) {
			RepoMakerPreviewSheet(draft: draft)
		}
		.sheet(item: $_addMode) { mode in
			switch mode {
			case .library:
				RepoMakerLibraryPickerSheet { entry in _appendApps([entry]) }
			case .catalog:
				RepoMakerCatalogAppPickerSheet { entries in _appendApps(entries) }
			case .gitHub:
				RepoMakerGitHubSheet { entries in _appendApps(entries) }
			case .ipaLink:
				RepoMakerIPALinkSheet { entry in _appendApps([entry]) }
			}
		}
		.alert(String.localized("Add to My Sources?"), isPresented: $_showsAddToSources) {
			Button(String.localized("Cancel"), role: .cancel) {}
			Button(String.localized("Add Source")) { _addToMySources(draft) }
		} message: {
			Text(String.localized("WasmSign will add %@ as a source. Make sure the exported JSON is already hosted at that address.", arguments: draft.sourceURL))
		}
	}

	// MARK: Header

	private func _header(_ draft: RepoDraft, issues: [RepoIssue]) -> some View {
		NBSection(String.localized("Overview")) {
			HStack(spacing: 14) {
				RepoMakerIcon(urlString: draft.iconURL, size: 60)
				VStack(alignment: .leading, spacing: 3) {
					Text(draft.name.isEmpty ? String.localized("Untitled Repo") : draft.name)
						.font(.wasm(.title3).bold())
						.lineLimit(1)
					if !draft.subtitle.isEmpty {
						Text(draft.subtitle)
							.font(.wasm(.caption))
							.foregroundStyle(.secondary)
							.lineLimit(2)
					}
					Text(_statsLine(draft))
						.font(.wasm(.caption2))
						.foregroundStyle(.tertiary)
				}
				Spacer()
			}
			.padding(.vertical, 4)
			if issues.contains(where: { $0.severity == .error }) {
				Label(String.localized("Not ready to publish — fix the errors in Health below."),
					  systemImage: "exclamationmark.triangle.fill")
					.foregroundStyle(.red)
					.font(.wasm(.caption))
			} else if !draft.apps.isEmpty {
				Label(String.localized("Ready to export."), systemImage: "checkmark.seal.fill")
					.foregroundStyle(.green)
					.font(.wasm(.caption))
			}
		}
	}

	private func _statsLine(_ draft: RepoDraft) -> String {
		var parts = [String.localized("%lld apps", arguments: draft.apps.count)]
		let versions = draft.apps.reduce(0) { $0 + $1.versions.count }
		parts.append(String.localized("%lld versions", arguments: versions))
		if !draft.news.isEmpty {
			parts.append(String.localized("%lld news", arguments: draft.news.count))
		}
		if draft.totalSize > 0 {
			parts.append(draft.totalSize.formattedFileSize)
		}
		return parts.joined(separator: " · ")
	}

	// MARK: Identity

	private func _identitySection(_ draft: RepoDraft) -> some View {
		NBSection(String.localized("Repo Identity")) {
			RepoMakerField(title: String.localized("Name"), text: _binding(\.name),
						   prompt: String.localized("My Apps"))
			RepoMakerField(title: String.localized("Subtitle"), text: _binding(\.subtitle),
						   prompt: String.localized("Short tagline"))
			VStack(alignment: .leading, spacing: 4) {
				Text(String.localized("Description"))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
				TextEditor(text: _binding(\.description))
					.frame(minHeight: 70)
			}
			HStack {
				RepoMakerField(title: String.localized("Identifier"), text: _binding(\.identifier),
							   prompt: "com.example.myrepo", autocapitalization: .never)
				Button(String.localized("Generate")) {
					_draft?.identifier = "com.repomaker." + RepoMaker.slug(draft.name)
				}
				.font(.wasm(.caption).bold())
				.buttonStyle(.borderless)
				.disabled(draft.name.isEmpty)
			}
			RepoMakerField(title: String.localized("Icon URL"), text: _binding(\.iconURL),
						   prompt: "https://…/icon.png", keyboard: .URL, autocapitalization: .never)
			RepoMakerField(title: String.localized("Header Image URL"), text: _binding(\.headerURL),
						   prompt: "https://…/header.png", keyboard: .URL, autocapitalization: .never)
			RepoMakerField(title: String.localized("Website"), text: _binding(\.website),
						   prompt: "https://…", keyboard: .URL, autocapitalization: .never)
			RepoMakerField(title: String.localized("Patreon URL"), text: _binding(\.patreonURL),
						   prompt: "https://patreon.com/…", keyboard: .URL, autocapitalization: .never)
			RepoMakerTintRow(title: String.localized("Tint Color"), hex: _binding(\.tintColor))
			Toggle(String.localized("Include App Permissions"), isOn: _binding(\.includePermissions))
		} footer: {
			Text(verbatim: .localized("The identifier must stay the same once people add your source, or clients will treat it as a different repo."))
		}
	}

	// MARK: Apps

	private func _appsSection(_ draft: RepoDraft) -> some View {
		NBSection(String.localized("Apps"), secondary: String.localized("%lld apps", arguments: draft.apps.count)) {
			if draft.apps.count > 6 {
				TextField(String.localized("Search apps"), text: $_appSearch)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
			}
			ForEach(_visibleApps(draft)) { app in
				NavigationLink {
					RepoMakerAppEditorView(app: _appBinding(app.id))
				} label: {
					_appRow(app, draft: draft)
				}
				.swipeActions(edge: .trailing) {
					Button(role: .destructive) {
						_draft?.apps.removeAll { $0.id == app.id }
						_draft?.featuredApps.removeAll { $0 == app.bundleIdentifier }
					} label: {
						Label(String.localized("Delete"), systemImage: "trash")
					}
					Button {
						_duplicateApp(app)
					} label: {
						Label(String.localized("Duplicate"), systemImage: "plus.square.on.square")
					}
					.tint(.indigo)
				}
			}
			.onMove { offsets, destination in
				guard _appSearch.isEmpty else { return }
				_draft?.apps.move(fromOffsets: offsets, toOffset: destination)
			}
			Menu {
				Button(String.localized("New App Manually"), systemImage: "square.and.pencil") {
					_appendApps([RepoAppEntry()])
				}
				Button(String.localized("From Library"), systemImage: "books.vertical") {
					_addMode = .library
				}
				Button(String.localized("From My Sources"), systemImage: "square.stack.3d.up") {
					_addMode = .catalog
				}
				Button(String.localized("From GitHub Releases"), systemImage: "chevron.left.forwardslash.chevron.right") {
					_addMode = .gitHub
				}
				Button(String.localized("From IPA Link"), systemImage: "link") {
					_addMode = .ipaLink
				}
			} label: {
				Label(String.localized("Add App"), systemImage: "plus.circle.fill")
			}
		} footer: {
			Text(verbatim: .localized("Use Edit to reorder apps (searching must be off). The first version of each app is the one clients offer."))
		}
	}

	private func _visibleApps(_ draft: RepoDraft) -> [RepoAppEntry] {
		guard !_appSearch.isEmpty else { return draft.apps }
		return draft.apps.filter {
			$0.name.localizedCaseInsensitiveContains(_appSearch)
				|| $0.bundleIdentifier.localizedCaseInsensitiveContains(_appSearch)
		}
	}

	private func _appRow(_ app: RepoAppEntry, draft: RepoDraft) -> some View {
		HStack(spacing: 12) {
			RepoMakerIcon(urlString: app.iconURL)
			VStack(alignment: .leading, spacing: 2) {
				HStack(spacing: 6) {
					Text(app.name.isEmpty ? String.localized("Unnamed App") : app.name)
						.font(.wasm(.headline))
						.lineLimit(1)
					if draft.featuredApps.contains(app.bundleIdentifier), !app.bundleIdentifier.isEmpty {
						Image(systemName: "star.fill")
							.font(.wasm(.caption2))
							.foregroundStyle(.yellow)
					}
					if app.beta {
						Text(verbatim: .localized("BETA"))
							.font(.wasm(.caption2).bold())
							.padding(.horizontal, 5)
							.padding(.vertical, 1)
							.background(Color.orange.opacity(0.2), in: Capsule())
							.foregroundStyle(.orange)
					}
				}
				Text(_appDetailLine(app))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			Spacer()
			if app.iconURL.isEmpty || (app.latestVersion?.downloadURL.isEmpty ?? true) {
				Image(systemName: "exclamationmark.triangle.fill")
					.foregroundStyle(.red)
					.font(.wasm(.caption))
			}
		}
		.padding(.vertical, 2)
	}

	private func _appDetailLine(_ app: RepoAppEntry) -> String {
		var parts: [String] = []
		if let version = app.latestVersion, !version.version.isEmpty {
			parts.append("v\(version.version)")
		}
		if app.versions.count > 1 {
			parts.append(String.localized("%lld versions", arguments: app.versions.count))
		}
		if let size = app.latestVersion?.size, size > 0 {
			parts.append(size.formattedFileSize)
		}
		if !app.bundleIdentifier.isEmpty {
			parts.append(app.bundleIdentifier)
		}
		return parts.joined(separator: " · ")
	}

	private func _appBinding(_ id: UUID) -> Binding<RepoAppEntry> {
		Binding(
			get: { _draft?.apps.first { $0.id == id } ?? RepoAppEntry() },
			set: { newValue in
				guard let index = _draft?.apps.firstIndex(where: { $0.id == id }) else { return }
				_draft?.apps[index] = newValue
			}
		)
	}

	private func _appendApps(_ entries: [RepoAppEntry]) {
		guard !entries.isEmpty else { return }
		_draft?.apps.append(contentsOf: entries)
		Toast.success(
			String.localized("%lld apps added", arguments: entries.count),
			systemImage: "plus.circle.fill")
	}

	private func _duplicateApp(_ app: RepoAppEntry) {
		var copy = app
		copy.id = UUID()
		copy.versions = app.versions.map { var v = $0; v.id = UUID(); return v }
		guard let index = _draft?.apps.firstIndex(where: { $0.id == app.id }) else { return }
		_draft?.apps.insert(copy, at: index + 1)
	}

	// MARK: Featured

	@ViewBuilder
	private func _featuredSection(_ draft: RepoDraft) -> some View {
		if !draft.apps.isEmpty {
			NBSection(String.localized("Featured Apps")) {
				ForEach(draft.apps.filter { !$0.bundleIdentifier.isEmpty }) { app in
					Toggle(isOn: Binding(
						get: { _draft?.featuredApps.contains(app.bundleIdentifier) ?? false },
						set: { isOn in
							if isOn {
								if !(_draft?.featuredApps.contains(app.bundleIdentifier) ?? false) {
									_draft?.featuredApps.append(app.bundleIdentifier)
								}
							} else {
								_draft?.featuredApps.removeAll { $0 == app.bundleIdentifier }
							}
						}
					)) {
						HStack(spacing: 10) {
							RepoMakerIcon(urlString: app.iconURL, size: 30)
							Text(app.name.isEmpty ? app.bundleIdentifier : app.name)
								.lineLimit(1)
						}
					}
				}
			} footer: {
				Text(verbatim: .localized("Featured apps are highlighted at the top of your source in clients that support it."))
			}
		}
	}

	// MARK: News

	private func _newsSection(_ draft: RepoDraft) -> some View {
		NBSection(String.localized("News"), secondary: draft.news.isEmpty
			? nil : String.localized("%lld news", arguments: draft.news.count)) {
			ForEach(draft.news) { item in
				NavigationLink {
					RepoMakerNewsEditorView(item: _newsBinding(item.id), apps: draft.apps)
				} label: {
					HStack(spacing: 12) {
						RepoMakerIcon(urlString: item.imageURL, size: 36)
						VStack(alignment: .leading, spacing: 2) {
							HStack(spacing: 6) {
								Text(item.title.isEmpty ? String.localized("Untitled News") : item.title)
									.font(.wasm(.headline))
									.lineLimit(1)
								if item.pinned {
									Image(systemName: "pin.fill")
										.font(.wasm(.caption2))
										.foregroundStyle(.orange)
								}
								if item.notify {
									Image(systemName: "bell.fill")
										.font(.wasm(.caption2))
										.foregroundStyle(.secondary)
								}
							}
							Text(item.caption)
								.font(.wasm(.caption))
								.foregroundStyle(.secondary)
								.lineLimit(1)
						}
					}
					.padding(.vertical, 2)
				}
				.swipeActions(edge: .trailing) {
					Button(role: .destructive) {
						_draft?.news.removeAll { $0.id == item.id }
					} label: {
						Label(String.localized("Delete"), systemImage: "trash")
					}
				}
			}
			.onMove { offsets, destination in
				_draft?.news.move(fromOffsets: offsets, toOffset: destination)
			}
			Button {
				var item = RepoNewsEntry()
				item.tintColor = draft.tintColor
				_draft?.news.insert(item, at: 0)
			} label: {
				Label(String.localized("Add News"), systemImage: "newspaper")
			}
		}
	}

	private func _newsBinding(_ id: UUID) -> Binding<RepoNewsEntry> {
		Binding(
			get: { _draft?.news.first { $0.id == id } ?? RepoNewsEntry() },
			set: { newValue in
				guard let index = _draft?.news.firstIndex(where: { $0.id == id }) else { return }
				_draft?.news[index] = newValue
			}
		)
	}

	// MARK: Health

	private func _healthSection(_ draft: RepoDraft, issues: [RepoIssue]) -> some View {
		NBSection(String.localized("Health")) {
			if issues.isEmpty {
				Label(String.localized("No problems found. This repo should load in AltStore, SideStore and WasmSign."),
					  systemImage: "checkmark.seal.fill")
					.foregroundStyle(.green)
					.font(.wasm(.caption))
			} else {
				ForEach(issues) { issue in
					Label(issue.message, systemImage: issue.severity == .error
						? "exclamationmark.triangle.fill" : "exclamationmark.circle")
						.foregroundStyle(issue.severity == .error ? .red : .orange)
						.font(.wasm(.caption))
				}
				Button {
					_autoFix()
				} label: {
					Label(String.localized("Auto-fix Problems"), systemImage: "wand.and.stars")
				}
			}
		} footer: {
			Text(verbatim: .localized("Auto-fix trims fields, adds https:// to bare links, normalises colours, removes duplicate screenshots, sorts versions newest first and generates missing identifiers. It never invents app data."))
		}
	}

	private func _autoFix() {
		guard var draft = _draft else { return }
		let before = RepoMaker.issues(for: draft).count
		RepoMaker.autoFix(&draft)
		_draft = draft
		let after = RepoMaker.issues(for: draft).count
		Toast.success(
			before > after
				? String.localized("Fixed %lld problems", arguments: before - after)
				: String.localized("Nothing left that auto-fix can repair"),
			systemImage: "wand.and.stars")
	}

	// MARK: Publish

	private func _publishSection(_ draft: RepoDraft, issues: [RepoIssue]) -> some View {
		NBSection(String.localized("Publish")) {
			RepoMakerField(title: String.localized("Source URL"), text: _binding(\.sourceURL),
						   prompt: "https://…/apps.json", keyboard: .URL, autocapitalization: .never)
			Button {
				_showsPreview = true
			} label: {
				Label(String.localized("Preview JSON"), systemImage: "curlybraces")
			}
			Button {
				_export(draft)
			} label: {
				Label(String.localized("Export JSON"), systemImage: "square.and.arrow.up")
			}
			Button {
				if let file = RepoMaker.exportFile(for: draft) {
					DocumentPicker.export([file])
				} else {
					Toast.error(String.localized("Could not create the JSON file."))
				}
			} label: {
				Label(String.localized("Save to Files"), systemImage: "folder")
			}
			Button {
				UIPasteboard.general.string = RepoMaker.jsonString(for: draft)
				Toast.success(String.localized("Repo JSON copied"), systemImage: "doc.on.doc")
			} label: {
				Label(String.localized("Copy JSON"), systemImage: "doc.on.doc")
			}
			ForEach(RepoMaker.addLinks(for: draft), id: \.title) { link in
				Button {
					UIPasteboard.general.string = link.link
					Toast.success(
						String.localized("%@ add link copied", arguments: link.title),
						systemImage: "link")
				} label: {
					Label(String.localized("Copy %@ Add Link", arguments: link.title),
						  systemImage: "link.badge.plus")
				}
			}
			if RepoMaker.isValidWebURL(draft.sourceURL) {
				Button {
					_showsAddToSources = true
				} label: {
					Label(String.localized("Add to My Sources"), systemImage: "square.stack.3d.up.fill")
				}
			}
		} footer: {
			Text(verbatim: .localized("Host the exported JSON anywhere public — a GitHub repo, a gist raw link, GitHub Pages. Put that address in Source URL, re-export once so the file points at itself, then share the add links."))
		}
	}

	private func _export(_ draft: RepoDraft) {
		guard let file = RepoMaker.exportFile(for: draft) else {
			Toast.error(String.localized("Could not create the JSON file."))
			return
		}
		UIActivityViewController.show(activityItems: [file])
	}

	private func _addToMySources(_ draft: RepoDraft) {
		guard let url = URL(string: draft.sourceURL.trimmingCharacters(in: .whitespaces)) else { return }
		let identifier = draft.identifier.isEmpty ? url.absoluteString : draft.identifier
		if Storage.shared.sourceExists(identifier) {
			Toast.info(String.localized("This source is already in My Sources."), systemImage: "info.circle")
			return
		}
		Storage.shared.addSource(
			url,
			name: draft.name.isEmpty ? String.localized("Untitled Repo") : draft.name,
			identifier: identifier,
			iconURL: URL(string: draft.iconURL)
		) { error in
			if let error {
				Toast.error(error.localizedDescription)
			} else {
				Toast.success(String.localized("Added to My Sources"), systemImage: "checkmark.circle.fill")
			}
		}
	}
}

// MARK: - Tint row

struct RepoMakerTintRow: View {
	let title: String
	@Binding var hex: String

	var body: some View {
		HStack(spacing: 12) {
			ColorPicker(title, selection: Binding(
				get: { Color(hex: hex.isEmpty ? "0A84FF" : hex) },
				set: { hex = RepoMaker.normalizedHex($0.toHex) }
			), supportsOpacity: false)
			TextField("0A84FF", text: $hex)
				.frame(width: 84)
				.multilineTextAlignment(.trailing)
				.textInputAutocapitalization(.characters)
				.autocorrectionDisabled()
				.font(.wasm(.caption).monospaced())
			if !hex.isEmpty {
				Button {
					hex = ""
				} label: {
					Image(systemName: "xmark.circle.fill")
						.foregroundStyle(.secondary)
				}
				.buttonStyle(.borderless)
				.accessibilityLabel(String.localized("Clear"))
			}
		}
	}
}

// MARK: - News editor

struct RepoMakerNewsEditorView: View {
	@Binding var item: RepoNewsEntry
	let apps: [RepoAppEntry]

	var body: some View {
		NBList(item.title.isEmpty ? String.localized("News") : item.title) {
			NBSection(String.localized("News Item")) {
				RepoMakerField(title: String.localized("Title"), text: $item.title,
							   prompt: String.localized("Version 2 is out!"))
				VStack(alignment: .leading, spacing: 4) {
					Text(String.localized("Caption"))
						.font(.wasm(.caption))
						.foregroundStyle(.secondary)
					TextEditor(text: $item.caption)
						.frame(minHeight: 70)
				}
				RepoMakerField(title: String.localized("Identifier"), text: $item.identifier,
							   prompt: "welcome", autocapitalization: .never)
				DatePicker(String.localized("Date"), selection: $item.date,
						   displayedComponents: [.date, .hourAndMinute])
				Toggle(String.localized("Notify Subscribers"), isOn: $item.notify)
				Toggle(String.localized("Pinned"), isOn: $item.pinned)
			}
			NBSection(String.localized("Links & Artwork")) {
				RepoMakerField(title: String.localized("Image URL"), text: $item.imageURL,
							   prompt: "https://…/news.png", keyboard: .URL, autocapitalization: .never)
				RepoMakerField(title: String.localized("Open URL"), text: $item.url,
							   prompt: "https://…", keyboard: .URL, autocapitalization: .never)
				Picker(String.localized("Related App"), selection: $item.appID) {
					Text(String.localized("None")).tag("")
					ForEach(apps.filter { !$0.bundleIdentifier.isEmpty }) { app in
						Text(app.name.isEmpty ? app.bundleIdentifier : app.name)
							.tag(app.bundleIdentifier)
					}
				}
				RepoMakerTintRow(title: String.localized("Tint Color"), hex: $item.tintColor)
			}
		}
	}
}

// MARK: - JSON preview

struct RepoMakerPreviewSheet: View {
	let draft: RepoDraft

	@Environment(\.dismiss) private var _dismiss

	var body: some View {
		NBNavigationView(String.localized("Preview JSON"), displayMode: .inline) {
			ScrollView([.vertical, .horizontal]) {
				Text(RepoMaker.jsonString(for: draft))
					.font(.wasm(.caption2).monospaced())
					.textSelection(.enabled)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding()
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Done")) { _dismiss() }
				}
				ToolbarItem(placement: .topBarTrailing) {
					Menu {
						Button(String.localized("Copy JSON"), systemImage: "doc.on.doc") {
							UIPasteboard.general.string = RepoMaker.jsonString(for: draft)
							Toast.success(String.localized("Repo JSON copied"), systemImage: "doc.on.doc")
						}
						Button(String.localized("Export JSON"), systemImage: "square.and.arrow.up") {
							if let file = RepoMaker.exportFile(for: draft) {
								UIActivityViewController.show(activityItems: [file])
							}
						}
					} label: {
						Image(systemName: "square.and.arrow.up")
							.accessibilityLabel(String.localized("Share"))
					}
				}
			}
		}
	}
}
