//
//  HomeView.swift
//  RyukSign
//
//  App Store-style Home tab, fed only by real data already in the app:
//  sources, library updates, GitHub releases, downloads, the selected
//  certificate and pinned Telegram channels. No placeholder numbers.
//

import SwiftUI
import CoreData
import AltSourceKit
import NukeUI

struct HomeView: View {
	@ObservedObject private var _sourcesVM = SourcesViewModel.shared
	@ObservedObject private var _updates = AppUpdateChecker.shared
	@ObservedObject private var _telegram = TelegramFilesModel.shared
	@ObservedObject private var _selfUpdate = SelfUpdateManager.shared
	@State private var _showSelfUpdate = false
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

	private struct Entry: Identifiable, Sendable {
		let source: ASRepository
		let app: ASRepository.App
		let isGitHub: Bool
		let id: String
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
	/// horizontal scroll on Home).
	private struct SourceRow: Identifiable, Sendable {
		let source: ASRepository
		let apps: [Entry]
		var id: String { source.id ?? source.name ?? apps.first?.id ?? "" }
	}

	// Sections are computed ONCE per sources change, off the main thread,
	// and cached. Body must never sort/filter every app: with big sources
	// that was re-run on every render (and every download progress tick),
	// which froze Home on open.
	private struct Sections: Sendable {
		var entries: [Entry] = []
		var hero: [Entry] = []
		var suggested: [Entry] = []
		var news: [(source: ASRepository, item: ASRepository.News)] = []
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
	private var _hero: [Entry] { _sections.hero }
	private var _suggested: [Entry] { _sections.suggested }
	private var _news: [(source: ASRepository, item: ASRepository.News)] { _sections.news }
	private var _gitHubReleases: [Entry] { _sections.gitHub }
	private var _recentlyAdded: [Entry] { _sections.recent }
	private var _topSourceRows: [SourceRow] { _sections.topRows }
	private var _categories: [(name: String, count: Int)] { _sections.categories }
	private var _topApps: [Entry] {
		_category.flatMap { _sections.topByCategory[$0] } ?? _sections.topAll
	}

	private var _sourcesKey: Int {
		var hasher = Hasher()
		for (alt, repo) in _sourcesVM.sources {
			hasher.combine(alt.sourceURL)
			hasher.combine(repo.apps.count)
			hasher.combine(repo.news?.count ?? 0)
			hasher.combine(repo.apps.first?.currentVersion)
		}
		return hasher.finalize()
	}

