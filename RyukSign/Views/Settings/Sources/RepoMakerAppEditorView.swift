//
//  RepoMakerAppEditorView.swift
//  RyukSign
//
//  Repo Maker app entry editor (identity, screenshots,
//  version history with size fetching) plus the pickers
//  that seed entries: Library, My Sources catalogs,
//  GitHub releases and a direct IPA link.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import NimbleExtensions

struct RepoMakerAppEditorView: View {
	@Binding var app: RepoAppEntry

	@State private var _newScreenshot = ""
	@State private var _fetchingVersionID: UUID?

	var body: some View {
		NBList(app.name.isEmpty ? String.localized("App") : app.name) {
			NBSection(String.localized("App")) {
				HStack(spacing: 14) {
					RepoMakerIcon(urlString: app.iconURL, size: 56)
					VStack(alignment: .leading, spacing: 2) {
						Text(app.name.isEmpty ? String.localized("Unnamed App") : app.name)
							.font(.wasm(.headline))
						Text(app.bundleIdentifier.isEmpty
							? String.localized("No bundle identifier yet")
							: app.bundleIdentifier)
							.font(.wasm(.caption))
							.foregroundStyle(.secondary)
					}
					Spacer()
				}
				.padding(.vertical, 2)
				RepoMakerField(title: String.localized("Name"), text: $app.name,
							   prompt: String.localized("App name"))
				RepoMakerField(title: String.localized("Bundle Identifier"), text: $app.bundleIdentifier,
							   prompt: "com.example.app", autocapitalization: .never)
				RepoMakerField(title: String.localized("Developer"), text: $app.developerName,
							   prompt: String.localized("Developer name"))
				RepoMakerField(title: String.localized("Subtitle"), text: $app.subtitle,
							   prompt: String.localized("Short tagline"))
				VStack(alignment: .leading, spacing: 4) {
					Text(String.localized("Description"))
						.font(.wasm(.caption))
						.foregroundStyle(.secondary)
					TextEditor(text: $app.localizedDescription)
						.frame(minHeight: 90)
				}
				RepoMakerField(title: String.localized("Icon URL"), text: $app.iconURL,
							   prompt: "https://…/icon.png", keyboard: .URL, autocapitalization: .never)
				Picker(String.localized("Category"), selection: $app.category) {
					ForEach(RepoMaker.categories, id: \.self) { category in
						Text(category).tag(category)
					}
				}
				RepoMakerTintRow(title: String.localized("Tint Color"), hex: $app.tintColor)
				Toggle(String.localized("Beta"), isOn: $app.beta)
			}

			_screenshotsSection
			_versionsSection
		}
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				EditButton()
			}
		}
	}

	// MARK: Screenshots

	private var _screenshotsSection: some View {
		NBSection(String.localized("Screenshots"),
				  secondary: app.screenshotURLs.isEmpty
					? nil : "\(app.screenshotURLs.count)") {
			ForEach(Array(app.screenshotURLs.enumerated()), id: \.offset) { index, shot in
				HStack(spacing: 12) {
					RepoMakerIcon(urlString: shot, size: 36)
					Text(shot)
						.font(.wasm(.caption))
						.lineLimit(1)
						.truncationMode(.middle)
					Spacer()
					Button(role: .destructive) {
						app.screenshotURLs.remove(at: index)
					} label: {
						Image(systemName: "minus.circle.fill")
					}
					.buttonStyle(.borderless)
					.accessibilityLabel(String.localized("Remove"))
				}
			}
			.onMove { offsets, destination in
				app.screenshotURLs.move(fromOffsets: offsets, toOffset: destination)
			}
			HStack {
				TextField(String.localized("https://…/screenshot.png"), text: $_newScreenshot)
					.keyboardType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
				Button(String.localized("Add")) {
					_addScreenshots(_newScreenshot)
					_newScreenshot = ""
				}
				.disabled(_newScreenshot.trimmingCharacters(in: .whitespaces).isEmpty)
			}
			if let clipboard = UIPasteboard.general.string,
			   clipboard.contains("http") {
				Button(String.localized("Paste From Clipboard"), systemImage: "doc.on.clipboard") {
					_addScreenshots(clipboard)
				}
			}
		} footer: {
			Text(verbatim: .localized("Paste several links at once — one per line or separated by spaces. Duplicates are skipped."))
		}
	}

	private func _addScreenshots(_ text: String) {
		let candidates = text
			.components(separatedBy: CharacterSet.whitespacesAndNewlines)
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.filter { RepoMaker.isValidWebURL($0) && !app.screenshotURLs.contains($0) }
		app.screenshotURLs.append(contentsOf: candidates)
		if candidates.isEmpty {
			Toast.error(String.localized("No valid screenshot links found."))
		}
	}

	// MARK: Versions

	private var _versionsSection: some View {
		NBSection(String.localized("Versions"),
				  secondary: String.localized("%lld versions", arguments: app.versions.count)) {
			ForEach($app.versions) { $version in
				_versionEditor($version)
			}
			.onMove { offsets, destination in
				app.versions.move(fromOffsets: offsets, toOffset: destination)
			}
			Button {
				var version = RepoVersionEntry()
				if let latest = app.versions.first {
					version.downloadURL = latest.downloadURL
					version.minOSVersion = latest.minOSVersion
				}
				app.versions.insert(version, at: 0)
			} label: {
				Label(String.localized("Add Version"), systemImage: "plus.circle.fill")
			}
			if app.versions.count > 1 {
				Button {
					app.versions.sort {
						if $0.date != $1.date { return $0.date > $1.date }
						return RepoMaker.compareVersions($0.version, $1.version) == .orderedDescending
					}
				} label: {
					Label(String.localized("Sort Newest First"), systemImage: "arrow.up.arrow.down")
				}
			}
		} footer: {
			Text(verbatim: .localized("The first version is the latest one clients offer. Keep older versions below it for downgrades."))
		}
	}

	@ViewBuilder
	private func _versionEditor(_ version: Binding<RepoVersionEntry>) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack {
				Text(version.wrappedValue.version.isEmpty
					? String.localized("New Version")
					: String.localized("Version %@", arguments: version.wrappedValue.version))
					.font(.wasm(.headline))
				if app.versions.first?.id == version.wrappedValue.id {
					Text(verbatim: .localized("LATEST"))
						.font(.wasm(.caption2).bold())
						.padding(.horizontal, 6)
						.padding(.vertical, 2)
						.background(Color.green.opacity(0.18), in: Capsule())
						.foregroundStyle(.green)
				}
				Spacer()
				if app.versions.count > 1 {
					Button(role: .destructive) {
						app.versions.removeAll { $0.id == version.wrappedValue.id }
					} label: {
						Image(systemName: "trash")
					}
					.buttonStyle(.borderless)
					.accessibilityLabel(String.localized("Delete Version"))
				}
			}
			RepoMakerField(title: String.localized("Version"), text: version.version,
						   prompt: "1.0.0", autocapitalization: .never)
			RepoMakerField(title: String.localized("Build"), text: version.buildVersion,
						   prompt: String.localized("Optional"), autocapitalization: .never)
			RepoMakerField(title: String.localized("Download URL"), text: version.downloadURL,
						   prompt: "https://…/app.ipa", keyboard: .URL, autocapitalization: .never)
			HStack {
				RepoMakerField(title: String.localized("Size (bytes)"),
							   text: Binding(
								get: { version.wrappedValue.size > 0 ? "\(version.wrappedValue.size)" : "" },
								set: { version.wrappedValue.size = Int64($0.filter(\.isNumber)) ?? 0 }
							   ),
							   prompt: "0", keyboard: .numberPad, autocapitalization: .never)
				if version.wrappedValue.size > 0 {
					Text(version.wrappedValue.size.formattedFileSize)
						.font(.wasm(.caption))
						.foregroundStyle(.secondary)
				}
			}
			Button {
				Task { await _fetchSize(version) }
			} label: {
				HStack {
					Label(String.localized("Fetch Size From Link"), systemImage: "arrow.down.circle")
					if _fetchingVersionID == version.wrappedValue.id {
						Spacer()
						ProgressView()
					}
				}
			}
			.disabled(_fetchingVersionID != nil
				|| !RepoMaker.isValidWebURL(version.wrappedValue.downloadURL))
			DatePicker(String.localized("Release Date"), selection: version.date,
					   displayedComponents: [.date, .hourAndMinute])
			RepoMakerField(title: String.localized("Minimum iOS"), text: version.minOSVersion,
						   prompt: "16.0", autocapitalization: .never)
			VStack(alignment: .leading, spacing: 4) {
				Text(String.localized("What's New"))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
				TextEditor(text: version.localizedDescription)
					.frame(minHeight: 60)
			}
		}
		.padding(.vertical, 4)
	}

	private func _fetchSize(_ version: Binding<RepoVersionEntry>) async {
		_fetchingVersionID = version.wrappedValue.id
		defer { _fetchingVersionID = nil }
		guard let probe = await RepoMaker.probeIPA(version.wrappedValue.downloadURL),
			  probe.size > 0 else {
			Toast.error(String.localized("Could not read the size from that link. The server may not answer size requests."))
			return
		}
		version.wrappedValue.size = probe.size
		if let date = probe.date {
			version.wrappedValue.date = date
		}
		Toast.success(
			String.localized("Size set to %@", arguments: probe.size.formattedFileSize),
			systemImage: "checkmark.circle.fill")
	}
}

