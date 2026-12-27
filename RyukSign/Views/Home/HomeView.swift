//
//  HomeView.swift
//  RyukSign
//
//  App Store-style Home tab (Today editorial + Apps shelves, own
//  identity), fed only by real data already in the app: sources,
//  library updates, new versions, GitHub releases, downloads, the
//  selected certificate and pinned Telegram channels. Sections can be
//  reordered/hidden and apps/sources/channels hidden from Home via
//  HomePreferences; every shelf has a See All page and every GET pill
//  actually downloads (OPEN/UPDATE when applicable).
//

import SwiftUI
import CoreData
import AltSourceKit
import NukeUI

struct HomeView: View {
	@ObservedObject private var _sourcesVM = SourcesViewModel.shared
	@ObservedObject private var _updates = AppUpdateChecker.shared
	@ObservedObject private var _general = GeneralUpdatesModel.shared
	@ObservedObject private var _telegram = TelegramFilesModel.shared
	@ObservedObject private var _selfUpdate = SelfUpdateManager.shared
	@ObservedObject private var _prefs = HomePreferences.shared
	@State private var _showSelfUpdate = false
	@State private var _showEditHome = false
	@AppStorage("telegramPinnedChatIds") private var _pinnedRaw = ""

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
	) private var _sources: FetchedResults<AltSource>

	@State private var _category: String?
	@State private var _heroIndex = 0
	@State private var _search = ""
	@State private var _filter = "For You"

	// MARK: - Real data, derived

	struct Entry: Identifiable, Sendable {
		let source: ASRepository
		let app: ASRepository.App
		let sourceID: String?
		let isGitHub: Bool
		let id: String
		/// Repository id (or name): identity for hiding a source from Home.
		let sourceKey: String
		/// `SourceCollections.appKey`: identity for hiding an app from Home.
		let appKey: String
		let date: Date
		let hasScreenshots: Bool
		let isFeatured: Bool
		let nameLower: String
		let sourceLower: String
		let name: String
		let subtitle: String
		let version: String?
		let dateText: String?
	}

	/// One top source with its newest apps (App Store-style 3-row
	/// horizontal scroll on Home, longer list behind See All).
	private struct SourceRow: Identifiable, Sendable {
		let source: ASRepository
		let sourceKey: String
		let apps: [Entry]
		var id: String { sourceKey }
	}

	// Sections are computed ONCE per sources change, off the main thread,
	// and cached. Body must never sort/filter every app: with big sources
	// that was re-run on every render (and every download progress tick),
	// which froze Home on open. Lists are capped a little past what the
	// shelf shows so See All has more without keeping whole catalogs.
	private struct Sections: Sendable {
		var entries: [Entry] = []
		var hero: [Entry] = []
		var suggested: [Entry] = []
		var news: [(source: ASRepository, sourceKey: String, item: ASRepository.News)] = []
		var gitHub: [Entry] = []
		var recent: [Entry] = []
		var topRows: [SourceRow] = []
		var categories: [(name: String, count: Int)] = []
		var topByCategory: [String: [Entry]] = [:]
		var topAll: [Entry] = []
	}
	@State private var _sections = Sections()
	@State private var _searchResults: [Entry] = []

	private var _entries: [Entry] { _sections.entries }
	private var _categories: [(name: String, count: Int)] { _sections.categories }

	/// Drops apps/sources hidden from Home (cheap: shelf-sized lists).
	private func _visible(_ entries: [Entry], limit: Int? = nil) -> [Entry] {
		var out: [Entry] = []
		out.reserveCapacity(min(entries.count, limit ?? entries.count))
		for entry in entries
		where !_prefs.isAppHidden(appKey: entry.appKey, sourceKey: entry.sourceKey) {
			out.append(entry)
			if let limit, out.count >= limit { break }
		}
		return out
	}

	private var _hero: [Entry] { _visible(_sections.hero) }
	private var _suggested: [Entry] { _visible(_sections.suggested, limit: 12) }
	private var _news: [(source: ASRepository, sourceKey: String, item: ASRepository.News)] {
		_sections.news.filter { !_prefs.hiddenSources.contains($0.sourceKey) }
	}
	private var _gitHubReleases: [Entry] { _visible(_sections.gitHub, limit: 6) }
	private var _recentlyAdded: [Entry] { _visible(_sections.recent, limit: 12) }
	private var _topSourceRows: [SourceRow] {
		_sections.topRows.compactMap { row in
			guard !_prefs.hiddenSources.contains(row.sourceKey) else { return nil }
			let apps = _visible(row.apps, limit: 12)
			return apps.isEmpty ? nil : SourceRow(source: row.source, sourceKey: row.sourceKey, apps: apps)
		}
	}
	private var _topApps: [Entry] {
		_visible(_category.flatMap { _sections.topByCategory[$0] } ?? _sections.topAll, limit: 10)
	}

	private var _sourcesKey: Int {
		var hasher = Hasher()
		for (alt, repo) in _sourcesVM.sources {
			hasher.combine(alt.sourceURL)
			hasher.combine(repo.apps.count)
			hasher.combine(repo.news?.count ?? 0)
			hasher.combine(repo.apps.first?.currentVersion)
		}
		hasher.combine(SourceCollections.shared.hiddenApps.count)
		return hasher.finalize()
	}

	private func _rebuildSections() async {
		let pairs: [(repo: ASRepository, sourceID: String?, isGitHub: Bool)] =
			_sourcesVM.sources.map { alt, repo in
				(repo, alt.identifier, alt.sourceURL.flatMap { GitHubSource.parse($0) } != nil)
			}
		let globallyHidden = SourceCollections.shared.hiddenApps
		let built = await Task.detached(priority: .userInitiated) { () -> Sections in
			var out = Sections()
			var entries: [Entry] = []
			entries.reserveCapacity(pairs.reduce(0) { $0 + $1.repo.apps.count })
			for (repo, sourceID, gh) in pairs {
				let featured = Set(repo.featuredApps ?? [])
				let sourceLower = (repo.name ?? "").lowercased()
				let sourceKey = repo.id ?? repo.name ?? ""
				for app in repo.apps {
					// Apps hidden everywhere stay off Home too.
					if SourceCollections.isHidden(app, in: repo, hidden: globallyHidden) { continue }
					entries.append(Entry(
						source: repo, app: app, sourceID: sourceID, isGitHub: gh,
						id: sourceKey + "/" + app.currentUniqueId,
						sourceKey: sourceKey,
						appKey: SourceCollections.appKey(app, in: repo),
						date: app.currentDate?.date ?? .distantPast,
						hasScreenshots: !app.currentScreenshotURLs.isEmpty,
						isFeatured: app.id.map { featured.contains($0) } ?? false,
						nameLower: app.currentName.lowercased(),
						sourceLower: sourceLower,
						name: app.currentName,
						subtitle: app.currentDescription ?? repo.name ?? "",
						version: app.currentVersion,
						dateText: app.currentDate?.date.formatted(.relative(presentation: .named))))
				}
			}
			out.entries = entries
			let byDate = entries.sorted { $0.date > $1.date }
			let featured = byDate.filter(\.isFeatured)
			out.hero = Array((featured.isEmpty ? byDate.filter(\.hasScreenshots) : featured).prefix(5))
			var seen = Set<String>()
			for e in out.hero + byDate where e.hasScreenshots {
				if seen.insert(e.id).inserted { out.suggested.append(e) }
				if out.suggested.count >= 30 { break }
			}
			out.gitHub = Array(byDate.filter(\.isGitHub).prefix(30))
			out.recent = Array(byDate.filter { $0.date != .distantPast }.prefix(36))
			out.topAll = Array(byDate.prefix(30))
			var bySource: [String: [Entry]] = [:]
			var counts: [String: Int] = [:]
			for e in byDate {
				bySource[e.sourceKey, default: []].append(e)
				if let c = e.app.category?.trimmingCharacters(in: .whitespaces), !c.isEmpty {
					counts[c, default: 0] += 1
					if out.topByCategory[c, default: []].count < 30 {
						out.topByCategory[c, default: []].append(e)
					}
				}
			}
			out.categories = counts.sorted { $0.value > $1.value }.prefix(12).map { ($0.key, $0.value) }
			out.topRows = bySource.values.filter { !$0.isEmpty }
				.sorted {
					if $0.count != $1.count { return $0.count > $1.count }
					return ($0.first?.date ?? .distantPast) > ($1.first?.date ?? .distantPast)
				}
				.prefix(5)
				.map { SourceRow(source: $0[0].source, sourceKey: $0[0].sourceKey, apps: Array($0.prefix(30))) }
			// Today news, kept useful: deduped (same card from several
			// sources shows once), one per source, no far-future dates
			// ("in 24 years" filler), nothing stale, capped at 3.
			let newsNow = Date.now
			var seenNews = Set<String>()
			var newsSources = Set<String>()
			out.news = pairs.flatMap { pair in (pair.repo.news ?? []).map { (pair.repo, $0) } }
				.filter { pair in
					if let end = pair.1.endDate?.date, end <= newsNow { return false }
					if let date = pair.1.date?.date {
						if date > newsNow.addingTimeInterval(7 * 24 * 3600) { return false }
						if date < newsNow.addingTimeInterval(-90 * 24 * 3600) { return false }
					}
					return true
				}
				.sorted {
					if $0.1.pinned != $1.1.pinned { return $0.1.pinned }
					return ($0.1.date?.date ?? .distantPast) > ($1.1.date?.date ?? .distantPast)
				}
				.filter { pair in
					let key = pair.1.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
						+ "|" + pair.1.caption.prefix(60).lowercased()
					let sourceKey = pair.0.id ?? pair.0.name ?? ""
					return seenNews.insert(key).inserted && newsSources.insert(sourceKey).inserted
				}
				.prefix(3).map { ($0.0, $0.0.id ?? $0.0.name ?? "", $0.1) }
			return out
		}.value
		guard !Task.isCancelled else { return }
		_sections = built
		_runSearch()
	}

	private func _runSearch() {
		let q = _search.trimmingCharacters(in: .whitespaces).lowercased()
		guard !q.isEmpty else { _searchResults = []; return }
		var out: [Entry] = []
		for e in _sections.entries
		where (e.nameLower.contains(q) || e.sourceLower.contains(q))
			&& !_prefs.isAppHidden(appKey: e.appKey, sourceKey: e.sourceKey) {
			out.append(e)
			if out.count >= 20 { break }
		}
		_searchResults = out
	}

	private var _pinnedIds: [Int64] {
		_pinnedRaw.split(separator: ",").compactMap { Int64($0) }
	}

	/// Important channels: pinned first (in pin order), then the rest
	/// by most files, minus channels hidden from Home. Capped light.
	private var _importantChannels: [TelegramChatSummary] {
		let byId = Dictionary(_telegram.chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		let pinned = _pinnedIds.compactMap { byId[$0] }
		let rest = _telegram.chats
			.filter { !_pinnedIds.contains($0.id) }
			.sorted { $0.fileCount > $1.fileCount }
		return Array((pinned + rest)
			.filter { !_prefs.hiddenChannels.contains($0.id) }
			.prefix(10))
	}

	// MARK: - Body

	var body: some View {
		NavigationStack {
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 0) {
					_header
					if let update = _selfUpdate.available { _selfUpdateBanner(update) }
					_searchBar
					_filterChips
					if !_searchResults.isEmpty { _searchSection }
					if _filter == "For You" {
						_certificateStrip
						HomeDownloadingSection()
						ForEach(_prefs.visibleSections) { section in
							_sectionView(section)
						}
					} else if _filter == "Updates" {
						_sectionView(.updates)
					} else if _filter == "GitHub" {
						_sectionView(.gitHub)
					} else if _filter == "Telegram" {
						_sectionView(.telegram)
					}
					if _entries.isEmpty && _sourcesVM.isFinished { _emptyState }
				}
				.padding(.horizontal, 20)
				.padding(.bottom, 32)
			}
			.refreshable {
				TelegramHaptics.tap()
				await _sourcesVM.fetchSources(Array(_sources), refresh: true)
				TelegramHaptics.success()
			}
			.navigationBarHidden(true)
			.sheet(isPresented: $_showSelfUpdate) {
				if let update = _selfUpdate.available { SelfUpdateSheet(release: update) }
			}
			.sheet(isPresented: $_showEditHome) {
				EditHomeView()
			}
			.task { await _sourcesVM.fetchSources(Array(_sources)) }
			.task(id: _sourcesKey) { await _rebuildSections() }
			.onChange(of: _search) { _ in _runSearch() }
			.onChange(of: _prefs.hiddenApps) { _ in _runSearch() }
			.onChange(of: _prefs.hiddenSources) { _ in _runSearch() }
		}
	}

	@ViewBuilder
	private func _sectionView(_ section: HomeSectionID) -> some View {
		switch section {
		case .featured:
			if !_hero.isEmpty { _heroCarousel }
		case .updates:
			if !_updates.updates.isEmpty || !_general.newVersions.isEmpty { _updatesSection }
		case .suggested:
			if !_suggested.isEmpty { _suggestedSection }
		case .recentlyAdded:
			if !_recentlyAdded.isEmpty { _recentlyAddedSection }
		case .todayNews:
			if !_news.isEmpty { _todaySection }
		case .topSources:
			if !_topSourceRows.isEmpty { _topSourcesSection }
		case .gitHub:
			if !_gitHubReleases.isEmpty { _gitHubSection }
		case .telegram:
			_telegramSection
		case .topApps:
			if !_topApps.isEmpty { _topSection }
		}
	}

	// MARK: - RyukSign update banner

	private func _selfUpdateBanner(_ update: SelfUpdateRelease) -> some View {
		Button { _showSelfUpdate = true } label: {
			HStack(spacing: 12) {
				Image(systemName: "arrow.up.circle.fill")
					.font(.title2)
					.foregroundStyle(.tint)
				VStack(alignment: .leading, spacing: 2) {
					Text(.localized("Wasm Update Available"))
						.font(.subheadline.bold())
						.foregroundStyle(.primary)
					Text(update.version + (update.publishedAt.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
				Spacer()
				Text(.localized("View"))
					.font(.subheadline.bold())
			}
			.padding(14)
			.background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
		}
		.buttonStyle(.plain)
		.padding(.top, 12)
	}

	// MARK: - Header

	private var _header: some View {
		HStack(alignment: .top, spacing: 12) {
			_headerText
			Spacer()
			_editMenu
			_profileAvatar
		}
		.padding(.top, 8)
	}

	/// Standard iOS Edit text button, like upstream.
	private var _editMenu: some View {
		Button(.localized("Edit")) {
			_showEditHome = true
		}
		.accessibilityLabel(.localized("Edit Home"))
	}

	/// Profile-like avatar, top-right like App Store; opens the Updates
	/// page. Badge counts installed updates + unseen new versions.
	private var _profileAvatar: some View {
		NavigationLink {
			HomeUpdatesView()
		} label: {
			ZStack(alignment: .topTrailing) {
				Image(systemName: "bell.fill")
					.font(.system(size: 19, weight: .medium))
					.foregroundStyle(.primary)
					.frame(width: 42, height: 42)
					.modifier(ClearGlassCircle())

				if _general.badgeCount > 0 {
					Text("\(_general.badgeCount)")
						.font(.caption2.weight(.bold))
						.foregroundStyle(.white)
						.padding(.horizontal, 6).padding(.vertical, 2)
						.background(Color.red, in: Capsule())
						.offset(x: 6, y: -6)
				}
			}
		}
		.buttonStyle(PressableStyle(scale: 0.92))
		.accessibilityLabel(.localized("Notifications"))
	}

	private var _headerText: some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
				.font(.caption.weight(.semibold))
				.foregroundStyle(.secondary)
			Text(.localized("Today"))
				.font(.largeTitle.weight(.bold))
			if _general.badgeCount > 0 {
				Text(String(format: .localized("%d updates waiting for you"), _general.badgeCount))
					.font(.subheadline).foregroundStyle(.secondary)
			}
		}
	}

	private var _searchBar: some View {
		HStack(spacing: 8) {
			Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
			TextField(.localized("Apps, sources, channels…"), text: $_search)
				.textInputAutocapitalization(.never).autocorrectionDisabled()
			if !_search.isEmpty {
				Button { _search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
			}
		}
		.padding(.horizontal, 14).padding(.vertical, 11)
		.background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
		.padding(.top, 14)
	}

	private var _filterChips: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 9) {
				ForEach(["For You", "Updates", "GitHub", "Telegram"], id: \.self) { f in
					Button { _filter = f; TelegramHaptics.tap() } label: {
						Text(.localized(f)).font(.subheadline.weight(.semibold))
							.padding(.horizontal, 16).padding(.vertical, 8)
							.background(_filter == f ? Color.primary : Color(uiColor: .secondarySystemFill),
										in: Capsule())
							.foregroundStyle(_filter == f ? Color(uiColor: .systemBackground) : .primary)
					}.buttonStyle(PressableStyle(scale: 0.94))
				}
			}
			.padding(.horizontal, 20)
			.padding(.vertical, 4)
		}
		.padding(.horizontal, -20)
		.padding(.top, 12)
	}

	private var _searchSection: some View {
		_shelf(.localized("Results"), subtitle: nil) {
			_entryList(_searchResults)
		}
	}

	// MARK: - Certificate strip

	private var _certificateStrip: some View {
		let cert = Storage.shared.selectedCertificate
		let days = cert?.expiration.map { Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0 }
		return Button { TabSelectionObserver.shared.open(.certificates) } label: {
			HStack(spacing: 14) {
				ZStack {
					Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 6)
					Circle().trim(from: 0, to: cert?.revoked == true ? 0 : min(1, max(0, Double(days ?? 0) / 365)))
						.stroke(cert?.revoked == true ? Color.red : (days ?? 0) > 7 ? Color.green : Color.orange,
								style: StrokeStyle(lineWidth: 6, lineCap: .round))
						.rotationEffect(.degrees(-90))
					Text(cert == nil ? "—" : cert!.revoked ? "✕" : "\(max(0, days ?? 0))d")
						.font(.subheadline.weight(.bold))
				}.frame(width: 52, height: 52)
				VStack(alignment: .leading, spacing: 2) {
					Text(.localized("Certificate")).font(.headline)
					Text(cert == nil ? .localized("None selected — tap to set up")
						 : cert!.revoked ? .localized("Revoked")
						 : String(format: .localized("Healthy • expires in %d days"), max(0, days ?? 0)))
						.font(.subheadline).foregroundStyle(.secondary)
				}
				Spacer()
				Image(systemName: "chevron.right").foregroundStyle(.secondary)
			}
			.padding(.vertical, 14)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}

	// MARK: - Featured (hero carousel)

	private var _heroCarousel: some View {
		VStack(spacing: 10) {
			TabView(selection: $_heroIndex) {
				ForEach(Array(_hero.enumerated()), id: \.element.id) { index, entry in
					_heroCard(entry, loadImage: abs(index - _heroIndex) <= 1)
					.tag(index)
					.padding(.horizontal, 2)
					.contextMenu { _rowMenu(entry) }
				}
			}
			.tabViewStyle(.page(indexDisplayMode: .never))
			.frame(height: 520)

			HStack(spacing: 6) {
				ForEach(_hero.indices, id: \.self) { index in
					Capsule()
						.fill(index == _heroIndex ? Color.accentColor : Color.secondary.opacity(0.35))
						.frame(width: index == _heroIndex ? 20 : 7, height: 7)
						.animation(.spring(response: 0.35, dampingFraction: 0.8), value: _heroIndex)
				}
			}
		}
		.padding(.top, 18)
	}

	/// Official App Store Today hero: eyebrow tab top-left, full-bleed
	/// artwork, gradient into a solid base, eyebrow + headline +
	/// subtitle, then the app row with its Get pill.
	private func _heroCard(_ entry: Entry, loadImage: Bool) -> some View {
		let base = Color(red: 0.02, green: 0.16, blue: 0.15)
		return ZStack(alignment: .topLeading) {
			VStack(spacing: 0) {
				ZStack(alignment: .bottomLeading) {
					if loadImage, let shot = entry.app.currentScreenshotURLs.first {
						Color.clear.overlay {
							LazyImage(url: shot) { state in
								if let image = state.image { image.resizable().scaledToFill() }
								else { LinearGradient(colors: [.teal, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing) }
							}.processors([.resize(width: 900)])
						}.clipped()
					} else {
						LinearGradient(colors: [.teal, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
					}
					LinearGradient(colors: [.clear, base], startPoint: .center, endPoint: .bottom)
					VStack(alignment: .leading, spacing: 6) {
						Text((entry.source.name ?? "").uppercased())
							.font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.75))
						Text(entry.name)
							.font(.system(size: 30, weight: .bold)).foregroundStyle(.white).lineLimit(2)
						if !entry.subtitle.isEmpty {
							Text(entry.subtitle).font(.body).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
						}
					}.padding(20)
				}
				.frame(height: 420)
				HStack(spacing: 14) {
					HomeAppIcon(url: entry.app.iconURL, size: 58)
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.name).font(.headline).foregroundStyle(.white).lineLimit(1)
						Text(entry.subtitle.isEmpty ? (entry.source.name ?? "") : entry.subtitle)
							.font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
					}
					Spacer(minLength: 8)
					_getButton(entry, style: .onImage)
				}
				.padding(20)
				.background(base)
			}
			Text(.localized("FEATURED"))
				.font(.caption.weight(.bold)).foregroundStyle(.white)
				.padding(.horizontal, 14).padding(.vertical, 8)
				.background(base, in: UnevenRoundedRectangle(topLeadingRadius: 24, bottomLeadingRadius: 0, bottomTrailingRadius: 16, topTrailingRadius: 0, style: .continuous))
		}
		.frame(height: 520)
		.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
		.shadow(color: .black.opacity(0.2), radius: 12, y: 6)
		.background {
			NavigationLink { SourceAppsDetailView(source: entry.source, app: entry.app) } label: { Color.clear }
				.buttonStyle(.plain)
				.accessibilityLabel(entry.name)
		}
		.contextMenu { _rowMenu(entry) }
	}

	// MARK: - Updates shelf

	private var _updatesSection: some View {
		_shelf(
			HomeSectionID.updates.title,
			subtitle: _updates.updates.isEmpty
				? String(format: .localized("%d new versions"), _general.newVersions.count)
				: String(format: .localized("%d installed updates"), _updates.updates.count),
			section: .updates,
			seeAll: AnyView(HomeUpdatesView())
		) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(spacing: 14) {
					ForEach(_updates.updates) { update in
						_updateCard(update)
					}
					ForEach(_general.newVersions.prefix(_updates.updates.isEmpty ? 10 : 6)) { item in
						_newVersionCard(item)
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 4)
			}
			.padding(.horizontal, -20)
		}
	}

	private func _updateCard(_ update: AppUpdate) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			NavigationLink {
				SourceAppsDetailView(source: update.best.repository, app: update.best.app)
			} label: {
				VStack(alignment: .leading, spacing: 8) {
					HomeAppIcon(url: update.best.app.iconURL, size: 52)
					Text(update.name).font(.headline).lineLimit(1)
					Text("\(update.installedVersion) → \(update.best.version)")
						.font(.caption.weight(.semibold))
						.foregroundStyle(Color.accentColor)
					Text(update.best.sourceName)
						.font(.caption).foregroundStyle(.secondary).lineLimit(1)
				}
				.frame(width: 150, alignment: .leading)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			HomeGetButton(app: update.best.app, source: update.best.repository,
						  sourceID: update.best.sourceID)
		}
		.padding(14)
		.homeGlass(corner: 20)
	}

	private func _newVersionCard(_ item: GeneralUpdatesModel.NewVersion) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			NavigationLink {
				SourceAppsDetailView(source: item.source, app: item.app)
			} label: {
				VStack(alignment: .leading, spacing: 8) {
					HomeAppIcon(url: item.app.iconURL, size: 52)
					Text(item.app.currentName).font(.headline).lineLimit(1)
					HStack(spacing: 6) {
						Text(item.isGitHub ? .localized("GITHUB") : .localized("NEW"))
							.font(.caption2.weight(.bold))
							.padding(.horizontal, 6).padding(.vertical, 2)
							.background((item.isGitHub ? Color.purple : Color.blue).opacity(0.16), in: Capsule())
							.foregroundStyle(item.isGitHub ? Color.purple : Color.blue)
						if let version = item.app.currentVersion {
							Text("v\(version)").font(.caption.weight(.semibold))
								.foregroundStyle(Color.accentColor)
						}
					}
					Text(item.sourceName)
						.font(.caption).foregroundStyle(.secondary).lineLimit(1)
				}
				.frame(width: 150, alignment: .leading)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			HomeGetButton(app: item.app, source: item.source, sourceID: item.sourceID)
		}
		.padding(14)
		.homeGlass(corner: 20)
	}

	// MARK: - Suggested

	private var _suggestedSection: some View {
		_shelf(
			HomeSectionID.suggested.title,
			subtitle: .localized("Featured and newest from your sources"),
			section: .suggested,
			seeAll: AnyView(_seeAllPage(title: HomeSectionID.suggested.title,
										entries: _visible(_sections.suggested)))
		) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(spacing: 14) {
					ForEach(_suggested) { entry in
						_suggestedCard(entry)
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 4)
			}
			.padding(.horizontal, -20)
		}
	}

	private func _suggestedCard(_ entry: Entry) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			NavigationLink {
				SourceAppsDetailView(source: entry.source, app: entry.app)
			} label: {
				VStack(alignment: .leading, spacing: 10) {
					if let shot = entry.app.currentScreenshotURLs.first {
						LazyImage(url: shot) { state in
							if let image = state.image {
								image.resizable().scaledToFill()
							} else {
								Color.secondary.opacity(0.15)
							}
						}
						.processors([.resize(width: 600)])
						.frame(width: 256, height: 132)
						.clipped()
					}
					HStack(spacing: 10) {
						HomeAppIcon(url: entry.app.iconURL, size: 46)
						VStack(alignment: .leading, spacing: 1) {
							Text(entry.name).font(.subheadline.weight(.semibold)).lineLimit(1)
							Text(entry.subtitle)
								.font(.caption).foregroundStyle(.secondary).lineLimit(1)
						}
						Spacer(minLength: 4)
					}
					.padding(.horizontal, 12)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			HStack {
				Text(_tileMeta(entry))
					.font(.caption).foregroundStyle(.secondary).lineLimit(1)
				Spacer()
				_getButton(entry)
			}
			.padding(.horizontal, 12)
			.padding(.top, 8)
			.padding(.bottom, 12)
		}
		.frame(width: 256)
		.homeGlass(corner: 20)
		.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
		.contextMenu { _rowMenu(entry) }
	}

	// MARK: - Recently Added

	private var _recentlyAddedSection: some View {
		_shelf(
			HomeSectionID.recentlyAdded.title,
			subtitle: .localized("Newest across your sources"),
			section: .recentlyAdded,
			seeAll: AnyView(_seeAllPage(title: HomeSectionID.recentlyAdded.title,
										entries: _visible(_sections.recent)))
		) {
			// App Store style: 3 rows stacked, scrolling sideways,
			// next column peeking.
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHGrid(rows: [GridItem(.fixed(68), spacing: 0),
								 GridItem(.fixed(68), spacing: 0),
								 GridItem(.fixed(68), spacing: 0)],
						  spacing: 18) {
					ForEach(_recentlyAdded) { entry in
						_appStoreRow(entry)
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 2)
			}
			.padding(.horizontal, -20)
		}
	}

	private func _tileMeta(_ entry: Entry) -> String {
		var parts: [String] = []
		if let version = entry.version { parts.append("v\(version)") }
		if entry.date != .distantPast, let dateText = entry.dateText { parts.append(dateText) }
		return parts.isEmpty ? " " : parts.joined(separator: " · ")
	}

	/// Small App Store-style row: icon, name, version/date, working pill.
	/// Plain (no per-row glass) so 3-row shelves stay light to scroll.
	private func _appStoreRow(_ entry: Entry) -> some View {
		HStack(spacing: 12) {
			NavigationLink {
				SourceAppsDetailView(source: entry.source, app: entry.app)
			} label: {
				HStack(spacing: 12) {
					HomeAppIcon(url: entry.app.iconURL, size: 52)
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.name)
							.font(.subheadline.weight(.semibold))
							.lineLimit(1)
						Text(_tileMeta(entry))
							.font(.caption).foregroundStyle(.secondary)
							.lineLimit(1)
					}
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			Spacer(minLength: 8)
			_getButton(entry)
		}
		.frame(width: 300, height: 67)
		.overlay(alignment: .bottom) { Divider().opacity(0.5) }
		.contextMenu { _rowMenu(entry) }
	}

	// MARK: - Newest from your top sources

	private var _topSourcesSection: some View {
		_shelf(
			HomeSectionID.topSources.title,
			subtitle: .localized("Your biggest sources, newest apps first"),
			section: .topSources
		) {
			VStack(alignment: .leading, spacing: 22) {
				ForEach(_topSourceRows) { row in
					VStack(alignment: .leading, spacing: 10) {
						HStack(spacing: 10) {
							HomeAppIcon(url: row.source.iconURL, size: 32)
							Text(row.source.name ?? "").font(.headline).lineLimit(1)
							Text(String(format: .localized("%d apps"), row.source.apps.count))
								.font(.caption).foregroundStyle(.secondary)
							Spacer()
							NavigationLink {
								_seeAllPage(title: row.source.name ?? .localized("Source"),
											entries: _visible(
												_sections.topRows.first { $0.sourceKey == row.sourceKey }?.apps ?? row.apps))
							} label: {
								Text(.localized("See All"))
									.font(.subheadline.weight(.semibold))
							}
						}
						.contextMenu {
							Button(.localized("Hide Source from Home"), systemImage: "eye.slash") {
								_prefs.hideSource(sourceKey: row.sourceKey, name: row.source.name ?? "")
							}
						}
						ScrollView(.horizontal, showsIndicators: false) {
							LazyHGrid(rows: [GridItem(.fixed(68), spacing: 0),
											 GridItem(.fixed(68), spacing: 0),
											 GridItem(.fixed(68), spacing: 0)],
									  spacing: 18) {
								ForEach(row.apps) { entry in
									_appStoreRow(entry)
								}
							}
							.padding(.horizontal, 20)
							.padding(.vertical, 2)
						}
						.padding(.horizontal, -20)
					}
				}
			}
		}
	}

	// MARK: - GitHub releases

	private var _gitHubSection: some View {
		_shelf(
			HomeSectionID.gitHub.title,
			subtitle: .localized("Newest first"),
			section: .gitHub,
			seeAll: AnyView(_seeAllPage(title: HomeSectionID.gitHub.title,
										entries: _visible(_sections.gitHub)))
		) {
			_entryList(_gitHubReleases, badge: { $0.app.beta == true ? "BETA" : nil })
		}
	}

	// MARK: - Telegram channels

	private var _telegramSection: some View {
		_shelf(
			HomeSectionID.telegram.title,
			subtitle: .localized("Important channels — pinned first"),
			section: .telegram,
			seeAll: AnyView(TelegramFilesView())
		) {
			if _importantChannels.isEmpty {
				NavigationLink {
					TelegramFilesView()
				} label: {
					HStack(spacing: 12) {
						Image(systemName: "paperplane.circle.fill")
							.font(.largeTitle).foregroundStyle(.blue)
						VStack(alignment: .leading, spacing: 2) {
							Text(.localized("IPAs from Telegram")).font(.headline)
							Text(_telegram.isConnected
								 ? .localized("Pin channels to see them here")
								 : .localized("Connect to browse channel files"))
								.font(.subheadline).foregroundStyle(.secondary)
						}
						Spacer()
						Image(systemName: "chevron.right").foregroundStyle(.secondary)
					}
					.padding(16)
					.homeGlass(corner: 20)
				}
				.buttonStyle(PressableStyle())
			} else {
				ScrollView(.horizontal, showsIndicators: false) {
					LazyHStack(spacing: 14) {
						ForEach(_importantChannels) { chat in
							// Straight into the channel, not the list.
							NavigationLink {
								TelegramChatFilesView(chat: chat)
							} label: {
								VStack(spacing: 8) {
									ZStack(alignment: .topTrailing) {
										ChannelAvatar(chat: chat, size: 58)
										if _pinnedIds.contains(chat.id) {
											Image(systemName: "pin.fill")
												.font(.caption2.weight(.bold))
												.foregroundStyle(.white)
												.padding(4)
												.background(Color.orange, in: Circle())
												.offset(x: 4, y: -4)
										}
									}
									Text(chat.title)
										.font(.caption.weight(.semibold))
										.lineLimit(1)
										.frame(width: 76)
									Text(String(format: .localized("%d files"), chat.fileCount))
										.font(.caption2).foregroundStyle(.secondary)
								}
								.padding(12)
								.homeGlass(corner: 20)
							}
							.buttonStyle(PressableStyle())
							.contextMenu {
								Button(.localized("Hide from Home"), systemImage: "eye.slash") {
									_prefs.hideChannel(id: chat.id, title: chat.title)
								}
							}
						}
					}
					.padding(.horizontal, 20)
					.padding(.vertical, 4)
				}
				.padding(.horizontal, -20)
			}
		}
	}

	// MARK: - Today (source news)

	private var _todaySection: some View {
		_shelf(
			HomeSectionID.todayNews.title,
			subtitle: .localized("From your sources"),
			section: .todayNews
		) {
			LazyVStack(spacing: 14) {
				ForEach(Array(_news.enumerated()), id: \.offset) { _, pair in
					_todayCard(source: pair.source, item: pair.item)
				}
			}
		}
	}

	@ViewBuilder
	private func _todayCard(source: ASRepository, item: ASRepository.News) -> some View {
		let base = Color(red: 0.05, green: 0.12, blue: 0.22)
		let linkedApp = item.appID.flatMap { id in source.apps.first { $0.id == id } }
		let card = ZStack(alignment: .topLeading) {
			VStack(spacing: 0) {
				ZStack(alignment: .bottomLeading) {
					if let image = item.allImageURLs.first {
						Color.clear.frame(height: 340).overlay {
							LazyImage(url: image) { state in
								if let img = state.image { img.resizable().scaledToFill() }
								else { LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing) }
							}.processors([.resize(width: 900)])
						}.clipped()
					} else {
						LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing).frame(height: 340)
					}
					LinearGradient(colors: [.clear, base], startPoint: .center, endPoint: .bottom)
					VStack(alignment: .leading, spacing: 6) {
						Text((source.name ?? "").uppercased())
							.font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.75))
						Text(item.title)
							.font(.system(size: 28, weight: .bold)).foregroundStyle(.white).lineLimit(3)
						if !item.caption.isEmpty {
							Text(item.caption).font(.body).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
						}
					}.padding(20)
				}
				HStack(spacing: 14) {
					HomeAppIcon(url: linkedApp?.iconURL ?? source.iconURL, size: 58)
					VStack(alignment: .leading, spacing: 2) {
						Text(linkedApp?.currentName ?? source.name ?? "").font(.headline).foregroundStyle(.white).lineLimit(1)
						Text(linkedApp?.subtitle ?? item.date?.date.formatted(.relative(presentation: .named)) ?? "")
							.font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
					}
					Spacer(minLength: 8)
					if let linkedApp {
						HomeGetButton(app: linkedApp, source: source, style: .onImage)
					}
				}
				.padding(20).background(base)
			}
			Text(item.pinned ? .localized("PINNED") : .localized("HAPPENING NOW"))
				.font(.caption.weight(.bold)).foregroundStyle(.white)
				.padding(.horizontal, 14).padding(.vertical, 8)
				.background(base, in: UnevenRoundedRectangle(topLeadingRadius: 24, bottomLeadingRadius: 0, bottomTrailingRadius: 16, topTrailingRadius: 0, style: .continuous))
		}
		.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
		.shadow(color: .black.opacity(0.2), radius: 12, y: 6)
		// Link sits behind the card so the Get pill stays tappable.
		if let linkedApp {
			card.background {
				NavigationLink { SourceAppsDetailView(source: source, app: linkedApp) } label: { Color.clear }
					.buttonStyle(.plain)
			}
		} else if let url = item.url {
			card.background { Link(destination: url) { Color.clear } }
		} else { card }
	}

	// MARK: - Categories + top apps

	private var _topSection: some View {
		_shelf(
			_category ?? HomeSectionID.topApps.title,
			subtitle: .localized("Newest from your sources"),
			section: .topApps,
			seeAll: AnyView(_seeAllPage(
				title: _category ?? HomeSectionID.topApps.title,
				entries: _visible(_category.flatMap { _sections.topByCategory[$0] } ?? _sections.topAll),
				ranked: true))
		) {
			VStack(alignment: .leading, spacing: 12) {
				if !_categories.isEmpty { _categoriesRow }
				_entryList(_topApps, ranked: true)
					.animation(.easeInOut(duration: 0.25), value: _category)
			}
		}
	}

	private var _categoriesRow: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			LazyHStack(spacing: 10) {
				_chip(title: .localized("All"), count: _entries.count, selected: _category == nil) {
					_category = nil
				}
				ForEach(_categories, id: \.name) { category in
					_chip(title: category.name, count: category.count,
						  selected: _category == category.name) {
						_category = _category == category.name ? nil : category.name
					}
				}
			}
			.padding(.horizontal, 20)
			.padding(.vertical, 4)
		}
		.padding(.horizontal, -20)
	}

	private func _chip(title: String, count: Int, selected: Bool,
					   action: @escaping () -> Void) -> some View {
		Button(action: action) {
			HStack(spacing: 6) {
				Text(title).font(.subheadline.weight(.semibold))
				Text("\(count)")
					.font(.caption.weight(.bold))
					.foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
			}
			.padding(.horizontal, 14).padding(.vertical, 9)
			.background(selected ? Color.accentColor : Color(uiColor: .secondarySystemFill),
						in: Capsule())
			.foregroundStyle(selected ? .white : .primary)
		}
		.buttonStyle(PressableStyle(scale: 0.94))
	}

	// MARK: - Shared pieces

	/// App Store shelf: hairline, bold title + gray subtitle, See All
	/// on the right. Long-pressing the header hides/edits the section.
	private func _shelf<Content: View>(
		_ title: String,
		subtitle: String?,
		section: HomeSectionID? = nil,
		seeAll: AnyView? = nil,
		@ViewBuilder content: () -> Content
	) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			Divider()
			HStack(alignment: .firstTextBaseline, spacing: 12) {
				VStack(alignment: .leading, spacing: 1) {
					Text(title).font(.title2.weight(.bold))
					if let subtitle {
						Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
					}
				}
				Spacer()
				if let seeAll {
					NavigationLink {
						seeAll
					} label: {
						Text(.localized("See All"))
							.font(.subheadline.weight(.semibold))
					}
				}
			}
			.contentShape(Rectangle())
			.contextMenu {
				if let section {
					Button(.localized("Hide Section"), systemImage: "eye.slash") {
						_prefs.setSection(section, hidden: true)
					}
					Button(.localized("Edit Home"), systemImage: "slider.horizontal.3") {
						_showEditHome = true
					}
				}
			}
			content()
		}
		.padding(.top, 22)
	}

	private func _entryList(
		_ entries: [Entry],
		ranked: Bool = false,
		badge: ((Entry) -> String?)? = nil
	) -> some View {
		// Official App Store collection card grouping.
		LazyVStack(spacing: 0) {
			ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
				_appRow(entry, rank: ranked ? index + 1 : nil, badge: badge?(entry))
				if index < entries.count - 1 {
					Divider().padding(.leading, ranked ? 104 : 76)
				}
			}
		}
		.padding(.horizontal, 18)
		.padding(.vertical, 8)
		.background(Color(uiColor: .secondarySystemGroupedBackground),
					in: RoundedRectangle(cornerRadius: 24, style: .continuous))
	}

	private func _appRow(_ entry: Entry, rank: Int? = nil, badge: String? = nil) -> some View {
		HStack(spacing: 14) {
			NavigationLink {
				SourceAppsDetailView(source: entry.source, app: entry.app)
			} label: {
				HStack(spacing: 14) {
					if let rank {
						Text("\(rank)")
							.font(.title3.weight(.bold))
							.foregroundStyle(.secondary)
							.frame(width: 28)
					}
					HomeAppIcon(url: entry.app.iconURL, size: 62)
					VStack(alignment: .leading, spacing: 2) {
						HStack(spacing: 6) {
							Text(entry.name).font(.headline).lineLimit(1)
							if let badge {
								Text(badge)
									.font(.caption2.weight(.bold))
									.padding(.horizontal, 6).padding(.vertical, 2)
									.background(.orange.opacity(0.2), in: Capsule())
									.foregroundStyle(.orange)
							}
						}
						Text(entry.subtitle)
							.font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
						HStack(spacing: 8) {
							if let version = entry.version {
								Text("v\(version)")
							}
							if entry.date != .distantPast {
								Text(entry.dateText ?? "")
							}
							if let category = entry.app.category {
								Text(category)
							}
						}
						.font(.caption).foregroundStyle(.secondary)
					}
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			Spacer(minLength: 8)
			_getButton(entry)
		}
		.padding(.vertical, 10)
		.contextMenu { _rowMenu(entry) }
	}

	private func _getButton(_ entry: Entry, style: HomeGetButton.Style = .standard) -> some View {
		HomeGetButton(
			app: entry.app, source: entry.source, sourceID: entry.sourceID, style: style,
			onHideFromHome: { _prefs.hideApp(appKey: entry.appKey, name: entry.name) },
			onHideSourceFromHome: {
				_prefs.hideSource(sourceKey: entry.sourceKey, name: entry.source.name ?? "")
			}
		)
	}

	@ViewBuilder
	private func _rowMenu(_ entry: Entry) -> some View {
		SourceAppMenu(app: entry.app, repository: entry.source, sourceID: entry.sourceID)
		Divider()
		Button(.localized("Hide from Home"), systemImage: "eye.slash") {
			_prefs.hideApp(appKey: entry.appKey, name: entry.name)
		}
		Button(.localized("Hide Source from Home"), systemImage: "eye.slash.circle") {
			_prefs.hideSource(sourceKey: entry.sourceKey, name: entry.source.name ?? "")
		}
	}

	/// See All page for a shelf: the same rows, longer list.
	private func _seeAllPage(title: String, entries: [Entry], ranked: Bool = false) -> some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 0) {
				_entryList(entries, ranked: ranked)
			}
			.padding(.horizontal, 20)
			.padding(.bottom, 32)
		}
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.large)
	}

	private var _emptyState: some View {
		VStack(spacing: 10) {
			Image(systemName: "square.stack.3d.up.slash")
				.font(.largeTitle).foregroundStyle(.secondary)
			Text(.localized("No sources yet")).font(.headline)
			Text(.localized("Add a source and its apps, news and releases will fill this page."))
				.font(.subheadline).foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
			Button(.localized("Go to Sources")) {
				TabSelectionObserver.shared.selectedTab = .sources
			}
			.buttonStyle(.borderedProminent)
		}
		.frame(maxWidth: .infinity)
		.padding(28)
		.homeGlass(corner: 24)
		.padding(.top, 22)
	}
}