	private func _rebuildSections() async {
		let pairs: [(repo: ASRepository, isGitHub: Bool)] = _sourcesVM.sources.map { alt, repo in
			(repo, alt.sourceURL.flatMap { GitHubSource.parse($0) } != nil)
		}
		let built = await Task.detached(priority: .userInitiated) { () -> Sections in
			var out = Sections()
			var entries: [Entry] = []
			entries.reserveCapacity(pairs.reduce(0) { $0 + $1.repo.apps.count })
			for (repo, gh) in pairs {
				let featured = Set(repo.featuredApps ?? [])
				let sourceLower = (repo.name ?? "").lowercased()
				for app in repo.apps {
					entries.append(Entry(
						source: repo, app: app, isGitHub: gh,
						id: (repo.id ?? repo.name ?? "") + "/" + app.currentUniqueId,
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
				if out.suggested.count >= 12 { break }
			}
			out.gitHub = Array(byDate.filter(\.isGitHub).prefix(10))
			out.recent = Array(byDate.filter { $0.date != .distantPast }.prefix(12))
			out.topAll = Array(byDate.prefix(15))
			var bySource: [String: [Entry]] = [:]
			var counts: [String: Int] = [:]
			for e in byDate {
				bySource[e.source.id ?? e.source.name ?? "", default: []].append(e)
				if let c = e.app.category?.trimmingCharacters(in: .whitespaces), !c.isEmpty {
					counts[c, default: 0] += 1
					if out.topByCategory[c, default: []].count < 15 {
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
				.map { SourceRow(source: $0[0].source, apps: Array($0.prefix(12))) }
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
				.prefix(3).map { $0 }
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
		for e in _sections.entries where e.nameLower.contains(q) || e.sourceLower.contains(q) {
			out.append(e)
			if out.count >= 20 { break }
		}
		_searchResults = out
	}

	private var _pinnedIds: [Int64] {
		_pinnedRaw.split(separator: ",").compactMap { Int64($0) }
	}

	/// Important channels: pinned first (in pin order), then the rest
	/// by most files. Capped so Home stays light.
	private var _importantChannels: [TelegramChatSummary] {
		let byId = Dictionary(_telegram.chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		let pinned = _pinnedIds.compactMap { byId[$0] }
		let rest = _telegram.chats
			.filter { !_pinnedIds.contains($0.id) }
			.sorted { $0.fileCount > $1.fileCount }
		return Array((pinned + rest).prefix(10))
	}

	// MARK: - Body

	var body: some View {
		NavigationStack {
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 26) {
					// Order, top to bottom: header/search, certificate +
					// downloading, updates, hero/suggested, Recently Added,
					// Top Sources, GitHub releases, important Telegram
					// channels, capped Today news, categories/top apps.
					_header
					if let update = _selfUpdate.available { _selfUpdateBanner(update) }
					_searchBar
					_filterChips
					if !_searchResults.isEmpty { _searchSection }
					if _filter == "For You" {
						_certificateRing
						HomeDownloadingSection()
					}
					if !_updates.updates.isEmpty && (_filter == "For You" || _filter == "Updates") { _updatesSection }
					if !_hero.isEmpty && _filter == "For You" { _heroCarousel }
					if !_suggested.isEmpty && _filter == "For You" { _suggestedSection }
					if !_recentlyAdded.isEmpty && _filter == "For You" { _recentlyAddedSection }
					if !_topSourceRows.isEmpty && _filter == "For You" { _topSourcesSection }
					if !_gitHubReleases.isEmpty && (_filter == "For You" || _filter == "GitHub") { _gitHubSection }
					if _filter == "For You" || _filter == "Telegram" { _telegramSection }
					if !_news.isEmpty && _filter == "For You" { _todaySection }
					if !_categories.isEmpty && _filter == "For You" { _categoriesSection }
					if !_topApps.isEmpty && _filter == "For You" { _topSection }
					if _entries.isEmpty && _sourcesVM.isFinished { _emptyState }
				}
				.padding(.horizontal, 16)
				.padding(.bottom, 28)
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
			.task { await _sourcesVM.fetchSources(Array(_sources)) }
			.task(id: _sourcesKey) { await _rebuildSections() }
			.onChange(of: _search) { _ in _runSearch() }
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
					Text(.localized("RyukSign Update Available"))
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
	}

	// MARK: - Header

	private var _header: some View {
		HStack(alignment: .top, spacing: 12) {
			_headerText
			Spacer()
			_profileAvatar
		}
	}

	/// Profile-like avatar, top-right like App Store; opens the Updates page.
	private var _profileAvatar: some View {
		NavigationLink {
			HomeUpdatesView()
		} label: {
			ZStack(alignment: .topTrailing) {
				ZStack {
					Circle().fill(LinearGradient(colors: [.blue, .purple],
												 startPoint: .topLeading, endPoint: .bottomTrailing))
					Image(systemName: "arrow.triangle.2.circlepath")
						.font(.title3.weight(.semibold))
						.foregroundStyle(.white)
				}
				.frame(width: 42, height: 42)
				.shadow(color: .black.opacity(0.18), radius: 8, y: 4)

				if !_updates.updates.isEmpty {
					Text("\(_updates.updates.count)")
						.font(.caption2.weight(.bold))
						.foregroundStyle(.white)
						.padding(.horizontal, 6).padding(.vertical, 2)
						.background(Color.red, in: Capsule())
						.offset(x: 6, y: -6)
				}
			}
		}
		.buttonStyle(PressableStyle(scale: 0.92))
		.accessibilityLabel(.localized("Updates"))
	}

	private var _headerText: some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
				.font(.caption.weight(.semibold))
				.foregroundStyle(.secondary)
			Text(.localized("Today"))
				.font(.largeTitle.weight(.bold))
			if !_updates.updates.isEmpty {
				Text(String(format: .localized("%d updates waiting for you"), _updates.updates.count))
					.font(.subheadline).foregroundStyle(.secondary)
			}
		}
		.padding(.top, 8)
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
		.padding(.horizontal, 14).padding(.vertical, 12)
		.homeGlass(corner: 16)
	}
	private var _filterChips: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 9) {
				ForEach(["For You", "Updates", "GitHub", "Telegram"], id: \.self) { f in
					Button { _filter = f; TelegramHaptics.tap() } label: {
						Text(.localized(f)).font(.subheadline.weight(.semibold))
							.padding(.horizontal, 16).padding(.vertical, 9)
							.background(_filter == f ? Color.primary : Color.clear, in: Capsule())
							.foregroundStyle(_filter == f ? Color(uiColor: .systemBackground) : .primary)
							.homeGlass(corner: 20)
					}.buttonStyle(PressableStyle(scale: 0.94))
				}
			}.padding(.vertical, 4)
		}
	}
	private var _searchSection: some View {
		_section(title: .localized("Results"), subtitle: nil) {
			LazyVStack(spacing: 10) { ForEach(_searchResults) { _appRow($0) } }
		}
	}
	private var _suggestedSection: some View {
		_section(title: .localized("Suggested for You"), subtitle: .localized("Featured and newest from your sources")) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(spacing: 12) {
					ForEach(_suggested) { entry in
						NavigationLink { SourceAppsDetailView(source: entry.source, app: entry.app) } label: {
							VStack(alignment: .leading, spacing: 8) {
								_icon(entry.app.iconURL, size: 54)
								Text(entry.name).font(.headline).lineLimit(1)
								Text(entry.subtitle)
									.font(.caption).foregroundStyle(.secondary).lineLimit(2)
								Text(.localized("GET")).font(.caption.weight(.bold))
									.padding(.horizontal, 14).padding(.vertical, 5)
									.background(Color.accentColor.opacity(0.16), in: Capsule())
									.foregroundStyle(Color.accentColor)
							}
							.frame(width: 150, alignment: .leading).padding(14)
							.homeGlass(corner: 22)
						}.buttonStyle(PressableStyle())
					}
				}.padding(.vertical, 4)
			}
		}
	}
	private var _certificateRing: some View {
		let cert = Storage.shared.selectedCertificate
		let days = cert?.expiration.map { Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0 }
		return Button { TabSelectionObserver.shared.open(.certificates) } label: {
			HStack(spacing: 16) {
				ZStack {
					Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 8)
					Circle().trim(from: 0, to: cert?.revoked == true ? 0 : min(1, max(0, Double(days ?? 0) / 365)))
						.stroke(cert?.revoked == true ? Color.red : (days ?? 0) > 7 ? Color.green : Color.orange,
								style: StrokeStyle(lineWidth: 8, lineCap: .round))
						.rotationEffect(.degrees(-90))
					Text(cert == nil ? "—" : cert!.revoked ? "✕" : "\(max(0, days ?? 0))d")
						.font(.headline.weight(.bold))
				}.frame(width: 74, height: 74)
				VStack(alignment: .leading, spacing: 3) {
					Text(.localized("Certificate")).font(.headline)
					Text(cert == nil ? .localized("None selected — tap to set up")
						 : cert!.revoked ? .localized("Revoked")
						 : String(format: .localized("Healthy • expires in %d days"), max(0, days ?? 0)))
						.font(.subheadline).foregroundStyle(.secondary)
				}
				Spacer()
				Image(systemName: "chevron.right").foregroundStyle(.secondary)
			}.padding(16).homeGlass(corner: 24)
		}.buttonStyle(PressableStyle())
	}
	// MARK: - Hero carousel