// MARK: - From Library

struct RepoMakerLibraryPickerSheet: View {
	let onPick: (RepoAppEntry) -> Void

	@Environment(\.dismiss) private var _dismiss
	@State private var _search = ""
	@State private var _apps: [AppInfoPresentable] = []

	private var _filtered: [AppInfoPresentable] {
		guard !_search.isEmpty else { return _apps }
		return _apps.filter {
			($0.name?.localizedCaseInsensitiveContains(_search) ?? false)
				|| ($0.identifier?.localizedCaseInsensitiveContains(_search) ?? false)
		}
	}

	var body: some View {
		NBNavigationView(String.localized("From Library")) {
			NBList(String.localized("From Library")) {
				NBSection(String.localized("Library Apps")) {
					if _filtered.isEmpty {
						Text(verbatim: .localized("No apps in your Library yet."))
							.foregroundStyle(.secondary)
					}
					ForEach(_filtered, id: \.uuid) { libraryApp in
						Button {
							onPick(RepoMaker.app(fromLibrary: libraryApp))
							_dismiss()
						} label: {
							HStack(spacing: 12) {
								Image(systemName: libraryApp.isSigned ? "checkmark.seal" : "shippingbox")
									.foregroundStyle(.secondary)
									.frame(width: 36, height: 36)
									.background(Color.secondary.opacity(0.12),
												in: RoundedRectangle(cornerRadius: 9, style: .continuous))
								VStack(alignment: .leading, spacing: 2) {
									Text(libraryApp.name ?? String.localized("Unknown"))
										.font(.wasm(.headline))
										.foregroundStyle(.primary)
										.lineLimit(1)
									Text(_detail(libraryApp))
										.font(.wasm(.caption))
										.foregroundStyle(.secondary)
										.lineLimit(1)
								}
								Spacer()
								Image(systemName: "plus.circle")
									.foregroundStyle(.secondary)
							}
						}
					}
				} footer: {
					Text(verbatim: .localized("Name, bundle ID, version and description are copied. You still add the icon URL and the hosted IPA link — a Library file is not a public download."))
				}
			}
			.searchable(text: $_search, prompt: Text(verbatim: .localized("Search Library")))
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Cancel")) { _dismiss() }
				}
			}
			.onAppear {
				_apps = Storage.shared.getAllApps()
					.sorted { ($0.name ?? "") < ($1.name ?? "") }
			}
		}
	}

	private func _detail(_ app: AppInfoPresentable) -> String {
		var parts: [String] = []
		if let version = app.version { parts.append("v\(version)") }
		if let identifier = app.originalIdentifier ?? app.identifier { parts.append(identifier) }
		return parts.joined(separator: " · ")
	}
}