// MARK: - Edit Home

/// Reorder/hide Home sections and unhide apps, sources and channels.
private struct EditHomeView: View {
	@ObservedObject private var _prefs = HomePreferences.shared
	@ObservedObject private var _telegram = TelegramFilesModel.shared
	@Environment(\.dismiss) private var _dismiss
	@State private var _editMode: EditMode = .active

	var body: some View {
		NavigationStack {
			List {
				Section {
					ForEach(_prefs.order) { section in
						Toggle(isOn: Binding(
							get: { !_prefs.isSectionHidden(section) },
							set: { _prefs.setSection(section, hidden: !$0) }
						)) {
							Label(section.title, systemImage: section.systemImage)
						}
					}
					.onMove { source, destination in
						_prefs.moveSections(from: source, to: destination)
					}
				} header: {
					Text(.localized("Sections"))
				} footer: {
					Text(.localized("Drag to reorder. Turn a section off to hide it from Home."))
				}

				if !_prefs.hiddenApps.isEmpty {
					Section {
						ForEach(Array(_prefs.hiddenApps).sorted(), id: \.self) { appKey in
							_hiddenRow(title: appKey.split(separator: "|").last.map(String.init) ?? appKey) {
								_prefs.unhideApp(appKey: appKey)
							}
						}
					} header: {
						Text(.localized("Hidden Apps"))
					}
				}
				if !_prefs.hiddenSources.isEmpty {
					Section {
						ForEach(Array(_prefs.hiddenSources).sorted(), id: \.self) { sourceKey in
							_hiddenRow(title: sourceKey) {
								_prefs.unhideSource(sourceKey: sourceKey)
							}
						}
					} header: {
						Text(.localized("Hidden Sources"))
					}
				}
				if !_prefs.hiddenChannels.isEmpty {
					Section {
						ForEach(Array(_prefs.hiddenChannels).sorted(), id: \.self) { channelID in
							_hiddenRow(title: _telegram.chats.first { $0.id == channelID }?.title
									   ?? "\(channelID)") {
								_prefs.unhideChannel(id: channelID)
							}
						}
					} header: {
						Text(.localized("Hidden Channels"))
					}
				}

				Section {
					Button(.localized("Reset Home"), systemImage: "arrow.counterclockwise") {
						withAnimation { _prefs.reset() }
					}
					.disabled(_prefs.isDefault)
				}
			}
			.navigationTitle(.localized("Edit Home"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button(.localized("Done")) { _dismiss() }
						.fontWeight(.semibold)
				}
				ToolbarItem(placement: .topBarLeading) {
					EditButton()
				}
			}
			.environment(\.editMode, $_editMode)
		}
	}