	private var _heroCarousel: some View {
		VStack(spacing: 10) {
			TabView(selection: $_heroIndex) {
				ForEach(Array(_hero.enumerated()), id: \.element.id) { index, entry in
					NavigationLink {
						SourceAppsDetailView(source: entry.source, app: entry.app)
					} label: {
						_heroCard(entry, loadImage: abs(index - _heroIndex) <= 1)
					}
					.buttonStyle(PressableStyle(scale: 0.98))
					.tag(index)
					.padding(.horizontal, 2)
				}
			}
			.tabViewStyle(.page(indexDisplayMode: .never))
			.frame(height: 300)

			HStack(spacing: 6) {
				ForEach(_hero.indices, id: \.self) { index in
					Capsule()
						.fill(index == _heroIndex ? Color.accentColor : Color.secondary.opacity(0.35))
						.frame(width: index == _heroIndex ? 20 : 7, height: 7)
						.animation(.spring(response: 0.35, dampingFraction: 0.8), value: _heroIndex)
				}
			}
		}
	}

	private func _heroCard(_ entry: Entry, loadImage: Bool) -> some View {
		ZStack(alignment: .bottomLeading) {
			if loadImage, let shot = entry.app.currentScreenshotURLs.first {
				LazyImage(url: shot) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
					} else {
						LinearGradient(colors: [.accentColor.opacity(0.7), .purple.opacity(0.7)],
									   startPoint: .topLeading, endPoint: .bottomTrailing)
					}
				}
				.processors([.resize(width: 900)])
			} else {
				LinearGradient(colors: [.accentColor.opacity(0.7), .purple.opacity(0.7)],
							   startPoint: .topLeading, endPoint: .bottomTrailing)
			}
			LinearGradient(colors: [.clear, .black.opacity(0.72)],
						   startPoint: .center, endPoint: .bottom)