// MARK: - From My Sources catalogs (multi-select)

struct RepoMakerCatalogAppPickerSheet: View {
	let onPick: ([RepoAppEntry]) -> Void

	@Environment(\.dismiss) private var _dismiss
	@ObservedObject private var _sourcesVM = SourcesViewModel.shared
	@State private var _search = ""
	@State private var _selected: Set<String> = []

	private struct Item: Identifiable {
		let repositoryName: String
		let app: ASRepository.App
		var id: String { "\(repositoryName)|\(app.currentUniqueId)" }
	}

	private var _items: [Item] {
		var items: [Item] = []
		for repository in _sourcesVM.sources.values {
			for app in repository.apps {
				if _search.isEmpty
					|| app.currentName.localizedCaseInsensitiveContains(_search)
					|| (app.id?.localizedCaseInsensitiveContains(_search) ?? false) {
					items.append(Item(repositoryName: repository.name ?? "", app: app))
				}
			}
		}
		return items.sorted { $0.app.currentName < $1.app.currentName }
	}

	var body: some View {
		NBNavigationView(String.localized("From My Sources")) {
			NBList(String.localized("From My Sources")) {
				NBSection(String.localized("Catalog Apps"),
						  secondary: _selected.isEmpty
							? nil : String.localized("%lld selected", arguments: _selected.count)) {
					if _items.isEmpty {
						Text(verbatim: .localized("No catalog apps loaded yet. Open the Sources tab once so catalogs load, then come back."))
							.foregroundStyle(.secondary)
					}
					ForEach(_items) { item in
						Button {
							if _selected.contains(item.id) {
								_selected.remove(item.id)
							} else {
								_selected.insert(item.id)
							}
						} label: {
							HStack(spacing: 12) {
								RepoMakerIcon(urlString: item.app.iconURL?.absoluteString ?? "")
								VStack(alignment: .leading, spacing: 2) {
									Text(item.app.currentName)
										.font(.wasm(.headline))
										.foregroundStyle(.primary)
										.lineLimit(1)
									Text(_detail(item))
										.font(.wasm(.caption))
										.foregroundStyle(.secondary)
										.lineLimit(1)
								}
								Spacer()
								Image(systemName: _selected.contains(item.id)
									? "checkmark.circle.fill" : "circle")
									.foregroundStyle(_selected.contains(item.id)
										? Color.accentColor : Color.secondary)
							}
						}
					}
				} footer: {
					Text(verbatim: .localized("Picked apps are copied with their icon, screenshots, versions and download links. Only add apps you have the right to redistribute."))
				}
			}
			.searchable(text: $_search, prompt: Text(verbatim: .localized("Search all sources")))
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Cancel")) { _dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(String.localized("Add")) {
						let picked = _items
							.filter { _selected.contains($0.id) }
							.map { RepoMaker.app(from: $0.app) }
						onPick(picked)
						_dismiss()
					}
					.disabled(_selected.isEmpty)
				}
			}
		}
	}

	private func _detail(_ item: Item) -> String {
		var parts: [String] = []
		if let version = item.app.currentVersion { parts.append("v\(version)") }
		if !item.repositoryName.isEmpty { parts.append(item.repositoryName) }
		return parts.joined(separator: " · ")
	}
}

