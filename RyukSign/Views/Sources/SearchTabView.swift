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
//  Design C "Glass Spotlight" (picked 2026-12-29): aurora
//  background, floating glass result cards, scope chips,
//  and the search field floating at the bottom above the tab
//  bar like iOS 26 search. Aurora is static gradients only
//  (no live blur/animation) so scrolling stays light.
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
	@Environment(\.colorScheme) private var _colorScheme
	@Environment(\.verticalSizeClass) private var _verticalSizeClass
	private var _isLandscape: Bool { _verticalSizeClass == .compact }
	@FocusState private var _searchFocused: Bool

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
	@State private var _pullRefresh = HomePullRefreshModel()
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
		/// Newest real matching apps carrying an icon, for the
		/// Home-design category tile (same two tilted icons).
		let icons: [Entry]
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
			ZStack {
				_auroraBackground
				ScrollView {
					LazyVStack(alignment: .leading, spacing: 14) {
						WasmPullMarker(model: _pullRefresh, space: "wasmSearchScroll")
						_filterBar
						if _appliedQuery.isEmpty {
							_emptyQuerySections
						} else {
							_resultSections
						}
					}
					.padding(.horizontal, 16)
					.padding(.top, _isLandscape ? 14 : 6)
					.padding(.bottom, _isLandscape ? 84 : 20)
				}
				.scrollDismissesKeyboard(.interactively)
				.wasmPullRefresh(model: _pullRefresh, space: "wasmSearchScroll") {
					_refreshLibrary()
					await _sourcesVM.fetchSources(Array(_sources), refresh: true)
					await _rebuildIndex()
					await _searchTelegramFiles()
				}
			}
			.safeAreaInset(edge: .bottom) { _bottomSearchBar }
			.navigationDestination(isPresented: $_showSelectedEntry) {
				if let entry = _selectedEntry {
					SourceAppsDetailView(source: entry.source, app: entry.app)
				}
			}
			.navigationTitle(String.localized("Search"))
			.navigationBarTitleDisplayMode(_isLandscape ? .inline : .large)
			.toolbarBackground(.hidden, for: .navigationBar)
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

	// MARK: - Glass Spotlight chrome

	/// Static aurora: indigo glow up top melting into a deep
	/// green at the bottom (pastel in light mode). Gradients
	/// only — no blur pass, nothing animating — so the cards
	/// float over colour without costing scroll frames.
	private var _auroraBackground: some View {
		let dark = _colorScheme == .dark
		return ZStack {
			LinearGradient(
				colors: dark
					? [Color(red: 0.16, green: 0.13, blue: 0.38),
					   Color(red: 0.05, green: 0.05, blue: 0.14),
					   Color(red: 0.02, green: 0.10, blue: 0.07)]
					: [Color(red: 0.86, green: 0.84, blue: 0.98),
					   Color(red: 0.95, green: 0.97, blue: 0.99),
					   Color(red: 0.82, green: 0.95, blue: 0.88)],
				startPoint: .top, endPoint: .bottom)
			RadialGradient(
				colors: [Color(red: 0.35, green: 0.30, blue: 0.95).opacity(dark ? 0.45 : 0.28), .clear],
				center: .topTrailing, startRadius: 0, endRadius: 420)
			RadialGradient(
				colors: [Color(red: 0.10, green: 0.75, blue: 0.55).opacity(dark ? 0.32 : 0.22), .clear],
				center: .bottomLeading, startRadius: 0, endRadius: 460)
		}
		.ignoresSafeArea()
	}

	/// The search field floating above the tab bar: native
	/// glass at normal system search-field size (44pt).
	/// safeAreaInset keeps it clear of the tab bar and
	/// lifts it with the keyboard.
	private var _bottomSearchBar: some View {
		HStack(spacing: 10) {
			Image(systemName: "magnifyingglass")
				.font(.wasm(.body).weight(.semibold))
				.foregroundStyle(.secondary)
			TextField(String.localized("Apps, bundle IDs, developers…"), text: $_query)
				.font(.wasm(.body))
				.focused($_searchFocused)
				.submitLabel(.search)
				.autocorrectionDisabled()
				.textInputAutocapitalization(.never)
				.onSubmit { _saveRecent(_trimmedQuery) }
			if !_query.isEmpty {
				Button {
					_query = ""
					_searchFocused = true
				} label: {
					Image(systemName: "xmark.circle.fill")
						.foregroundStyle(.secondary)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(String.localized("Clear"))
			}
		}
		.padding(.horizontal, 14)
		.frame(height: 44)
		// Native iPhone glass: real iOS 26 clear
		// interactive Liquid Glass (glassEffect),
		// system material fallback before iOS 26.
		// NOT wasmGlassSurface — that is the flat
		// non-interactive surface for scrolling cards.
		.wasmGlassButton(corner: 22)
		.frame(maxWidth: _isLandscape ? 640 : .infinity)
		.padding(.horizontal, 16)
		.padding(.bottom, _isLandscape ? 24 : 8)
		.frame(maxWidth: .infinity, alignment: .center)
	}

	/// One floating glass card. Every result lives in one of
	/// these; LazyVStack only builds the visible ones.
	private func _glassCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
		content()
			.padding(14)
			.frame(maxWidth: .infinity, alignment: .leading)
			.wasmGlassSurface(corner: 20)
			.shadow(color: .black.opacity(_colorScheme == .dark ? 0.25 : 0.08),
					radius: 6, y: 3)
	}

	private func _sectionHeader(_ title: String, count: Int? = nil) -> some View {
		HStack(alignment: .firstTextBaseline) {
			Text(title)
				.font(.wasm(.title3).weight(.bold))
			Spacer()
			if let count {
				Text(verbatim: "\(count)")
					.font(.wasm(.subheadline))
					.foregroundStyle(.secondary)
			}
		}
		.padding(.top, 8)
	}

	// MARK: - Filter bar

	@ViewBuilder
	private var _filterBar: some View {
		if _isLandscape {
			// Landscape (iPhone 12: 844x390, content
			// ~718pt after safe areas + padding): two
			// equal-width rows, NO horizontal scrolling.
			// The old one-row layout gave the scope chips
			// their natural width (~430pt) and squeezed
			// the filter menus into the remainder inside
			// a scroll view, so chips/menus were clipped
			// at the edge. Now: 5 scope chips share the
			// width (~139pt each), 3 filter menus share
			// it below (~234pt each) — every chip fully
			// visible, labels scale down instead of
			// clipping. Rows are 36pt, clear of the
			// inline navigation bar above.
			VStack(spacing: 8) {
				HStack(spacing: 8) {
					ForEach(Scope.allCases, id: \.self) { scope in
						Button {
							withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
								_scope = scope
							}
						} label: {
							Text(scope.title)
								.font(.wasm(.subheadline).weight(.semibold))
								.lineLimit(1).minimumScaleFactor(0.7)
								.padding(.horizontal, 4)
								.frame(maxWidth: .infinity, minHeight: 36)
								.wasmGlassButton(corner: 18,
											 tone: _scope == scope ? .adaptive : .adaptiveSurface)
						}
						.buttonStyle(.plain)
						.frame(maxWidth: .infinity)
						.accessibilityLabel(scope.title)
					}
				}
				HStack(spacing: 8) {
					_categoryMenu.frame(maxWidth: .infinity)
					_sourceMenu.frame(maxWidth: .infinity)
					_sortMenu.frame(maxWidth: .infinity)
				}
			}
		} else {
		_portraitFilterBar
		}
	}

	@ViewBuilder
	private var _portraitFilterBar: some View {
		// No horizontal scrolling: every chip fits the
		// width and stays fully visible. 5 scope chips
		// share the row equally, 3 filter menus share
		// the row below; labels scale, never clip.
		VStack(spacing: 8) {
			HStack(spacing: 6) {
				ForEach(Scope.allCases, id: \.self) { scope in
					Button {
						withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
							_scope = scope
						}
					} label: {
						Text(scope.title)
							.font(.wasm(.subheadline).weight(.semibold))
							.lineLimit(1).minimumScaleFactor(0.65)
							.padding(.horizontal, 2)
							.frame(maxWidth: .infinity, minHeight: 36)
							.wasmGlassButton(corner: 18,
											 tone: _scope == scope ? .adaptive : .adaptiveSurface)
					}
					.buttonStyle(.plain)
					.frame(maxWidth: .infinity)
					.accessibilityLabel(scope.title)
				}
			}
			HStack(spacing: 6) {
				_categoryMenu.frame(maxWidth: .infinity)
				_sourceMenu.frame(maxWidth: .infinity)
				_sortMenu.frame(maxWidth: .infinity)
			}
		}
	}

	private var _categoryMenu: some View {
		Menu {
			Button(String.localized("All Categories")) { _category = nil }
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
			_menuLabel(_category ?? String.localized("Category"), active: _category != nil)
		}
	}

	private var _sourceMenu: some View {
		Menu {
			Button(String.localized("All Sources")) { _sourceKey = nil }
			ForEach(Array(_sources), id: \.objectID) { alt in
				Button {
					_sourceKey = _key(for: alt)
					if _scope != .all { _scope = .apps }
				} label: {
					if _sourceKey == _key(for: alt) {
						Label(alt.name ?? String.localized("Unknown"), systemImage: "checkmark")
					} else {
						Text(verbatim: alt.name ?? String.localized("Unknown"))
					}
				}
			}
		} label: {
			_menuLabel(_selectedSourceName ?? String.localized("Source"), active: _sourceKey != nil)
		}
	}

	private var _sortMenu: some View {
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
				.font(.wasm(.subheadline).weight(.semibold))
				.lineLimit(1).minimumScaleFactor(0.7)
				.padding(.horizontal, 8)
				.frame(maxWidth: .infinity, minHeight: 36)
				.wasmGlassButton(corner: 16,
								 tone: selected ? .adaptive : .adaptiveSurface)
		}
		.buttonStyle(.plain)
	}

	private func _menuLabel(_ title: String, active: Bool) -> some View {
		HStack(spacing: 4) {
			Text(title).lineLimit(1).minimumScaleFactor(0.7)
			Image(systemName: "chevron.down").font(.wasm(.caption2).bold())
		}
		.font(.wasm(.subheadline).weight(.semibold))
		.padding(.horizontal, 14)
		.padding(.vertical, 8)
		.frame(maxWidth: .infinity, minHeight: 36)
		.wasmGlassButton(corner: 16,
						 tone: active ? .adaptive : .adaptiveSurface)
	}

	// MARK: - Empty query

	@ViewBuilder
	private var _emptyQuerySections: some View {
		if !_recents.isEmpty {
			HStack(alignment: .firstTextBaseline) {
				Text(verbatim: .localized("Recent Searches"))
					.font(.wasm(.title3).weight(.bold))
				Spacer()
				Button(String.localized("Clear")) {
					_recents = []
					UserDefaults.standard.removeObject(forKey: Self._recentsKey)
				}
				.font(.wasm(.subheadline).weight(.semibold))
			}
			.padding(.top, 8)

			ForEach(_recents, id: \.self) { recent in
				_glassCard {
					HStack(spacing: 12) {
						Button {
							_query = recent
						} label: {
							Label(recent, systemImage: "clock.arrow.circlepath")
								.font(.wasm(.body).weight(.medium))
								.foregroundStyle(.primary)
								.frame(maxWidth: .infinity, alignment: .leading)
								.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
						Button {
							_recents.removeAll { $0 == recent }
							UserDefaults.standard.set(_recents, forKey: Self._recentsKey)
						} label: {
							Image(systemName: "xmark")
								.font(.wasm(.caption).bold())
								.foregroundStyle(.secondary)
						}
						.buttonStyle(.plain)
					}
				}
			}
		}

		if !_categories.isEmpty {
			_sectionHeader(String.localized("Browse Categories"))
			// Exactly Home's Browse Categories design (gradient
			// card, white bold title bottom-leading, two tilted
			// overlapping real app icons top-trailing), at the
			// small square size approved for Search: four
			// across in portrait so the section fits the page,
			// eight across in landscape.
			LazyVGrid(
				columns: Array(repeating: GridItem(.flexible(), spacing: 8),
							   count: _isLandscape ? 8 : 4),
				spacing: 8
			) {
				ForEach(Array(_categories.prefix(20))) { category in
					_categoryTile(category)
				}
			}
		}

	}

	/// One Browse Categories tile: Home's design copied
	/// exactly (same gradient pair per category name, soft
	/// light pools, two tilted overlapping shadowed real app
	/// icons top-trailing, white bold title bottom-leading),
	/// shrunk to a small square for Search.
	private func _categoryTile(_ category: CategoryCount) -> some View {
		let pair = HomeView._categoryColorPair(category.name)
		return Button {
			_category = category.name
			_scope = .apps
			_query = category.name
		} label: {
			ZStack {
				LinearGradient(
					colors: [Color(wasmHex: pair.0),
							 Color(wasmHex: pair.1)],
					startPoint: .topLeading, endPoint: .bottomTrailing)
				Circle()
					.fill(.white.opacity(0.16))
					.frame(width: 64, height: 64)
					.frame(maxWidth: .infinity, maxHeight: .infinity,
						   alignment: .topTrailing)
					.offset(x: 20, y: -26)
				Circle()
					.fill(.black.opacity(0.10))
					.frame(width: 58, height: 58)
					.frame(maxWidth: .infinity, maxHeight: .infinity,
						   alignment: .bottomLeading)
					.offset(x: -24, y: 30)
				ZStack {
					if category.icons.count > 1 {
						_categoryIcon(category.icons[1], size: 27)
							.rotationEffect(.degrees(-11))
							.offset(x: -23, y: -2)
					}
					if let front = category.icons.first {
						_categoryIcon(front, size: 32)
							.rotationEffect(.degrees(8))
							.offset(x: 0, y: 5)
					}
				}
				.padding(.top, 8)
				.padding(.trailing, 8)
				.frame(maxWidth: .infinity, maxHeight: .infinity,
					   alignment: .topTrailing)
				.accessibilityHidden(true)
				Text(category.name)
					.font(.wasm(size: category.name.count <= 12 ? 14 : 12,
								weight: .bold))
					.foregroundStyle(.white)
					.lineLimit(3).lineSpacing(-1)
					.minimumScaleFactor(0.55)
					.fixedSize(horizontal: false, vertical: true)
					.multilineTextAlignment(.leading)
					.shadow(color: .black.opacity(0.22), radius: 4, y: 1)
					.padding(.leading, 9)
					.padding(.bottom, 8)
					.padding(.trailing, 6)
					.frame(maxWidth: .infinity, maxHeight: .infinity,
						   alignment: .bottomLeading)
			}
			.aspectRatio(1, contentMode: .fit)
			.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
				.strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
			.contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
		}
		.buttonStyle(PressableStyle(scale: 0.97))
		.accessibilityLabel("\(category.name), \(category.count)")
	}

	/// One real matching app's icon on a category tile,
	/// shadowed like Home's; a missing/failed icon shows its
	/// letter on a white wash, never a grey placeholder box.
	private func _categoryIcon(_ entry: Entry, size: CGFloat) -> some View {
		ZStack {
			Color.white.opacity(0.92)
			if let url = entry.app.iconURL {
				LazyImage(url: url) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
					} else {
						Text(String(entry.name.prefix(1)).uppercased())
							.font(.wasm(size: size * 0.44, weight: .heavy))
							.foregroundStyle(.black.opacity(0.55))
					}
				}
				.processors([.resize(width: size * 2)])
			} else {
				Text(String(entry.name.prefix(1)).uppercased())
					.font(.wasm(size: size * 0.44, weight: .heavy))
					.foregroundStyle(.black.opacity(0.55))
			}
		}
		.frame(width: size, height: size)
		.clipShape(RoundedRectangle(cornerRadius: size * 0.24,
									style: .continuous))
		.overlay(RoundedRectangle(cornerRadius: size * 0.24,
								  style: .continuous)
			.strokeBorder(.white.opacity(0.55), lineWidth: 0.8))
		.shadow(color: .black.opacity(0.25), radius: 3, y: 2)
	}

	// MARK: - Results

	@ViewBuilder
	private var _resultSections: some View {
		if _scope == .all || _scope == .apps {
			if let best = _appResults.first {
				_bestMatchCard(best)
				if _appResults.count > 1 {
					_sectionHeader(String.localized("Apps"), count: _appResults.count)
					LazyVGrid(
						columns: Array(
							repeating: GridItem(.flexible(), alignment: .top),
							count: _isLandscape ? 2 : 1),
						alignment: .leading, spacing: 14
					) {
						ForEach(Array(_appResults.dropFirst())) { entry in
							_appCard(entry)
						}
					}
				}
			}
		}

		if _scope == .all || _scope == .sources {
			if !_sourceResults.isEmpty {
				_sectionHeader(String.localized("Sources"), count: _sourceResults.count)
				ForEach(_sourceResults) { source in
					_glassCard {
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
								HStack {
									_sourceRow(source)
									Spacer()
									_chevron
								}
								.contentShape(Rectangle())
							}
							.buttonStyle(.plain)
						} else {
							_sourceRow(source)
						}
					}
				}
			}
		}

		if _scope == .all || _scope == .library {
			if !_libraryResults.isEmpty {
				_sectionHeader(String.localized("Library"), count: _libraryResults.count)
				ForEach(_libraryResults) { entry in
					_glassCard {
						Button {
							_saveRecent(_appliedQuery)
							_librarySheet = LibrarySheet(id: entry.uuid)
						} label: {
							HStack(spacing: 12) {
								_placeholder(52)
								VStack(alignment: .leading, spacing: 2) {
									Text(entry.name).font(.wasm(.headline)).lineLimit(1)
									Text([entry.identifier, entry.version.map { "v\($0)" },
										  entry.isSigned ? String.localized("Signed") : String.localized("Imported")]
										.compactMap { $0 }.joined(separator: " · "))
										.font(.wasm(.caption)).foregroundStyle(.secondary).lineLimit(1)
								}
								Spacer()
								_chevron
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
			_glassCard {
				HStack(spacing: 12) {
					ProgressView()
					Text(verbatim: .localized("Searching…")).foregroundStyle(.secondary)
				}
			}
		} else if _appResults.isEmpty && _sourceResults.isEmpty && _libraryResults.isEmpty
			&& (_scope == .apps || _scope == .sources || _scope == .library
				|| (_scope == .all && _telegramMatches.isEmpty && _telegramFileMatches.isEmpty)) {
			_glassCard {
				Label(String.localized("No results. Try a name, bundle ID, developer or category."),
					  systemImage: "magnifyingglass")
					.foregroundStyle(.secondary)
			}
		}
	}

	private var _chevron: some View {
		Image(systemName: "chevron.right")
			.font(.wasm(.caption).bold())
			.foregroundStyle(.tertiary)
	}

	private func _openApp(_ entry: Entry) {
		guard !_showSelectedEntry else { return }
		_saveRecent(_appliedQuery)
		_selectedEntry = entry
		_showSelectedEntry = true
	}

	/// The top hit as the big Glass Spotlight card: large icon,
	/// Best Match line, GET + Details pills.
	private func _bestMatchCard(_ entry: Entry) -> some View {
		let sourceCount = Set(_appResults
			.filter { $0.bundleID != nil && $0.bundleID == entry.bundleID }
			.map(\.sourceKey)).count
		return _glassCard {
			VStack(alignment: .leading, spacing: 14) {
				HStack(spacing: 14) {
					_icon(entry.app.iconURL, size: 64)
					VStack(alignment: .leading, spacing: 3) {
						Text(entry.name)
							.font(.wasm(.title3).weight(.bold))
							.lineLimit(2)
						Text([entry.category?.capitalized,
							  entry.version.map { "v\($0)" }]
							.compactMap { $0 }.joined(separator: " · "))
							.font(.wasm(.subheadline))
							.foregroundStyle(.secondary)
							.lineLimit(1)
						Text(sourceCount > 1
							? String(format: .localized("Best Match · %d sources"), sourceCount)
							: String.localized("Best Match"))
							.font(.wasm(.caption).weight(.semibold))
							.foregroundStyle(.teal)
					}
					Spacer(minLength: 0)
				}
				HStack(spacing: 10) {
					HomeGetButton(app: entry.app, source: entry.source,
								  sourceID: entry.sourceKey)
					Button {
						_openApp(entry)
					} label: {
						Text(verbatim: .localized("Details"))
							.font(.wasm(.footnote).weight(.bold))
							.padding(.horizontal, 18)
							.frame(minHeight: 34)
							.wasmGlassButton(corner: 16, tone: .adaptiveSurface)
					}
					.buttonStyle(.plain)
					Spacer(minLength: 0)
				}
			}
		}
	}

	private func _appCard(_ entry: Entry) -> some View {
		_glassCard {
			HStack(spacing: 12) {
				Button {
					_openApp(entry)
				} label: {
					_appRow(entry)
						.frame(maxWidth: .infinity, alignment: .leading)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				HomeGetButton(app: entry.app, source: entry.source,
							  sourceID: entry.sourceKey)
			}
		}
	}

	private func _appRow(_ entry: Entry) -> some View {
		HStack(spacing: 12) {
			_icon(entry.app.iconURL, size: 52)
			VStack(alignment: .leading, spacing: 2) {
				Text(entry.name).font(.wasm(.headline)).lineLimit(1)
				Text(_appSubtitle(entry))
					.font(.wasm(.caption)).foregroundStyle(.secondary).lineLimit(1)
				if let bundleID = entry.bundleID {
					Text(bundleID)
						.font(.wasm(.caption2)).foregroundStyle(.tertiary).lineLimit(1)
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
				Text(source.name).font(.wasm(.headline)).lineLimit(1)
				Text(source.subtitle ?? String(format: .localized("%d apps"), source.appCount))
					.font(.wasm(.caption)).foregroundStyle(.secondary).lineLimit(1)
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

	/// One Telegram file as a clean app-like row: gradient kind tile
	/// with the channel photo badged on its corner, parsed title,
	/// version/kind/tag chips, channel + size, compact glass
	/// Download. The raw filename stays on long-press copy.
	private func _telegramFileRow(_ file: TelegramChatFile) -> some View {
		let parts = file.displayParts
		let chat = _telegram.chats.first { $0.id == file.chatId }
		let channel = file.chatTitle.isEmpty ? chat?.title : file.chatTitle
		let (symbol, tint): (String, Color) = switch file.kind {
		case .ipa: ("app.fill", .cyan)
		case .dylib, .deb: ("puzzlepiece.extension.fill", .purple)
		case nil: ("doc.fill", .gray)
		}
		return HStack(spacing: 12) {
			ZStack(alignment: .bottomTrailing) {
				Image(systemName: symbol)
					.font(.system(size: 22, weight: .semibold))
					.foregroundStyle(.white)
					.frame(width: 52, height: 52)
					.background(tint.gradient,
						in: RoundedRectangle(cornerRadius: 13, style: .continuous))
				if let path = chat?.photoPath,
					let photo = LocalImageCache.image(atPath: path) {
					Image(uiImage: photo)
						.resizable().scaledToFill()
						.frame(width: 20, height: 20)
						.clipShape(Circle())
						.overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 2))
						.offset(x: 4, y: 4)
				}
			}
			VStack(alignment: .leading, spacing: 3) {
				Text(parts.title)
					.font(.wasm(.headline)).lineLimit(1)
				HStack(spacing: 5) {
					if let version = parts.version {
						_telegramChip("v\(version)", tint: .cyan)
					}
					if let kind = file.kind {
						_telegramChip(kind.rawValue.uppercased(), tint: tint)
					}
					if let tag = parts.tag {
						_telegramChip(tag, tint: .secondary)
					}
				}
				Text([channel, file.size.formattedByteCount]
					.compactMap { $0 }.joined(separator: " · "))
					.font(.wasm(.caption)).foregroundStyle(.secondary).lineLimit(1)
			}
			Spacer(minLength: 4)
			// The button mirrors the main DownloadManager entry this
			// download creates: while it runs it shows live progress
			// and can't be tapped again (pause/resume/cancel live in
			// the Downloads tab, wired to TDLib).
			if let progress = _telegram.downloadProgress[file.id] {
				HStack(spacing: 5) {
					ProgressView(value: progress)
						.progressViewStyle(.circular)
						.controlSize(.small)
					Text("\(Int(progress * 100))%")
						.monospacedDigit()
				}
				.font(.wasm(.subheadline).weight(.semibold))
				.foregroundStyle(Color.wasmAction)
				.padding(.horizontal, 13)
				.padding(.vertical, 8)
				.wasmGlassButton(corner: 17)
				.fixedSize(horizontal: true, vertical: false)
			} else {
				Button {
					_saveRecent(_appliedQuery)
					Task { await _telegram.downloadAndImport(file) }
				} label: {
					HStack(spacing: 5) {
						Image(systemName: "arrow.down")
							.font(.wasm(.caption).bold())
						Text(verbatim: .localized("Download"))
					}
					.font(.wasm(.subheadline).weight(.semibold))
					.foregroundStyle(Color.wasmAction)
					.padding(.horizontal, 13)
					.padding(.vertical, 8)
					.wasmGlassButton(corner: 17)
				}
				.buttonStyle(.plain)
				.fixedSize(horizontal: true, vertical: false)
			}
		}
		.contextMenu {
			Button {
				UIPasteboard.general.string = file.filename
			} label: {
				Label(String.localized("Copy filename"), systemImage: "doc.on.doc")
			}
		}
	}

	private func _telegramChip(_ text: String, tint: Color) -> some View {
		Text(text)
			.font(.wasm(.caption2).weight(.semibold))
			.foregroundStyle(tint)
			.padding(.horizontal, 6)
			.padding(.vertical, 2)
			.background(tint.opacity(0.14), in: Capsule())
			.lineLimit(1)
	}

	@ViewBuilder
	private var _telegramSections: some View {
		if !_telegramMatches.isEmpty {
			_sectionHeader(String.localized("Telegram Channels"), count: _telegramMatches.count)
			ForEach(_telegramMatches) { chat in
				_glassCard {
					NavigationLink {
						TelegramChatFilesView(chat: chat)
					} label: {
						HStack(spacing: 12) {
							Image(systemName: chat.isChannel ? "megaphone.fill" : "person.2.fill")
								.foregroundStyle(.cyan)
								.frame(width: 52, height: 52)
								.background(Color.cyan.opacity(0.15), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
							VStack(alignment: .leading, spacing: 2) {
								Text(chat.title).font(.wasm(.headline)).lineLimit(1)
								Text(verbatim: chat.isChannel ? String.localized("Channel") : String.localized("Group"))
									.font(.wasm(.caption)).foregroundStyle(.secondary)
							}
							Spacer()
							_chevron
						}
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
				}
			}
		}

		if !_telegramFileMatches.isEmpty {
			HStack(spacing: 8) {
				Image(systemName: "paperplane.fill")
					.font(.wasm(.caption).bold())
					.foregroundStyle(.white)
					.frame(width: 24, height: 24)
					.background(Color.cyan.gradient, in: Circle())
				Text(verbatim: .localized("Telegram Files"))
					.font(.wasm(.title3).weight(.bold))
				Spacer()
				Text(verbatim: "\(_telegramFileMatches.count)")
					.font(.wasm(.subheadline))
					.foregroundStyle(.secondary)
			}
			.padding(.top, 8)
			ForEach(_telegramFileMatches, id: \.uniqueKey) { file in
				_glassCard { _telegramFileRow(file) }
			}
		}

		if _scope == .telegram && _telegramMatches.isEmpty && _telegramFileMatches.isEmpty && !_isSearching {
			_glassCard {
				if _telegram.isConnected || !_telegram.chats.isEmpty {
					Label(String.localized("No Telegram channels or files match."),
						  systemImage: "paperplane")
						.foregroundStyle(.secondary)
				} else {
					NavigationLink {
						TelegramFilesView()
					} label: {
						Label(String.localized("Connect Telegram to search its channels and files"),
							  systemImage: "paperplane")
					}
					.buttonStyle(.plain)
				}
			}
		}
	}

	// MARK: - Index + search

	private func _refreshLibrary() {
		_library = Storage.shared.getAllApps().compactMap { app in
			guard let uuid = app.uuid else { return nil }
			let name = app.name ?? app.identifier ?? String.localized("Unknown")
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
		// Same coalescing as Home: catalogs land one by one
		// during a refresh; rebuilding the whole index for
		// each is wasted work that competes with scrolling.
		if !_index.isEmpty {
			try? await Task.sleep(nanoseconds: 900_000_000)
			guard !Task.isCancelled else { return }
		}
		// Snapshot Sendable values on the main actor; AltSource objects
		// themselves never leave it.
		// Arcade Games duplicates every game from the
		// other sources: indexing it doubled every game
		// in results and inflated category counts. The
		// source itself stays searchable via sourceEntries.
		let pairs: [(key: String, repo: ASRepository)] = _sourcesVM.sources
			.filter { $0.key.identifier != BuiltInSources.gamesIdentifier }
			.map { (_key(for: $0.key), $0.value) }
		let built = await Task.detached(priority: .utility) { () -> ([Entry], [CategoryCount]) in
			var out: [Entry] = []
			out.reserveCapacity(pairs.reduce(0) { $0 + $1.repo.apps.count })
			var categoryCounts: [String: Int] = [:]
			var categoryIcons: [String: [Entry]] = [:]
			for (key, repo) in pairs {
				let sourceName = repo.name ?? ""
				let sourceLower = sourceName.lowercased()
				for app in repo.apps {
					if let category = app.category, !category.isEmpty {
						categoryCounts[category.capitalized, default: 0] += 1
					}
					let entry = Entry(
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
						sourceLower: sourceLower)
					out.append(entry)
					// Tile icons: newest two distinct real apps
					// in the category that carry an icon.
					if let category = app.category, !category.isEmpty,
					   app.iconURL != nil {
						let key = category.capitalized
						var icons = categoryIcons[key] ?? []
						if !icons.contains(where: {
							$0.nameLower == entry.nameLower
						}) {
							icons.append(entry)
							icons.sort {
								($0.date ?? .distantPast)
									> ($1.date ?? .distantPast)
							}
							categoryIcons[key] = Array(icons.prefix(2))
						}
					}
				}
			}
			let categories = categoryCounts
				.map { CategoryCount(name: $0.key, count: $0.value,
									 icons: categoryIcons[$0.key] ?? []) }
				.sorted { $0.count > $1.count }
			return (out, Array(categories.prefix(30)))
		}.value
		guard !Task.isCancelled else { return }
		_index = built.0
		_categories = built.1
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
				name: alt.name ?? repo.name ?? String.localized("Unknown"),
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

private extension Color {
	/// 0xRRGGBB literal (Browse Categories gradient pairs,
	/// same pairs Home uses via HomeView._categoryColorPair).
	init(wasmHex hex: UInt) {
		self.init(
			red: Double((hex >> 16) & 0xFF) / 255,
			green: Double((hex >> 8) & 0xFF) / 255,
			blue: Double(hex & 0xFF) / 255)
	}
}