			HStack(spacing: 12) {
				_icon(entry.app.iconURL, size: 56)
				VStack(alignment: .leading, spacing: 2) {
					Text(entry.source.name ?? "")
						.font(.caption.weight(.semibold))
						.foregroundStyle(.white.opacity(0.8))
					Text(entry.name)
						.font(.title3.weight(.bold))
						.foregroundStyle(.white)
						.lineLimit(1)
					if !entry.subtitle.isEmpty { let subtitle = entry.subtitle
						Text(subtitle)
							.font(.subheadline)
							.foregroundStyle(.white.opacity(0.85))
							.lineLimit(1)
					}
				}
				Spacer()
				if let version = entry.version {
					Text("v\(version)")
						.font(.caption.weight(.bold))
						.padding(.horizontal, 10).padding(.vertical, 5)
						.homeGlass(corner: 20)
				}
			}
			.padding(16)
		}
		.frame(height: 300)
		.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
		.shadow(color: .black.opacity(0.14), radius: 8, y: 4)
	}

	// MARK: - Updates

	private var _updatesSection: some View {
		_section(
			title: .localized("Updates Available"),
			subtitle: String(format: .localized("%d apps"), _updates.updates.count)
		) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(spacing: 12) {
					ForEach(_updates.updates) { update in
						NavigationLink {
							SourceAppsDetailView(source: update.best.repository, app: update.best.app)
						} label: {
							VStack(alignment: .leading, spacing: 8) {
								_icon(update.best.app.iconURL, size: 52)
								Text(update.name).font(.headline).lineLimit(1)
								Text("\(update.installedVersion) → \(update.best.version)")
									.font(.caption.weight(.semibold))
									.foregroundStyle(Color.accentColor)
								Text(update.best.sourceName)
									.font(.caption).foregroundStyle(.secondary).lineLimit(1)
							}
							.frame(width: 150, alignment: .leading)
							.padding(14)
							.homeGlass(corner: 20)
						}
						.buttonStyle(PressableStyle())
					}
				}
				.padding(.vertical, 4)
			}
		}
	}

	// MARK: - Today (source news)

	private var _todaySection: some View {
		_section(title: .localized("Today"), subtitle: .localized("From your sources")) {
			LazyVStack(spacing: 12) {
				ForEach(Array(_news.enumerated()), id: \.offset) { _, pair in
					_todayCard(source: pair.source, item: pair.item)
				}
			}
		}
	}

	@ViewBuilder
	private func _todayCard(source: ASRepository, item: ASRepository.News) -> some View {
		let card = VStack(alignment: .leading, spacing: 0) {
			if let image = item.allImageURLs.first {
				LazyImage(url: image) { state in
					if let img = state.image {
						img.resizable().scaledToFill()
					} else {
						Color.secondary.opacity(0.15)
					}
				}
				.processors([.resize(width: 800)])
				.frame(height: 170)
				.clipped()
			}
			VStack(alignment: .leading, spacing: 4) {
				HStack(spacing: 6) {
					if item.pinned {
						Image(systemName: "pin.fill").foregroundStyle(.orange)
					}
					Text(source.name ?? "")
						.font(.caption.weight(.semibold))
						.foregroundStyle(.secondary)
						.textCase(.uppercase)
					Spacer()
					if let date = item.date?.date {
						Text(date.formatted(.relative(presentation: .named)))
							.font(.caption).foregroundStyle(.secondary)
					}
				}
				Text(item.title).font(.title3.weight(.bold)).lineLimit(2)
				Text(item.caption)
					.font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
			}
			.padding(16)
		}
		.homeGlass(corner: 24)
		.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

		if let appID = item.appID,
		   let app = source.apps.first(where: { $0.id == appID }) {
			NavigationLink {
				SourceAppsDetailView(source: source, app: app)
			} label: { card }
			.buttonStyle(PressableStyle(scale: 0.98))
		} else if let url = item.url {
			Link(destination: url) { card }
				.buttonStyle(PressableStyle(scale: 0.98))
		} else {
			card
		}
	}

	// MARK: - Recently Added

	private var _recentlyAddedSection: some View {
		_section(title: .localized("Recently Added"), subtitle: .localized("Newest across your sources")) {
			// App Store style, same as top sources: 3 rows stacked,
			// scrolling sideways, next column peeking.
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHGrid(rows: [GridItem(.fixed(68), spacing: 0),
								 GridItem(.fixed(68), spacing: 0),
								 GridItem(.fixed(68), spacing: 0)],
						  spacing: 18) {
					ForEach(_recentlyAdded) { entry in
						_appStoreRow(entry)
					}
				}
				.padding(.vertical, 2)
			}
		}
	}

	// MARK: - Newest from your top sources

	private func _tileMeta(_ entry: Entry) -> String {
		var parts: [String] = []
		if let version = entry.version { parts.append("v\(version)") }
		if entry.date != .distantPast, let dateText = entry.dateText { parts.append(dateText) }
		return parts.isEmpty ? " " : parts.joined(separator: " · ")
	}

	/// Small App Store-style row: icon, name, version/date, GET pill.
	/// Plain (no per-row glass) so 3 rows x 5 sources stay light to scroll.
	private func _appStoreRow(_ entry: Entry) -> some View {
		NavigationLink { SourceAppsDetailView(source: entry.source, app: entry.app) } label: {
			VStack(spacing: 0) {
				HStack(spacing: 12) {
					_icon(entry.app.iconURL, size: 52)
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.name)
							.font(.subheadline.weight(.semibold))
							.lineLimit(1)
						Text(_tileMeta(entry))
							.font(.caption).foregroundStyle(.secondary)
							.lineLimit(1)
					}
					Spacer(minLength: 8)
					Text(.localized("GET")).font(.caption.weight(.bold))
						.padding(.horizontal, 16).padding(.vertical, 6)
						.background(Color.accentColor.opacity(0.16), in: Capsule())
						.foregroundStyle(Color.accentColor)
				}
				.frame(height: 67)
				Divider().opacity(0.5)
			}
			.frame(width: 300)
			.contentShape(Rectangle())
		}.buttonStyle(PressableStyle())
	}

	private var _topSourcesSection: some View {
		_section(title: .localized("Newest From Your Top Sources"),
				 subtitle: .localized("Your biggest sources, newest apps first")) {
			VStack(alignment: .leading, spacing: 20) {
				ForEach(_topSourceRows) { row in
					VStack(alignment: .leading, spacing: 10) {
						HStack(spacing: 10) {
							_icon(row.source.iconURL, size: 34)
							Text(row.source.name ?? "").font(.headline).lineLimit(1)
							Spacer()
							Text(String(format: .localized("%d apps"), row.source.apps.count))
								.font(.caption).foregroundStyle(.secondary)
						}
						// App Store style: 3 rows stacked, scrolling
						// sideways per source, next column peeking.
						ScrollView(.horizontal, showsIndicators: false) {
							LazyHGrid(rows: [GridItem(.fixed(68), spacing: 0),
											 GridItem(.fixed(68), spacing: 0),
											 GridItem(.fixed(68), spacing: 0)],
									  spacing: 18) {
								ForEach(row.apps) { entry in
									_appStoreRow(entry)
								}
							}
							.padding(.vertical, 2)
						}
					}
				}
			}
		}
	}

	// MARK: - GitHub releases

	private var _gitHubSection: some View {
		_section(title: .localized("GitHub Releases"), subtitle: .localized("Newest first")) {
			LazyVStack(spacing: 10) {
				ForEach(_gitHubReleases) { entry in
					_appRow(entry, badge: entry.app.beta == true ? "BETA" : nil)
				}
			}
		}
	}

	// MARK: - Telegram pinned channels

	private var _telegramSection: some View {
		_section(title: .localized("Telegram"), subtitle: .localized("Important channels — pinned first")) {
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
							NavigationLink {
								TelegramFilesView()
							} label: {
								VStack(spacing: 8) {
									ZStack(alignment: .topTrailing) {
										_channelPhoto(chat)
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
						}
					}
					.padding(.vertical, 4)
				}
			}
		}
	}

	@ViewBuilder
	private func _channelPhoto(_ chat: TelegramChatSummary) -> some View {
		if let path = chat.photoPath, let image = UIImage(contentsOfFile: path) {
			Image(uiImage: image)
				.resizable().scaledToFill()
				.frame(width: 58, height: 58)
				.clipShape(Circle())
		} else {
			ZStack {
				Circle().fill(LinearGradient(colors: [.blue, .cyan],
											 startPoint: .topLeading, endPoint: .bottomTrailing))
				Text(String(chat.title.prefix(1)).uppercased())
					.font(.title2.weight(.bold)).foregroundStyle(.white)
			}
			.frame(width: 58, height: 58)
		}
	}

	// MARK: - Categories + top apps

	private var _categoriesSection: some View {
		_section(title: .localized("Categories"), subtitle: nil) {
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
				.padding(.vertical, 4)
			}
		}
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
			.background(selected ? Color.accentColor : Color.clear,
						in: Capsule())
			.homeGlass(corner: 20)
			.foregroundStyle(selected ? .white : .primary)
		}
		.buttonStyle(PressableStyle(scale: 0.94))
	}

	private var _topSection: some View {
		_section(
			title: _category ?? .localized("Top Apps"),
			subtitle: .localized("Newest from your sources")
		) {
			LazyVStack(spacing: 10) {
				ForEach(Array(_topApps.enumerated()), id: \.element.id) { index, entry in
					_appRow(entry, rank: index + 1)
				}
			}
			.animation(.easeInOut(duration: 0.25), value: _category)
		}
	}

	// MARK: - Shared pieces

	private func _appRow(_ entry: Entry, rank: Int? = nil, badge: String? = nil) -> some View {
		NavigationLink {
			SourceAppsDetailView(source: entry.source, app: entry.app)
		} label: {
			HStack(spacing: 12) {
				if let rank {
					Text("\(rank)")
						.font(.title3.weight(.bold))
						.foregroundStyle(.secondary)
						.frame(width: 28)
				}
				_icon(entry.app.iconURL, size: 54)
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
						.font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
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
				Spacer()
				Image(systemName: "chevron.right")
					.font(.caption.weight(.semibold))
					.foregroundStyle(.tertiary)
			}
			.padding(12)
			.homeGlass(corner: 20)
		}
		.buttonStyle(PressableStyle())
	}

	@ViewBuilder
	private func _icon(_ url: URL?, size: CGFloat) -> some View {
		if let url {
			LazyImage(url: url) { state in
				if let image = state.image {
					image.resizable().scaledToFill()
				} else {
					_iconPlaceholder(size: size)
				}
			}
			.processors([.resize(width: size * 3)])
			.frame(width: size, height: size)
			.clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
		} else {
			_iconPlaceholder(size: size)
		}
	}

	private func _iconPlaceholder(size: CGFloat) -> some View {
		ZStack {
			RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
				.fill(Color.secondary.opacity(0.18))
			Image(systemName: "app.dashed")
				.foregroundStyle(.secondary)
		}
		.frame(width: size, height: size)
	}

	private func _section<Content: View>(title: String, subtitle: String?,
										 @ViewBuilder content: () -> Content) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			VStack(alignment: .leading, spacing: 1) {
				Text(title).font(.title2.weight(.bold))
				if let subtitle {
					Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
				}
			}
			content()
		}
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
	}
}