// MARK: - From GitHub releases

struct RepoMakerGitHubSheet: View {
	let onPick: ([RepoAppEntry]) -> Void

	@Environment(\.dismiss) private var _dismiss
	@State private var _input = ""
	@State private var _isLoading = false
	@State private var _error: String?
	@State private var _found: [RepoAppEntry] = []
	@State private var _selected: Set<UUID> = []

	var body: some View {
		NBNavigationView(String.localized("From GitHub Releases")) {
			NBList(String.localized("From GitHub Releases")) {
				NBSection(String.localized("Repository")) {
					TextField(String.localized("owner/repo or github.com link"), text: $_input)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
					if let clipboard = UIPasteboard.general.string,
					   clipboard.contains("github.com"), _input.isEmpty {
						Button(String.localized("Paste From Clipboard"), systemImage: "doc.on.clipboard") {
							_input = clipboard
						}
					}
					if let _error {
						Label(_error, systemImage: "exclamationmark.triangle.fill")
							.foregroundStyle(.red)
							.font(.wasm(.caption))
					}
					Button {
						Task { await _load() }
					} label: {
						HStack {
							Label(String.localized("Find IPA Releases"), systemImage: "magnifyingglass")
							if _isLoading { Spacer(); ProgressView() }
						}
					}
					.disabled(_isLoading || _input.trimmingCharacters(in: .whitespaces).isEmpty)
				} footer: {
					Text(verbatim: .localized("Every .ipa asset from the last 20 releases becomes an app with its version history, sizes and release notes. Check the bundle ID and icon afterwards — GitHub does not provide them."))
				}
				if !_found.isEmpty {
					NBSection(String.localized("Found Apps")) {
						ForEach(_found) { entry in
							Button {
								if _selected.contains(entry.id) {
									_selected.remove(entry.id)
								} else {
									_selected.insert(entry.id)
								}
							} label: {
								HStack(spacing: 12) {
									RepoMakerIcon(urlString: entry.iconURL)
									VStack(alignment: .leading, spacing: 2) {
										Text(entry.name)
											.font(.wasm(.headline))
											.foregroundStyle(.primary)
											.lineLimit(1)
										Text(String.localized("%lld versions · latest v%@",
															  arguments: entry.versions.count,
															  entry.latestVersion?.version ?? "?"))
											.font(.wasm(.caption))
											.foregroundStyle(.secondary)
									}
									Spacer()
									Image(systemName: _selected.contains(entry.id)
										? "checkmark.circle.fill" : "circle")
										.foregroundStyle(_selected.contains(entry.id)
											? Color.accentColor : Color.secondary)
								}
							}
						}
					}
				}
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Cancel")) { _dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(String.localized("Add")) {
						onPick(_found.filter { _selected.contains($0.id) })
						_dismiss()
					}
					.disabled(_selected.isEmpty)
				}
			}
		}
	}

	private func _load() async {
		_error = nil
		_isLoading = true
		defer { _isLoading = false }
		do {
			_found = try await RepoMaker.appsFromGitHub(_input)
			_selected = Set(_found.map(\.id))
			if _found.isEmpty {
				_error = String.localized("No .ipa assets found in that repository's releases.")
			}
		} catch {
			_error = error.localizedDescription
		}
	}
}

