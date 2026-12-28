//
//  SearchTabView.swift
//  RyukSign
//
//  Optional Search tab (off by default, enable in Settings > Tab Bar).
//  Real search across everything RyukSign knows about:
//  - source apps by name, bundle ID, developer and category (ranked,
//    multi-token), with scope/category/source filters and sorting
//  - the sources themselves (tappable, opens the source)
//  - the Library (signed/imported apps)
//  - Telegram channels and files across every joined channel/group
//    (TelegramFilesModel.searchFiles)
//  Recent searches are kept and offered when the field is empty.
//
//  Perf: the app index is built once per catalog change off the main
//  thread with pre-lowercased fields; keystrokes are debounced and the
//  scan itself runs detached with cancellation, capped for scrolling.
//

import SwiftUI
import CoreData
import AltSourceKit
import NukeUI
import NimbleExtensions

struct SearchTabView: View {
	@ObservedObject private var _sourcesVM = SourcesViewModel.shared
	@ObservedObject private var _telegram = TelegramFilesModel.shared

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
	) private var _sources: FetchedResults<AltSource>

	@State private var _query = ""
	/// The debounced query the visible results belong to.
	@State private var _appliedQuery = ""
	@State private var _scope: Scope = .all
	@State private var _category: String?
	@State private var _sourceKey: String?
	@State private var _sort: Sort = .relevance

	@State private var _index: [Entry] = []
	@State private var _indexVersion = 0
	@State private var _categories: [CategoryCount] = []
	@State private var _library: [LibraryEntry] = []

	@State private var _appResults: [Entry] = []
	@State private var _sourceResults: [SourceEntry] = []
	@State private var _libraryResults: [LibraryEntry] = []
	@State private var _isSearching = false

	@State private var _telegramFileResults: [TelegramChatFile] = []
	@State private var _isSearchingTelegram = false
	@State private var _recents: [String] = []
	@State private var _librarySheet: LibrarySheet?
	/// Single app-detail push from Search. A NavigationLink in a
	/// List with a simultaneous TapGesture can activate more than
	/// once, stacking identical detail pages (the triple back
	/// buttons); one explicit selection can only push once.
	@State private var _selectedEntry: Entry?
	@State private var _showSelectedEntry = false

	private enum Scope: String, CaseIterable, Sendable {
		case all, apps, sources, library, telegram

		var title: String {
			switch self {
			case .all: .localized("All")
			case .apps: .localized("Apps")
			case .sources: .localized("Sources")
			case .library: .localized("Library")
			case .telegram: .localized("Telegram")
			}
		}
	}

	private enum Sort: String, CaseIterable, Sendable {
		case relevance, name, updated

		var title: String {
			switch self {
			case .relevance: .localized("Relevance")
			case .name: .localized("Name")
			case .updated: .localized("Recently Updated")
			}
		}
	}

	private struct Entry: Identifiable, Sendable {
		let source: ASRepository
		let app: ASRepository.App
		let id: String
		/// AltSource.identifier (or URL) the app came from, for filters
		/// and for resolving the AltSource again on the main actor.
		let sourceKey: String
		let sourceName: String
		let name: String
		let bundleID: String?
		let developer: String?
		let category: String?
		let version: String?
		let date: Date?
		// Pre-lowercased search fields, built once with the index.
		let nameLower: String
		let bundleLower: String
		let developerLower: String
		let categoryLower: String
		let sourceLower: String
	}

	private struct SourceEntry: Identifiable, Sendable {
		let key: String
		let name: String
		let subtitle: String?
		let iconURL: URL?
		let appCount: Int
		let haystack: String
		var id: String { key }
	}

	private struct LibraryEntry: Identifiable, Sendable {
		let uuid: String
		let name: String
		let identifier: String?
		let version: String?
		let isSigned: Bool
		let haystack: String
		var id: String { uuid }
	}

	private struct CategoryCount: Identifiable, Sendable {
		let name: String
		let count: Int
		var id: String { name }
	}

	private struct LibrarySheet: Identifiable {
		let id: String
	}

	private struct SearchKey: Equatable {
		let query: String
		let scope: Scope
		let category: String?
		let sourceKey: String?
		let sort: Sort
		let indexVersion: Int
	}

	private static let _recentsKey = "RyukSign.search.recents"
	private static let _maxResults = 80

	private var _sourcesKey: Int {
		var hasher = Hasher()
		for (alt, repo) in _sourcesVM.sources {
			hasher.combine(alt.identifier)
			hasher.combine(repo.apps.count)
			hasher.combine(repo.apps.first?.currentVersion)
		}
		return hasher.finalize()
	}

	private var _trimmedQuery: String {
		_query.trimmingCharacters(in: .whitespaces)
	}

	var body: some View {
		NavigationStack {
			List {
				_filterBar
					.listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
					.listRowSeparator(.hidden)

				if _appliedQuery.isEmpty {
					_emptyQuerySections
				} else {
					_resultSections
				}
			}
			.listStyle(.plain)
			.navigationDestination(isPresented: $_showSelectedEntry) {
				if let entry = _selectedEntry {
					SourceAppsDetailView(source: entry.source, app: entry.app)
				}
			}
			.navigationTitle(.localized("Search"))
			.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .always),
						prompt: .localized("Apps, bundle IDs, developers…"))
			.onSubmit(of: .search) { _saveRecent(_trimmedQuery) }
			.sheet(item: $_librarySheet) { sheet in
				if let app = Storage.shared.app(withUuid: sheet.id) {
					LibraryInfoView(app: app)
				}
			}
			.task {
				_recents = UserDefaults.standard.stringArray(forKey: Self._recentsKey) ?? []
				_refreshLibrary()
				await _sourcesVM.fetchSources(Array(_sources))
			}
			.task(id: _sourcesKey) { await _rebuildIndex() }
			.task(id: SearchKey(query: _trimmedQuery, scope: _scope, category: _category,
								sourceKey: _sourceKey, sort: _sort, indexVersion: _indexVersion)) {
				await _debouncedSearch()
			}
			.task(id: _appliedQuery + "|" + _scope.rawValue + "|" + String(_telegram.isConnected)) {
				await _searchTelegramFiles()
			}
		}
	}

	// MARK: - Filter bar

	@ViewBuilder
	private var _filterBar: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 8) {
				ForEach(Scope.allCases, id: \.self) { scope in
					_chip(scope.title, selected: _scope == scope) { _scope = scope }
				}

				Divider().frame(height: 20)

				Menu {
					Button(.localized("All Categories")) { _category = nil }
					ForEach(_categories) { category in
						Button {
							_category = category.name
							if _scope != .all { _scope = .apps }
						} label: {
							if _category == category.name {
								Label("\(category.name) (\(category.count))", systemImage: "checkmark")
							} else {
								Text("\(category.name) (\(category.count))")
							}
						}
					}
				} label: {
					_menuLabel(_category ?? .localized("Category"), active: _category != nil)
				}

				Menu {
					Button(.localized("All Sources")) { _sourceKey = nil }
					ForEach(Array(_sources), id: \.objectID) { alt in
						Button {
							_sourceKey = _key(for: alt)
							if _scope != .all { _scope = .apps }
						} label: {
							if _sourceKey == _key(for: alt) {
								Label(alt.name ?? .localized("Unknown"), systemImage: "checkmark")
							} else {
								Text(alt.name ?? .localized("Unknown"))
							}
						}
					}
				} label: {
					_menuLabel(_selectedSourceName ?? .localized("Source"), active: _sourceKey != nil)
				}

				Menu {
					ForEach(Sort.allCases, id: \.self) { sort in
						Button { _sort = sort } label: {
							if _sort == sort {
								Label(sort.title, systemImage: "checkmark")
							} else {
								Text(sort.title)
							}
						}
					}
				} label: {
					_menuLabel(_sort.title, active: _sort != .relevance)
				}
			}
			.padding(.vertical, 2)
		}
	}

	private var _selectedSourceName: String? {
		guard let _sourceKey else { return nil }
		return _sources.first { _key(for: $0) == _sourceKey }?.name
	}

	private func _key(for alt: AltSource) -> String {
		alt.identifier ?? alt.sourceURL?.absoluteString ?? ""
	}

	private func _chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Text(title)
				.font(.subheadline.weight(.semibold))
				.padding(.horizontal, 12)
				.padding(.vertical, 6)
				.background(selected ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
				.foregroundStyle(selected ? Color.white : Color.primary)
		}
		.buttonStyle(.plain)
	}

	private func _menuLabel(_ title: String, active: Bool) -> some View {
		HStack(spacing: 4) {
			Text(title).lineLimit(1)
			Image(systemName: "chevron.down").font(.caption2.bold())
		}
		.font(.subheadline.weight(.semibold))
		.padding(.horizontal, 12)
		.padding(.vertical, 6)
		.background(active ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.15), in: Capsule())
		.foregroundStyle(active ? Color.accentColor : Color.primary)
	}

	// MARK: - Empty query

	@ViewBuilder
	private var _emptyQuerySections: some View {
		if !_recents.isEmpty {
			Section {
				ForEach(_recents, id: \.self) { recent in
					Button {
						_query = recent
					} label: {
						Label(recent, systemImage: "clock.arrow.circlepath")
							.foregroundStyle(.primary)
					}
				}
				.onDelete { offsets in
					_recents.remove(atOffsets: offsets)
					UserDefaults.standard.set(_recents, forKey: Self._recentsKey)
				}
			} header: {
				HStack {
					Text(.localized("Recent Searches"))
					Spacer()
					Button(.localized("Clear")) {
						_recents = []
						UserDefaults.standard.removeObject(forKey: Self._recentsKey)
					}
					.font(.caption.bold())
					.textCase(nil)
				}
			}
		}

		if !_categories.isEmpty {
			Section(.localized("Browse Categories")) {
				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 8) {
						ForEach(Array(_categories.prefix(20))) { category in
							_chip(category.name, selected: false) {
								_category = category.name
								_scope = .apps
								// A category-only browse still needs a query
								// to leave the empty state; the category name
								// itself matches every app in it.
								_query = category.name
							}
						}
					}
					.padding(.vertical, 2)
				}
				.listRowSeparator(.hidden)
			}
		}

		Section {
			Label(.localized("Search every app in your sources, your Library and Telegram — by name, bundle ID, developer or category."),
				  systemImage: "magnifyingglass")
				.foregroundStyle(.secondary)
		}
	}

	// MARK: - Results

	@ViewBuilder
	private var _resultSections: some View {
		if _scope == .all || _scope == .apps {
			if !_appResults.isEmpty {
				Section(String(format: .localized("%d results"), _appResults.count)) {
					ForEach(_appResults) { entry in
						Button {
							guard !_showSelectedEntry else { return }
							_saveRecent(_appliedQuery)
							_selectedEntry = entry
							_showSelectedEntry = true
						} label: {
							HStack {
								_appRow(entry)
								Spacer()
								Image(systemName: "chevron.right")
									.font(.caption.bold())
									.foregroundStyle(.tertiary)
							}
							.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
					}
				}
			}
		}

		if _scope == .all || _scope == .sources {
			if !_sourceResults.isEmpty {
				Section(.localized("Sources")) {
					ForEach(_sourceResults) { source in
						if let alt = _sources.first(where: { _key(for: $0) == source.key }) {
							NavigationLink {
								SourceAppsView(
									object: [alt],
									viewModel: _sourcesVM,
									onRefresh: {
										await _sourcesVM.fetchSources(Array(_sources), refresh: true)
									}
								)
							} label: {
								_sourceRow(source)
							}
						} else {
							_sourceRow(source)
						}
					}
				}
			}
		}

		if _scope == .all || _scope == .library {
			if !_libraryResults.isEmpty {
				Section(.localized("Library")) {
					ForEach(_libraryResults) { entry in
						Button {
							_saveRecent(_appliedQuery)
							_librarySheet = LibrarySheet(id: entry.uuid)
						} label: {
							HStack(spacing: 12) {
								_placeholder(48)
								VStack(alignment: .leading, spacing: 2) {
									Text(entry.name).font(.headline).lineLimit(1)
									Text([entry.identifier, entry.version.map { "v\($0)" },
										  entry.isSigned ? .localized("Signed") : .localized("Imported")]
										.compactMap { $0 }.joined(separator: " · "))
										.font(.caption).foregroundStyle(.secondary).lineLimit(1)
								}
								Spacer()
								Image(systemName: "chevron.right")
									.font(.caption.bold()).foregroundStyle(.tertiary)
							}
							.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
					}
				}
			}
		}

		if _scope == .all || _scope == .telegram {
			_telegramSections
		}

		if _isSearching {
			HStack {
				ProgressView()
				Text(.localized("Searching…")).foregroundStyle(.secondary)
			}
		} else if _appResults.isEmpty && _sourceResults.isEmpty && _libraryResults.isEmpty
			&& (_scope == .apps || _scope == .sources || _scope == .library
				|| (_scope == .all && _telegramMatches.isEmpty && _telegramFileMatches.isEmpty)) {
			Section {
				Label(.localized("No results. Try a name, bundle ID, developer or category."),
					  systemImage: "magnifyingglass")
					.foregroundStyle(.secondary)
			}
		}
	}

	private func _appRow(_ entry: Entry) -> some View {
		HStack(spacing: 12) {
			_icon(entry.app.iconURL, size: 48)
			VStack(alignment: .leading, spacing: 2) {
				Text(entry.name).font(.headline).lineLimit(1)
				Text(_appSubtitle(entry))
					.font(.caption).foregroundStyle(.secondary).lineLimit(1)
				if let bundleID = entry.bundleID {
					Text(bundleID)
						.font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
				}
			}
		}
	}

	private func _appSubtitle(_ entry: Entry) -> String {
		[entry.sourceName,
		 entry.developer,
		 entry.category?.capitalized,
		 entry.version.map { "v\($0)" }]
			.compactMap { $0 }
			.filter { !$0.isEmpty }
			.joined(separator: " · ")
	}

	private func _sourceRow(_ source: SourceEntry) -> some View {
		HStack(spacing: 12) {
			_icon(source.iconURL, size: 40)
			VStack(alignment: .leading, spacing: 2) {
				Text(source.name).font(.headline).lineLimit(1)
				Text(source.subtitle ?? String(format: .localized("%d apps"), source.appCount))
					.font(.caption).foregroundStyle(.secondary).lineLimit(1)
			}
		}
	}

	// MARK: - Telegram
	//
	// Channels come from TelegramFilesModel.shared.chats (cached + live).
	// Files use the model's global searchFiles (every joined channel and
	// group, never private chats), driven by the already-debounced
	// applied query so TDLib sees at most one search per pause in typing.
	// When Telegram isn't connected, matches fall back to the currently
	// open channel's files (`model.files`), if any.

	private var _telegramMatches: [TelegramChatSummary] {
		let q = _appliedQuery.lowercased()
		guard !q.isEmpty else { return [] }
		return _telegram.chats
			.filter { $0.title.lowercased().contains(q) }
			.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
			.prefix(20).map { $0 }
	}

	private var _telegramFileMatches: [TelegramChatFile] {
		Array(_telegramFileResults.prefix(20))
	}

	private func _searchTelegramFiles() async {
		let query = _appliedQuery
		guard !query.isEmpty, _scope == .all || _scope == .telegram else {
			_telegramFileResults = []
			return
		}
		guard _telegram.isConnected else {
			let q = query.lowercased()
			_telegramFileResults = _telegram.files.filter {
				$0.filename.lowercased().contains(q)
			}
			return
		}
		// A 1-character query is near-useless against TDLib; wait for more.
		guard query.count > 1 else { _telegramFileResults = []; return }
		_isSearchingTelegram = true
		defer { _isSearchingTelegram = false }
		do {
			let page = try await _telegram.searchFiles(
				query: query, channelOffset: "", groupOffset: "")
			guard !Task.isCancelled, _appliedQuery == query else { return }
			_telegramFileResults = page.files
		} catch {
			guard !Task.isCancelled else { return }
			_telegramFileResults = []
		}
	}

	@ViewBuilder
	private var _telegramSections: some View {
		if !_telegramMatches.isEmpty {
			Section(.localized("Telegram Channels")) {
				ForEach(_telegramMatches) { chat in
					NavigationLink {
						TelegramChatFilesView(chat: chat)
					} label: {
						HStack(spacing: 12) {
							Image(systemName: chat.isChannel ? "megaphone.fill" : "person.2.fill")
								.foregroundStyle(.cyan)
								.frame(width: 40, height: 40)
								.background(Color.cyan.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
							VStack(alignment: .leading, spacing: 2) {
								Text(chat.title).font(.headline).lineLimit(1)
								Text(chat.isChannel ? .localized("Channel") : .localized("Group"))
									.font(.caption).foregroundStyle(.secondary)
							}
						}
					}
				}
			}
		}

		if !_telegramFileMatches.isEmpty {
			Section(.localized("Telegram Files")) {
				ForEach(_telegramFileMatches, id: \.uniqueKey) { file in
					HStack(spacing: 12) {
						Image(systemName: "doc.fill")
							.foregroundStyle(.cyan)
							.frame(width: 40, height: 40)
							.background(Color.cyan.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
						VStack(alignment: .leading, spacing: 2) {
							Text(file.filename).font(.subheadline).lineLimit(1)
							Text([file.chatTitle.isEmpty
									? _telegram.chats.first { $0.id == file.chatId }?.title
									: file.chatTitle,
								  file.size.formattedByteCount]
								.compactMap { $0 }.joined(separator: " · "))
								.font(.caption).foregroundStyle(.secondary).lineLimit(1)
						}
						Spacer()
						Button(.localized("Download")) {
							_saveRecent(_appliedQuery)
							Task { await _telegram.downloadAndImport(file) }
						}
						.buttonStyle(.bordered)
						.controlSize(.small)
					}
				}
			}
		}

		if _scope == .telegram && _telegramMatches.isEmpty && _telegramFileMatches.isEmpty && !_isSearching {
			Section {
				if _telegram.isConnected || !_telegram.chats.isEmpty {
					Label(.localized("No Telegram channels or files match."),
						  systemImage: "paperplane")
						.foregroundStyle(.secondary)
				} else {
					NavigationLink {
						TelegramFilesView()
					} label: {
						Label(.localized("Connect Telegram to search its channels and files"),
							  systemImage: "paperplane")
					}
				}
			}
		}
	}

	// MARK: - Index + search

	private func _refreshLibrary() {
		_library = Storage.shared.getAllApps().compactMap { app in
			guard let uuid = app.uuid else { return nil }
			let name = app.name ?? app.identifier ?? .localized("Unknown")
			return LibraryEntry(
				uuid: uuid,
				name: name,
				identifier: app.identifier,
				version: app.version,
				isSigned: app.isSigned,
				haystack: [name, app.identifier, app.originalIdentifier]
					.compactMap { $0 }.joined(separator: " ").lowercased()
			)
		}
	}

	private func _rebuildIndex() async {
		// Snapshot Sendable values on the main actor; AltSource objects
		// themselves never leave it.
		let pairs: [(key: String, repo: ASRepository)] = _sourcesVM.sources.map {
			(_key(for: $0.key), $0.value)
		}
		let built = await Task.detached(priority: .userInitiated) { () -> ([Entry], [(String, Int)]) in
			var out: [Entry] = []
			out.reserveCapacity(pairs.reduce(0) { $0 + $1.repo.apps.count })
			var categoryCounts: [String: Int] = [:]
			for (key, repo) in pairs {
				let sourceName = repo.name ?? ""
				let sourceLower = sourceName.lowercased()
				for app in repo.apps {
					if let category = app.category, !category.isEmpty {
						categoryCounts[category.capitalized, default: 0] += 1
					}
					out.append(Entry(
						source: repo, app: app,
						id: key + "/" + app.currentUniqueId,
						sourceKey: key,
						sourceName: sourceName,
						name: app.currentName,
						bundleID: app.id,
						developer: app.developer,
						category: app.category,
						version: app.currentVersion,
						date: app.currentDate?.date,
						nameLower: app.currentName.lowercased(),
						bundleLower: (app.id ?? "").lowercased(),
						developerLower: (app.developer ?? "").lowercased(),
						categoryLower: (app.category ?? "").lowercased(),
						sourceLower: sourceLower))
				}
			}
			let categories = categoryCounts
				.map { ($0.key, $0.value) }
				.sorted { $0.1 > $1.1 }
			return (out, Array(categories.prefix(30)))
		}.value
		guard !Task.isCancelled else { return }
		_index = built.0
		_categories = built.1.map { CategoryCount(name: $0.0, count: $0.1) }
		_indexVersion += 1
		_refreshLibrary()
	}

	private func _debouncedSearch() async {
		let query = _trimmedQuery
		guard !query.isEmpty else {
			_appliedQuery = ""
			_appResults = []
			_sourceResults = []
			_libraryResults = []
			_isSearching = false
			return
		}
		// Debounce: .task(id:) cancels this on the next keystroke/filter
		// change, so the scan below only runs once typing settles.
		try? await Task.sleep(nanoseconds: 250_000_000)
		guard !Task.isCancelled else { return }

		_isSearching = true
		let index = _index
		let library = _library
		let category = _category
		let sourceKey = _sourceKey
		let sort = _sort
		let sourceEntries: [SourceEntry] = _sourcesVM.sources.map { alt, repo in
			SourceEntry(
				key: _key(for: alt),
				name: alt.name ?? repo.name ?? .localized("Unknown"),
				subtitle: repo.subtitle,
				iconURL: repo.currentIconURL ?? alt.iconURL,
				appCount: repo.apps.count,
				haystack: [alt.name, repo.name, repo.subtitle, repo.description]
					.compactMap { $0 }.joined(separator: " ").lowercased()
			)
		}

		let results = await Task.detached(priority: .userInitiated) {
			Self._search(query: query, index: index, sources: sourceEntries,
						 library: library, category: category,
						 sourceKey: sourceKey, sort: sort)
		}.value
		guard !Task.isCancelled else { return }
		_appliedQuery = query
		_appResults = results.apps
		_sourceResults = results.sources
		_libraryResults = results.library
		_isSearching = false
	}

	/// Ranked multi-token search: every token must match somewhere, with
	/// name matches weighted far above bundle ID / developer / category /
	/// source matches so exact apps float to the top.
	nonisolated private static func _search(
		query: String,
		index: [Entry],
		sources: [SourceEntry],
		library: [LibraryEntry],
		category: String?,
		sourceKey: String?,
		sort: Sort
	) -> (apps: [Entry], sources: [SourceEntry], library: [LibraryEntry]) {
		var tokens = query.lowercased()
			.split(whereSeparator: { $0.isWhitespace })
			.map(String.init)
		guard !tokens.isEmpty else { return ([], [], []) }
		// Category browse sets the query to the category name itself
		// (possibly multi-word, e.g. "Health & Fitness"); those tokens
		// are already enforced by the category filter, so drop them
		// instead of requiring every app to contain "&".
		if let category {
			let categoryLower = category.lowercased()
			tokens = tokens.filter { !categoryLower.contains($0) }
		}
		let browsingFilterOnly = tokens.isEmpty

		var scored: [(entry: Entry, score: Int)] = []
		for entry in index {
			if let category, entry.category?.capitalized != category { continue }
			if let sourceKey, entry.sourceKey != sourceKey { continue }
			var score = 0
			var matchedAll = true
			for token in tokens {
				if entry.nameLower == token { score += 100 }
				else if entry.nameLower.hasPrefix(token) { score += 60 }
				else if entry.nameLower.contains(token) { score += 40 }
				else if entry.bundleLower.contains(token) { score += 25 }
				else if entry.developerLower.contains(token) { score += 15 }
				else if entry.categoryLower.contains(token) { score += 10 }
				else if entry.sourceLower.contains(token) { score += 5 }
				else { matchedAll = false; break }
			}
			if matchedAll { scored.append((entry, score)) }
		}

		switch sort {
		case .relevance:
			scored.sort {
				if $0.score != $1.score { return $0.score > $1.score }
				return $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending
			}
		case .name:
			scored.sort {
				$0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending
			}
		case .updated:
			scored.sort { ($0.entry.date ?? .distantPast) > ($1.entry.date ?? .distantPast) }
		}

		// A filter-only browse (no remaining tokens) lists apps in the
		// category; it shouldn't dump every source/Library app too.
		let matchedSources = browsingFilterOnly ? [] : sources
			.filter { source in tokens.allSatisfy { source.haystack.contains($0) } }
			.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

		let matchedLibrary = browsingFilterOnly ? [] : library
			.filter { entry in tokens.allSatisfy { entry.haystack.contains($0) } }
			.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

		return (
			Array(scored.prefix(_maxResults).map(\.entry)),
			Array(matchedSources.prefix(20)),
			Array(matchedLibrary.prefix(20))
		)
	}

	private func _saveRecent(_ query: String) {
		let trimmed = query.trimmingCharacters(in: .whitespaces)
		guard trimmed.count >= 2 else { return }
		_recents.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
		_recents.insert(trimmed, at: 0)
		_recents = Array(_recents.prefix(10))
		UserDefaults.standard.set(_recents, forKey: Self._recentsKey)
	}

	// MARK: - Icons

	@ViewBuilder
	private func _icon(_ url: URL?, size: CGFloat) -> some View {
		if let url {
			LazyImage(url: url) { state in
				if let image = state.image {
					image.resizable().scaledToFill()
				} else {
					_placeholder(size)
				}
			}
			.processors([.resize(width: size * 3)])
			.frame(width: size, height: size)
			.clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
		} else {
			_placeholder(size)
		}
	}

	private func _placeholder(_ size: CGFloat) -> some View {
		ZStack {
			RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
				.fill(Color.secondary.opacity(0.18))
			Image(systemName: "app.dashed").foregroundStyle(.secondary)
		}
		.frame(width: size, height: size)
	}
}