// MARK: - Updates page (opened from the profile avatar)

/// Apps needing an update, each with the source the update comes from,
/// installed -> new version, and an Update button. Other sources can be
/// picked when more than one source offers the update.
struct HomeUpdatesView: View {
	@ObservedObject private var _checker = AppUpdateChecker.shared
	@ObservedObject private var _downloads = DownloadManager.shared
	@State private var _appeared = false

	var body: some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 12) {
				if _checker.updates.isEmpty {
					_empty
				} else {
					Text(String(format: .localized("%d apps need an update"), _checker.updates.count))
						.font(.subheadline).foregroundStyle(.secondary)
					ForEach(Array(_checker.updates.enumerated()), id: \.element.id) { index, update in
						_row(update)
							.opacity(_appeared ? 1 : 0)
							.offset(y: _appeared ? 0 : 12)
							.animation(.spring(response: 0.45, dampingFraction: 0.85)
								.delay(Double(min(index, 10)) * 0.04), value: _appeared)
					}
				}
			}
			.padding(16)
		}
		.navigationTitle(.localized("Updates"))
		.navigationBarTitleDisplayMode(.large)
		.onAppear {
			withAnimation { _appeared = true }
		}
	}

	private var _empty: some View {
		VStack(spacing: 10) {
			Image(systemName: "checkmark.circle.fill")
				.font(.largeTitle).foregroundStyle(.green)
			Text(.localized("Up to Date")).font(.headline)
			Text(.localized("No newer version in your sources."))
				.font(.subheadline).foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
		}
		.frame(maxWidth: .infinity)
		.padding(28)
		.homeGlass(corner: 24)
	}

	private func _row(_ update: AppUpdate) -> some View {
		HStack(spacing: 12) {
			NavigationLink {
				SourceAppsDetailView(source: update.best.repository, app: update.best.app)
			} label: {
				HStack(spacing: 12) {
					UpdateIcon(update: update)
					VStack(alignment: .leading, spacing: 2) {
						Text(update.name).font(.headline).lineLimit(1)
						Text("\(update.installedVersion) → \(update.best.version)")
							.font(.subheadline.weight(.semibold))
							.foregroundStyle(Color.accentColor)
						Label(update.best.sourceName, systemImage: "square.stack.3d.up")
							.font(.caption).foregroundStyle(.secondary).lineLimit(1)
						if update.candidates.count > 1 {
							Text(String(format: .localized("Also in %d other sources"),
										update.candidates.count - 1))
								.font(.caption2).foregroundStyle(.secondary)
						}
					}
				}
			}
			.buttonStyle(PressableStyle(scale: 0.98))

			Spacer(minLength: 8)

			if let download = _downloads.download(for: update) {
				DownloadProgressButton(download: download)
			} else if update.candidates.count > 1 {
				NavigationLink {
					UpdatePickerView(route: UpdateRoute(key: update.id, sourceIDs: nil))
				} label: {
					Text(.localized("UPDATE"))
						.font(.caption.weight(.bold))
						.padding(.horizontal, 16).padding(.vertical, 7)
						.background(Color.accentColor.opacity(0.16), in: Capsule())
						.foregroundStyle(Color.accentColor)
				}
				.buttonStyle(PressableStyle(scale: 0.94))
			} else {
				Button {
					TelegramHaptics.tap()
					DownloadManager.shared.startDownload(for: update.best.app, from: update.best.sourceID)
				} label: {
					Text(.localized("UPDATE"))
						.font(.caption.weight(.bold))
						.padding(.horizontal, 16).padding(.vertical, 7)
						.background(Color.accentColor.opacity(0.16), in: Capsule())
						.foregroundStyle(Color.accentColor)
				}
				.buttonStyle(PressableStyle(scale: 0.94))
			}
		}
		.padding(14)
		.homeGlass(corner: 22)
	}
}

// Isolated so download progress ticks re-render only this row,
// never the whole Home page.
private struct HomeDownloadingSection: View {
	@ObservedObject private var _downloads = DownloadManager.shared
	var body: some View {
		let active = _downloads.downloads.filter { $0.phase != .completed }
		if !active.isEmpty {
			VStack(alignment: .leading, spacing: 12) {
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
		}
	}
}


// Same glass look as telegramGlass, minus the per-card shadow: Home has
// dozens of cards on screen and shadow rendering was a scroll cost.
private struct HomeGlass: ViewModifier {
	let corner: CGFloat
	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content.glassEffect(.regular, in: .rect(cornerRadius: corner))
		} else { material(content) }
		#else
		material(content)
		#endif
	}
	private func material(_ content: Content) -> some View {
		content
			.background(.thinMaterial, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
				.strokeBorder(.white.opacity(0.16), lineWidth: 0.7))
	}
}
private extension View {
	func homeGlass(corner: CGFloat) -> some View { modifier(HomeGlass(corner: corner)) }
}