// MARK: - From IPA link

struct RepoMakerIPALinkSheet: View {
	let onPick: (RepoAppEntry) -> Void

	@Environment(\.dismiss) private var _dismiss
	@State private var _input = ""
	@State private var _isLoading = false
	@State private var _error: String?

	var body: some View {
		NBNavigationView(String.localized("From IPA Link")) {
			NBList(String.localized("From IPA Link")) {
				NBSection(String.localized("IPA Download URL")) {
					TextField(String.localized("https://…/app.ipa"), text: $_input)
						.keyboardType(.URL)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
					if let clipboard = UIPasteboard.general.string,
					   RepoMaker.isValidWebURL(clipboard), _input.isEmpty {
						Button(String.localized("Paste From Clipboard"), systemImage: "doc.on.clipboard") {
							_input = clipboard
						}
					}
					if let _error {
						Label(_error, systemImage: "exclamationmark.triangle.fill")
							.foregroundStyle(.red)
							.font(.wasm(.caption))
					}
					Button {
						Task { await _add() }
					} label: {
						HStack {
							Label(String.localized("Add App"), systemImage: "plus.circle.fill")
							if _isLoading { Spacer(); ProgressView() }
						}
					}
					.disabled(_isLoading || !RepoMaker.isValidWebURL(_input))
				} footer: {
					Text(verbatim: .localized("The app name and version are guessed from the file name, and the size and date are read from the server. You fill in the bundle ID and icon next."))
				}
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Cancel")) { _dismiss() }
				}
			}
		}
	}

	private func _add() async {
		_error = nil
		_isLoading = true
		defer { _isLoading = false }
		let urlString = _input.trimmingCharacters(in: .whitespacesAndNewlines)
		let probe = await RepoMaker.probeIPA(urlString)
		var entry = RepoAppEntry()
		let filename = probe?.filename.isEmpty == false
			? probe!.filename
			: (URL(string: urlString)?.lastPathComponent ?? "")
		let base = filename.lowercased().hasSuffix(".ipa")
			? String(filename.dropLast(4)) : filename
		// "MyApp_1.2.3" / "MyApp-v1.2" -> name + version
		let separators = CharacterSet(charactersIn: "_- ")
		let parts = base.components(separatedBy: separators).filter { !$0.isEmpty }
		var versionNumber = ""
		var nameParts = parts
		if let last = parts.last {
			let stripped = last.lowercased().hasPrefix("v") ? String(last.dropFirst()) : last
			if stripped.first?.isNumber == true, stripped.contains(".") {
				versionNumber = stripped
				nameParts = Array(parts.dropLast())
			}
		}
		entry.name = nameParts.joined(separator: " ")
		var version = RepoVersionEntry()
		version.version = versionNumber
		version.downloadURL = urlString
		version.size = probe?.size ?? 0
		version.date = probe?.date ?? Date()
		entry.versions = [version]
		onPick(entry)
		_dismiss()
	}
}