	private func _hiddenRow(title: String, unhide: @escaping () -> Void) -> some View {
		HStack {
			Text(title).lineLimit(1)
			Spacer()
			Button(.localized("Unhide")) { unhide() }
				.font(.subheadline.weight(.semibold))
		}
	}
}

// Isolated so download progress ticks re-render only this strip,
// never the whole Home page.
private struct HomeDownloadingSection: View {
	@ObservedObject private var _downloads = DownloadManager.shared
	var body: some View {
		let active = _downloads.downloads.filter { $0.phase != .completed }
		if !active.isEmpty {
			VStack(alignment: .leading, spacing: 12) {
				Divider()
				Text(.localized("Downloading")).font(.title2.weight(.bold))
				ForEach(active) { d in
					Button { TabSelectionObserver.shared.selectedTab = .downloads } label: {
						HStack(spacing: 12) {
							Image(systemName: "arrow.down.circle.fill").font(.title).foregroundStyle(Color.accentColor)
							VStack(alignment: .leading, spacing: 4) {
								Text(d.fileName).font(.headline).lineLimit(1)
								ProgressView(value: d.phaseProgress).tint(Color.accentColor)
							}
							Text("\(Int(d.phaseProgress * 100))%").font(.subheadline.weight(.bold)).foregroundStyle(Color.accentColor)
						}.padding(14).homeGlass(corner: 20)
					}.buttonStyle(PressableStyle())
				}
			}
			.padding(.top, 22)
		}
	}
}
