//
//  HomeView.swift
//  RyukSign
//
//  Full-bleed swipeable hero (apps + games) over an Odysseus-style
//  Discover Home (midnight theme, 3-row shelves; adapted from
//  Odysseus, GPL-3.0 — see README credits),
//  keeping WasmSign profile/bell/certificate/Telegram/GitHub/updates, fed only by real data already in the app: sources,
//  library updates, new versions, GitHub releases, downloads, the
//  selected certificate and pinned Telegram channels. Sections can be
//  reordered/hidden and apps/sources/channels hidden from Home via
//  HomePreferences; every shelf has a See All page and every GET pill
//  actually downloads (OPEN/UPDATE when applicable).
//

import SwiftUI
import PhotosUI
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
	/// App Store-style profile button next to the bell (Settings toggle).
	@AppStorage("wasm.profileButtonEnabled") private var _profileButtonEnabled = true
	@AppStorage(WasmProfileStore.nameKey) private var _profileName = ""
	@State private var _showProfileSettings = false
	@State private var _showProfileEditor = false
	@AppStorage("telegramPinnedChatIds") private var _pinnedRaw = ""
	/// Hero presentation + custom background (Settings > Appearance).
	@AppStorage(WasmHeroStyle.key) private var _heroStyleRaw = WasmHeroStyle.fullBleed.rawValue
	@AppStorage(WasmBackgroundStore.pathKey) private var _bgPath = ""
	@AppStorage(WasmBackgroundStore.urlKey) private var _bgURL = ""
	private var _heroStyle: WasmHeroStyle { WasmHeroStyle(rawValue: _heroStyleRaw) ?? .fullBleed }

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
	) private var _sources: FetchedResults<AltSource>

	@State private var _category: String?
	@State private var _filter = "For You"
	@State private var _heroPage = 0
	/// Offset into the hero pool: advances each full cycle so the
	/// ~10 visible cards keep changing instead of staying fixed.
	@State private var _heroRotation = 0
	/// Status-bar height, measured from the root geometry, so the
	/// hero artwork can extend up behind the status bar (the
	/// ScrollView's own safe-area inset would otherwise leave a
	/// black strip above it). 47 is the notched-iPhone default
	/// until the first measurement lands.
	@State private var _topSafeInset: CGFloat = 47
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	@Environment(\.layoutDirection) private var _layoutDirection
	@Environment(\.colorScheme) private var _colorScheme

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
		var top10: [Entry] = []
	}
	/// Instant Home: last built sections survive view recreation
	/// (tab switches, language flips) so Home paints immediately
	/// while fresh data loads behind it; cold launches paint from
	/// the on-disk source cache (SourcesViewModel preload).
	private static var _cachedSections = Sections()
	@State private var _sections = HomeView._cachedSections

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

	/// Larger rotating pool (featured + newest, games/apps mixed).
	private var _heroPool: [Entry] { _visible(_sections.hero) }
	/// About 10 cards at a time, taken as a wrapping window over
	/// the pool. The window moves on every full auto-advance cycle
	/// (and the pool itself is rebuilt on every source update), so
	/// the hero keeps surfacing different apps/games, never a
	/// fixed set. Swiping still moves between the visible cards.
	private var _hero: [Entry] {
		let pool = _heroPool
		guard pool.count > 10 else { return pool }
		let start = _heroRotation % pool.count
		return (0..<10).map { pool[(start + $0) % pool.count] }
	}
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
	private var _top10: [Entry] { _visible(_sections.top10, limit: 10) }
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
		hasher.combine(_sourcesVM.isFinished)
		return hasher.finalize()
	}

	private func _rebuildSections() async {
		let pairs: [(repo: ASRepository, sourceID: String?, isGitHub: Bool)] =
			_sourcesVM.sources.map { alt, repo in
				(repo, alt.identifier, alt.sourceURL.flatMap { GitHubSource.parse($0) } != nil)
			}
		let globallyHidden = SourceCollections.shared.hiddenApps
		// Hero is intentionally NOT fixed: no persisted/daily set.
		// The pool is rebuilt from the live catalog on every source
		// update (new apps surface immediately) and the visible
		// window rotates through it. Clear the old daily-cache keys
		// left by the short-lived stable-hero build.
		let defaults = UserDefaults.standard
		defaults.removeObject(forKey: "wasm.hero.cachedIDs")
		defaults.removeObject(forKey: "wasm.hero.cachedDay")
		defaults.removeObject(forKey: "wasm.hero.cachedSources")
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
			// Deterministic: date ties break by id, so the same catalog
			// always yields the same order regardless of load order.
			let byDate = entries.sorted {
				if $0.date != $1.date { return $0.date > $1.date }
				return $0.id < $1.id
			}
			// Hero: full-bleed paging cards mixing games and apps.
			// Featured first, then newest with real artwork; alternate
			// game / app so swiping shows both, deduped by bundle id.
			let featured = byDate.filter(\.isFeatured)
			let heroPool = featured + byDate.filter { $0.hasScreenshots && !$0.isFeatured }
			func isGame(_ e: Entry) -> Bool {
				(e.app.category ?? "").lowercased().contains("game")
			}
			var heroSeen = Set<String>()
			var games: [Entry] = [], apps: [Entry] = []
			for e in heroPool {
				let key = (e.app.id ?? e.appKey).lowercased()
				guard heroSeen.insert(key).inserted else { continue }
				if isGame(e) { games.append(e) } else { apps.append(e) }
			}
			// Rotating pool, not a fixed set: keep up to 40
			// candidates (featured + newest first, so fresh releases
			// enter at the front on every source refresh) and let
			// the visible ~10-card window cycle through them.
			var hero: [Entry] = []
			while hero.count < 40, !games.isEmpty || !apps.isEmpty {
				if !apps.isEmpty { hero.append(apps.removeFirst()) }
				if hero.count < 40, !games.isEmpty { hero.append(games.removeFirst()) }
			}
			out.hero = hero
			var seen = Set<String>()
			for e in out.hero + byDate where e.hasScreenshots {
				if seen.insert(e.id).inserted { out.suggested.append(e) }
				if out.suggested.count >= 30 { break }
			}
			out.gitHub = Array(byDate.filter(\.isGitHub).prefix(30))
			out.recent = Array(byDate.filter { $0.date != .distantPast }.prefix(36))
			out.topAll = Array(byDate.prefix(30))
			// Top 10 rank cards: newest distinct apps (deduped by
			// bundle id across sources), capped at ten.
			var topSeen = Set<String>()
			for e in byDate where e.hasScreenshots {
				let key = (e.app.id ?? e.appKey).lowercased()
				guard topSeen.insert(key).inserted else { continue }
				out.top10.append(e)
				if out.top10.count >= 10 { break }
			}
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
		// Never blank a painted Home: an empty rebuild (sources
		// still loading / transient failure) keeps the last good
		// sections on screen until real data replaces them.
		guard !built.entries.isEmpty || _sections.entries.isEmpty else { return }
		_sections = built
		HomeView._cachedSections = built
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
		ZStack {
		NavigationStack {
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 0) {
					if _showsHero {
						_heroCarousel(extendsIntoStatusBar: _heroStyle == .fullBleed)
					} else {
						_header
					}
					Group {
					if let update = _selfUpdate.available { _selfUpdateBanner(update) }
					_filterChips
					if _filter == "For You" {
						_certificateStrip
						HomeDownloadingSection()
						ForEach(_prefs.visibleSections) { section in
							// Featured already rendered as the top hero.
							if !(_showsHero && section == .featured) {
								_sectionView(section)
							}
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
				}
				.padding(.bottom, 110)
			}
			.ignoresSafeArea(edges: _showsHero && _heroStyle == .fullBleed ? .top : [])
			.background { _homeBackground }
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
		}
		}
		.background {
			GeometryReader { proxy in
				Color.clear
					.onAppear { _topSafeInset = proxy.safeAreaInsets.top }
					.onChange(of: proxy.safeAreaInsets.top) { _topSafeInset = $0 }
			}
		}
		// Light status-bar content over the hero artwork.
		.toolbarColorScheme(_showsHero && _heroStyle == .fullBleed ? .dark : nil, for: .navigationBar)
		.sheet(isPresented: $_showProfileSettings) {
			SettingsView(onClose: { _showProfileSettings = false })
		}
		.sheet(isPresented: $_showProfileEditor) {
			WasmProfileEditorView()
		}
	}

	@ViewBuilder
	private func _sectionView(_ section: HomeSectionID) -> some View {
		switch section {
		case .featured:
			if !_hero.isEmpty { _heroCarousel() }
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
		case .top10:
			if !_top10.isEmpty { _top10Section }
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
					Text(.localized("WasmSign Update Available"))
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
			.wasmGlassButton(corner: 18)
		}
		.buttonStyle(.plain)
		.padding(.top, 12)
	}

	// MARK: - Header

	/// Compact top row when the hero is not showing (another
	/// filter): bell + profile only, no date/Today text block,
	/// so Home goes straight into chips and sections. Search
	/// lives in the Search tab, not on Home.
	private var _header: some View {
		HStack(alignment: .center, spacing: 12) {
			_notificationsBell()
			Spacer()
			if _profileButtonEnabled { _profileButton }
		}
		.padding(.horizontal, 20)
		.padding(.top, 8)
	}

	/// Full-bleed hero shows only on For You, and only while the
	/// Featured section is not hidden in Edit Home.
	private var _showsHero: Bool {
		_filter == "For You" && !_hero.isEmpty
			&& _prefs.visibleSections.contains(.featured)
	}

	/// Notifications bell; opens the Updates page. Badge counts
	/// installed updates + unseen new versions.
	private func _notificationsBell(onHero: Bool = false) -> some View {
		NavigationLink {
			HomeUpdatesView()
		} label: {
			Image(systemName: "bell.fill")
					.font(.system(size: 19, weight: .medium))
					.foregroundStyle(onHero ? Color.white : Color.primary)
					.frame(width: 44, height: 44)
					.modifier(ClearGlassCircle())
					.overlay(alignment: .topTrailing) {
				if _general.badgeCount > 0 {
					Text("\(_general.badgeCount)")
						.font(.caption2.weight(.bold))
						.foregroundStyle(.white)
						.padding(.horizontal, 6).padding(.vertical, 2)
						.background(Color.red, in: Capsule())
						.offset(x: _layoutDirection == .rightToLeft ? -6 : 6, y: -6)
				}
				}
		}
		.buttonStyle(PressableStyle(scale: 0.92))
		.accessibilityLabel(.localized("Notifications"))
	}

	/// Circular profile avatar next to the bell, exact App Store
	/// placement. Tap opens Settings as a standard sheet;
	/// long-press changes the picture.
	private var _profileButton: some View {
		Button {
			TelegramHaptics.tap()
			_showProfileSettings = true
		} label: {
			WasmProfileAvatarView(size: 44)
				.frame(width: 44, height: 44)
				.overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.7))
		}
		.buttonStyle(PressableStyle(scale: 0.92))
		.contextMenu {
			Button(.localized("Edit Profile"), systemImage: "person.crop.circle.badge.plus") {
				_showProfileEditor = true
			}
			if WasmProfileStore.hasImage {
				Button(.localized("Remove Profile Picture"), systemImage: "trash", role: .destructive) {
					WasmProfileStore.remove()
				}
			}
		}
		.accessibilityLabel(WasmProfileStore.displayName.isEmpty ? .localized("Profile") : WasmProfileStore.displayName)
		.accessibilityHint(.localized("Opens Settings. Long-press to edit your profile."))
	}

	private var _filterChips: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 9) {
				ForEach(["For You", "Updates", "GitHub", "Telegram"], id: \.self) { f in
					Button { _filter = f; TelegramHaptics.tap() } label: {
						Text(.localized(f)).font(.subheadline.weight(.semibold))
							.padding(.horizontal, 18).frame(minHeight: 40)
							.wasmGlassButton(corner: 15)
							.foregroundStyle(_filter == f ? Color.accentColor : .primary)
					}.buttonStyle(PressableStyle(scale: 0.94))
				}
			}
			.padding(.vertical, 8)
		}
		.frame(height: 52)
		// Straight from the hero into the chips with one clean
		// gap; tighter under the compact bell/profile row.
		.padding(.top, _showsHero ? 18 : 8)
	}

	// MARK: - Certificate card

	/// Chic glass card, tinted by status: emerald when healthy, amber
	/// inside a month, orange inside a week, red when revoked/expired,
	/// indigo when none is selected. Ring counts the days left down.
	private var _certificateStrip: some View {
		let cert = Storage.shared.selectedCertificate
		let days = cert?.expiration.map { Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0 }
		let status = _certificateStatus(cert: cert, days: days)
		let nickname = cert?.nickname?.trimmingCharacters(in: .whitespaces)
		return Button { TabSelectionObserver.shared.open(.certificates) } label: {
			ZStack(alignment: .topTrailing) {
				HStack(spacing: 16) {
					_certificateRing(cert: cert, days: days, status: status)
					VStack(alignment: .leading, spacing: 3) {
						Text(verbatim: .localized("Certificate").uppercased())
							.font(.caption2.weight(.bold))
							.foregroundStyle(status.color)
							.kerning(1.1)
						Text(cert == nil ? .localized("Certificate")
							 : (nickname?.isEmpty == false ? nickname! : .localized("Your certificate")))
							.font(.title3.weight(.bold))
							.lineLimit(1)
						Text(status.subtitle)
							.font(.subheadline).foregroundStyle(.secondary)
							.lineLimit(2)
						if let expiration = cert?.expiration {
							Text(String(format: .localized("Expires %@"),
										expiration.formatted(date: .abbreviated, time: .omitted)))
								.font(.caption).foregroundStyle(.secondary)
						}
					}
					Spacer(minLength: 8)
					VStack(alignment: .trailing, spacing: 10) {
						Text(status.pill)
							.font(.caption.weight(.bold))
							.foregroundStyle(status.color)
							.padding(.horizontal, 10).padding(.vertical, 4)
							.background(status.color.opacity(0.16), in: Capsule())
							.overlay(Capsule().strokeBorder(status.color.opacity(0.35), lineWidth: 0.7))
						Image(systemName: "chevron.right")
							.font(.caption.weight(.bold))
							.foregroundStyle(.secondary)
							.frame(width: 28, height: 28)
							.modifier(ClearGlassCircle())
					}
				}
				.padding(14)
			}
			.wasmGlassButton(corner: 22)
		}
		.buttonStyle(PressableStyle(scale: 0.98))
		.padding(.top, 18)
		.accessibilityLabel(Text(verbatim: String.localized("Certificate") + ", " + status.subtitle))
	}

	private struct _CertificateStatus {
		let color: Color
		let pill: String
		let subtitle: String
		let icon: String
	}

	private func _certificateStatus(cert: CertificatePair?, days: Int?) -> _CertificateStatus {
		guard let cert else {
			return _CertificateStatus(
				color: Color(red: 0.42, green: 0.48, blue: 0.96),
				pill: .localized("Set Up"),
				subtitle: .localized("None selected — tap to set up"),
				icon: "plus")
		}
		let left = days ?? 0
		if cert.revoked {
			return _CertificateStatus(color: .red, pill: .localized("Revoked"),
									  subtitle: .localized("Revoked"), icon: "xmark")
		}
		if left < 0 {
			return _CertificateStatus(color: .red, pill: .localized("Expired"),
									  subtitle: .localized("Expired"), icon: "xmark")
		}
		if left <= 7 {
			return _CertificateStatus(
				color: Color(red: 0.98, green: 0.42, blue: 0.12),
				pill: .localized("Expiring Soon"),
				subtitle: String(format: .localized("Expires in %d days"), left),
				icon: "exclamationmark")
		}
		if left <= 30 {
			return _CertificateStatus(
				color: Color(red: 0.97, green: 0.66, blue: 0.08),
				pill: .localized("Expiring Soon"),
				subtitle: String(format: .localized("Expires in %d days"), left),
				icon: "clock.fill")
		}
		return _CertificateStatus(
			color: Color(red: 0.04, green: 0.72, blue: 0.44),
			pill: .localized("Healthy"),
			subtitle: String(format: .localized("Healthy • expires in %d days"), left),
			icon: "checkmark")
	}

	private func _certificateRing(cert: CertificatePair?, days: Int?, status: _CertificateStatus) -> some View {
		let fraction = (cert == nil || cert!.revoked) ? 0
			: min(1, max(0, Double(days ?? 0) / 365))
		return ZStack {
			Circle()
				.stroke(Color.primary.opacity(0.12),
						style: StrokeStyle(lineWidth: 7, dash: cert == nil ? [4, 5] : []))
			Circle()
				.trim(from: 0, to: fraction)
				.stroke(LinearGradient(colors: [status.color, status.color.opacity(0.55)],
									   startPoint: .top, endPoint: .bottom),
						style: StrokeStyle(lineWidth: 7, lineCap: .round))
				.rotationEffect(.degrees(-90))
				.animation(.spring(response: 0.7, dampingFraction: 0.85), value: fraction)
			if let days, cert != nil, !cert!.revoked, days >= 0 {
				VStack(spacing: -2) {
					Text("\(days)")
						.font(.system(size: 21, weight: .bold, design: .rounded))
					Text(.localized("days"))
						.font(.caption2.weight(.semibold))
						.foregroundStyle(.secondary)
				}
			} else {
				Image(systemName: status.icon)
					.font(.title3.weight(.bold))
					.foregroundStyle(status.color)
			}
		}
		.frame(width: 58, height: 58)
	}

	// MARK: - Ambient hero background (Nuvio-style)

	/// The hero entry currently on screen, if any.
	private var _currentHeroEntry: Entry? {
		guard _showsHero, _hero.indices.contains(_heroPage) else { return nil }
		return _hero[_heroPage]
	}

	/// Whole-Home background that follows the hero: the current
	/// hero app's artwork, heavily blurred and darkened under a
	/// gradient into the midnight theme, crossfading smoothly
	/// whenever the hero page changes (swipe or auto-advance) —
	/// the ambient-backdrop idea popularised by Nuvio, written
	/// from scratch here. The artwork is decoded tiny (200pt)
	/// before the blur, so the crossfade stays cheap on iPhone 12
	/// and the sections below stay readable over it.
	@ViewBuilder
	private var _homeBackground: some View {
		ZStack {
			WasmHomeTheme.midnight
			if WasmBackgroundStore.hasImage {
				_customBackground
			} else if let entry = _currentHeroEntry {
				_ambientArtwork(entry)
					.id(entry.id)
					.transition(.opacity)
			}
			// Readability scrim: lighter behind the hero itself,
			// settling into midnight where the sections scroll.
			LinearGradient(
				colors: [.black.opacity(0.05), .black.opacity(0.28),
						 .black.opacity(0.55)],
				startPoint: .top, endPoint: .bottom)
		}
		.ignoresSafeArea()
		.animation(_reduceMotion ? nil : .easeInOut(duration: 0.35),
				   value: _currentHeroEntry?.id)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	/// Blurred, darkened hero artwork filling the page. Falls
	/// back to the app's tint colour while the image loads (or
	/// when a source ships no artwork at all).
	@ViewBuilder
	private func _ambientArtwork(_ entry: Entry) -> some View {
		ZStack {
			(entry.app.tintColor ?? WasmHomeTheme.navy)
				.opacity(0.9)
			if let url = entry.app.currentScreenshotURLs.first ?? entry.app.iconURL {
				LazyImage(url: url) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
							.transition(.opacity)
					}
				}
				.processors([.resize(width: 200)])
				.blur(radius: 45)
				.saturation(1.25)
				.opacity(0.95)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.clipped()
	}

	/// User-chosen background photo/link, blurred + darkened the
	/// same way as the ambient hero artwork so text stays readable.
	@ViewBuilder
	private var _customBackground: some View {
		ZStack {
			WasmHomeTheme.navy.opacity(0.9)
			if let image = WasmBackgroundStore.loadImage(path: _bgPath) {
				Image(uiImage: image).resizable().scaledToFill()
					.blur(radius: 35).saturation(1.2).opacity(0.95)
			} else if let url = URL(string: _bgURL), !_bgURL.isEmpty {
				LazyImage(url: url) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
							.blur(radius: 35).saturation(1.2).opacity(0.95)
					}
				}
				.processors([.resize(width: 400)])
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.clipped()
	}

	// MARK: - Featured (full-bleed hero carousel)

	/// Soon Store-style hero: full-bleed app/game cards you swipe
	/// left/right through (TabView paging, so RTL swipe direction
	/// follows the layout direction), glass bell/profile in the
	/// top corners, headline + GET at the bottom. Midnight
	/// Odysseus sections continue below.
	private var _heroHeight: CGFloat { _heroStyle == .card ? 540 : 700 }

	private func _heroCarousel(extendsIntoStatusBar: Bool = false) -> some View {
		ZStack(alignment: .top) {
			TabView(selection: $_heroPage) {
				ForEach(Array(_hero.enumerated()), id: \.element.id) { index, entry in
					_heroCard(entry)
						.tag(index)
						.contextMenu { _rowMenu(entry) }
				}
			}
			.tabViewStyle(.page(indexDisplayMode: .never))
			.frame(height: _heroHeight)

			// Glass corners stay put while pages swipe under them.
			HStack(alignment: .center, spacing: 12) {
				_notificationsBell(onHero: true)
				Spacer()
				if _profileButtonEnabled { _profileButton }
			}
			.padding(.horizontal, 20)
			// Bell/profile sit below the status bar even though
			// the artwork runs behind it.
			.padding(.top, extendsIntoStatusBar ? max(58, _topSafeInset + 10) : (_heroStyle == .card ? 16 : 58))

			// Page dots, bottom centre over the scrim.
			VStack {
				Spacer()
				HStack(spacing: 7) {
					ForEach(_hero.indices, id: \.self) { index in
						Capsule()
							.fill(.white.opacity(index == _heroPage ? 0.95 : 0.35))
							.frame(width: index == _heroPage ? 22 : 7, height: 7)
					}
				}
				.padding(.bottom, 18)
				.allowsHitTesting(false)
				.animation(.easeInOut(duration: 0.25), value: _heroPage)
				.accessibilityHidden(true)
			}
		}
		.frame(maxWidth: .infinity)
		.frame(height: _heroHeight)
		.clipShape(RoundedRectangle(cornerRadius: _heroStyle == .card ? 28 : 0, style: .continuous))
		.padding(.horizontal, _heroStyle == .card ? 20 : 0)
		.padding(.top, _heroStyle == .card ? 12 : 0)
		// Pull the hero up behind the status bar: the ScrollView
		// keeps its content inset, so offset by the measured
		// inset and reclaim the space below, leaving the hero
		// bottom (and everything after it) exactly where it was.
		.offset(y: extendsIntoStatusBar ? -_topSafeInset : 0)
		.padding(.bottom, extendsIntoStatusBar ? -_topSafeInset : 0)
		.onChange(of: _hero.count) { count in
			if _heroPage >= count { _heroPage = max(0, count - 1) }
		}
		// Constantly changing hero: auto-advance every few seconds;
		// a manual swipe restarts the timer (page is in the key).
		.task(id: _heroAutoAdvanceKey) { await _autoAdvanceHero() }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(.localized("Featured"))
	}

	/// Restart key for the auto-advance timer: any page change
	/// (auto or manual swipe), rotation, pool refresh, or sheet
	/// opening/closing resets the countdown.
	private var _heroAutoAdvanceKey: String {
		"\(_heroPage)-\(_heroRotation)-\(_hero.count)-"
			+ "\(_hero.first?.id ?? "")-\(_showProfileSettings)-\(_showSelfUpdate)"
	}

	/// Advance one card; at the end of the visible ~10, jump back
	/// to the first card AND rotate the window to the next batch
	/// from the pool, so different apps/games keep surfacing.
	/// Paused for Reduce Motion and while a sheet covers Home.
	private func _autoAdvanceHero() async {
		guard !_reduceMotion, !_showProfileSettings, !_showSelfUpdate,
			_hero.count > 1 else { return }
		try? await Task.sleep(nanoseconds: 5_000_000_000)
		guard !Task.isCancelled else { return }
		withAnimation(.easeInOut(duration: 0.45)) {
			if _heroPage >= _hero.count - 1 {
				_heroPage = 0
				if _heroPool.count > _hero.count {
					_heroRotation = (_heroRotation + _hero.count) % _heroPool.count
				}
			} else {
				_heroPage += 1
			}
		}
	}

	/// One full-bleed hero page: real screenshot artwork (icon
	/// artwork when a source ships no screenshots), dark scrim,
	/// category/source eyebrow, big headline, subtitle, and an
	/// icon + GET row pinned to the bottom.
	private func _heroCard(_ entry: Entry) -> some View {
		ZStack(alignment: .bottom) {
			// Artwork + scrim fade out at the bottom so the hero
			// melts into the ambient page background below it —
			// no black slab, no shadow edge, no rounded cut.
			Group {
				_heroArtwork(entry)
				LinearGradient(
					colors: [.black.opacity(0.45), .clear, .clear,
							 .black.opacity(0.55), .black.opacity(0.78)],
					startPoint: .top, endPoint: .bottom)
			}
			.mask(
				LinearGradient(
					stops: [.init(color: .black, location: 0),
							.init(color: .black, location: 0.82),
							.init(color: .clear, location: 1)],
					startPoint: .top, endPoint: .bottom))
			.allowsHitTesting(false)

			// Nuvio layout exactly: huge centred title, meta line,
			// two-line centred description, GET under it; page dots
			// sit below in the carousel overlay.
			VStack(alignment: .center, spacing: 12) {
				Text(entry.name.uppercased())
					.font(.system(size: 54, weight: .heavy))
					.foregroundStyle(.white)
					.multilineTextAlignment(.center)
					.lineLimit(2)
					.minimumScaleFactor(0.55)
					.fixedSize(horizontal: false, vertical: true)
					.shadow(color: .black.opacity(0.35), radius: 12, y: 4)
				Text(_heroMeta(entry))
					.font(.system(size: 17, weight: .semibold))
					.foregroundStyle(.white)
					.multilineTextAlignment(.center)
					.lineLimit(1)
					.minimumScaleFactor(0.7)
				if !entry.subtitle.isEmpty {
					Text(entry.subtitle)
						.font(.system(size: 17, weight: .semibold))
						.foregroundStyle(.white.opacity(0.75))
						.multilineTextAlignment(.center)
						.lineLimit(2)
				}
				_getButton(entry, style: .onImage)
					.padding(.top, 6)
			}
			.padding(.horizontal, 28)
			.padding(.bottom, _heroStyle == .card ? 44 : 52)
			.frame(maxWidth: .infinity, alignment: .center)
		}
		.frame(maxWidth: .infinity)
		.frame(height: _heroHeight)
		.clipped()
		.background {
			NavigationLink { SourceAppsDetailView(source: entry.source, app: entry.app) } label: { Color.clear }
				.buttonStyle(.plain)
				.accessibilityLabel(entry.name)
		}
	}

	/// Nuvio meta line: Category • vVersion • Size • Date.
	private func _heroMeta(_ entry: Entry) -> String {
		var parts: [String] = []
		if let category = entry.app.category, !category.isEmpty {
			parts.append(category.capitalized)
		}
		if let version = entry.version { parts.append("v\(version)") }
		if let size = entry.app.size { parts.append(size.formattedByteCount) }
		if entry.date != .distantPast, let dateText = entry.dateText, !dateText.isEmpty {
			parts.append(dateText)
		}
		return parts.isEmpty ? (entry.source.name ?? "") : parts.joined(separator: "  •  ")
	}

	private func _heroEyebrow(_ entry: Entry) -> String {
		let category = entry.app.category?.trimmingCharacters(in: .whitespaces) ?? ""
		let label = category.isEmpty ? (entry.source.name ?? "") : category
		return label.uppercased()
	}

	/// Real artwork from the source: first screenshot full-bleed;
	/// no screenshot, the app icon itself blown up and softened
	/// behind a sharp centred icon, over the app's tint colour.
	@ViewBuilder
	private func _heroArtwork(_ entry: Entry) -> some View {
		if let shot = entry.app.currentScreenshotURLs.first {
			// Smart framing: screenshots are portrait and their
			// subject (character, headline, UI hero) sits in the
			// top third, so anchor the fill crop there instead of
			// centre-cropping it away.
			LazyImage(url: shot) { state in
				if let image = state.image {
					image.resizable().scaledToFill()
						.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
				} else {
					_heroArtworkFallback(entry)
				}
			}
			.processors([.resize(width: 900)])
			.frame(maxWidth: .infinity)
			.frame(height: _heroHeight, alignment: .top)
			.clipped()
			.allowsHitTesting(false)
		} else {
			_heroArtworkFallback(entry)
		}
	}

	private func _heroArtworkFallback(_ entry: Entry) -> some View {
		ZStack {
			LinearGradient(
				colors: [(entry.app.tintColor ?? Color.indigo).opacity(0.95),
						 WasmHomeTheme.navy],
				startPoint: .topLeading, endPoint: .bottomTrailing)
			if let icon = entry.app.iconURL {
				LazyImage(url: icon) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
							.opacity(0.35).blur(radius: 28)
					}
				}
				.processors([.resize(width: 300)])
				.allowsHitTesting(false)
			}
			HomeAppIcon(url: entry.app.iconURL, size: 132)
				.shadow(color: .black.opacity(0.35), radius: 24, y: 12)
				.offset(y: -70)
		}
		.frame(maxWidth: .infinity)
		.frame(height: _heroHeight)
		.clipped()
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
				LazyHGrid(rows: [GridItem(.fixed(74), spacing: 0),
								 GridItem(.fixed(74), spacing: 0),
								 GridItem(.fixed(74), spacing: 0)],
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
					HomeAppIcon(url: entry.app.iconURL, size: 58)
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.name)
							.font(.system(.body, design: .rounded).weight(.semibold))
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
		.frame(width: 320, height: 74)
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
							LazyHGrid(rows: [GridItem(.fixed(74), spacing: 0),
											 GridItem(.fixed(74), spacing: 0),
											 GridItem(.fixed(74), spacing: 0)],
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
						Color.clear.frame(height: 220).overlay {
							LazyImage(url: image) { state in
								if let img = state.image { img.resizable().scaledToFill() }
								else { LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing) }
							}.processors([.resize(width: 900)])
						}.clipped()
					} else {
						LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing).frame(height: 220)
					}
					LinearGradient(colors: [.clear, base], startPoint: .center, endPoint: .bottom)
					VStack(alignment: .leading, spacing: 6) {
						Text((source.name ?? "").uppercased())
							.font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.75))
						Text(item.title)
							.font(.system(size: 24, weight: .bold)).foregroundStyle(.white).lineLimit(3)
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

	// MARK: - Top 10 rank cards (Nuvio-inspired)

	/// Horizontal rank cards: huge outlined rank number behind the
	/// app artwork, name + GET under it. Newest distinct apps.
	private var _top10Section: some View {
		_shelf(
			HomeSectionID.top10.title,
			subtitle: .localized("Newest from your sources"),
			section: .top10,
			seeAll: AnyView(_seeAllPage(title: HomeSectionID.top10.title,
										entries: _top10, ranked: true))
		) {
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(alignment: .top, spacing: 16) {
					ForEach(Array(_top10.enumerated()), id: \.element.id) { index, entry in
						_top10Card(entry, rank: index + 1)
					}
				}
				.padding(.horizontal, 20)
				.padding(.vertical, 4)
			}
			.padding(.horizontal, -20)
		}
	}

	private func _top10Card(_ entry: Entry, rank: Int) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			ZStack(alignment: .bottomLeading) {
				NavigationLink {
					SourceAppsDetailView(source: entry.source, app: entry.app)
				} label: {
					Group {
						if let shot = entry.app.currentScreenshotURLs.first {
							LazyImage(url: shot) { state in
								if let image = state.image {
									image.resizable().scaledToFill()
								} else {
									(entry.app.tintColor ?? WasmHomeTheme.navy)
								}
							}
							.processors([.resize(width: 400)])
						} else {
							(entry.app.tintColor ?? WasmHomeTheme.navy)
						}
					}
					.frame(width: 150, height: 200)
					.clipped()
					.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
				}
				.buttonStyle(PressableStyle(scale: 0.97))
				Text("\(rank)")
					.font(.system(size: 72, weight: .black, design: .rounded))
					.foregroundStyle(.white)
					.shadow(color: .black.opacity(0.55), radius: 6, y: 2)
					.offset(x: 6, y: 14)
					.allowsHitTesting(false)
					.accessibilityHidden(true)
			}
			HStack(spacing: 8) {
				HomeAppIcon(url: entry.app.iconURL, size: 36)
				VStack(alignment: .leading, spacing: 1) {
					Text(entry.name)
						.font(.system(.subheadline, design: .rounded).weight(.semibold))
						.lineLimit(1)
					Text(_rowMeta(entry))
						.font(.caption).foregroundStyle(.secondary).lineLimit(1)
				}
				Spacer(minLength: 0)
			}
			.frame(width: 150)
			_getButton(entry)
		}
		.frame(width: 150)
		.contextMenu { _rowMenu(entry) }
		.accessibilityElement(children: .contain)
		.accessibilityLabel("\(rank). \(entry.name)")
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
			.padding(.vertical, 8)
		}
		.frame(height: 54)
		.padding(.horizontal, -20)
	}

	private func _chip(title: String, count: Int, selected: Bool,
					   action: @escaping () -> Void) -> some View {
		Button(action: action) {
			HStack(spacing: 6) {
				Text(title).font(.subheadline.weight(.semibold))
				Text("\(count)")
					.font(.caption.weight(.bold))
					.foregroundStyle(selected ? Color.accentColor.opacity(0.85) : .secondary)
			}
			.padding(.horizontal, 16).frame(minHeight: 40)
			.wasmGlassButton(corner: 15)
			.foregroundStyle(selected ? Color.accentColor : .primary)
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
		VStack(alignment: .leading, spacing: 10) {
			HStack(alignment: .firstTextBaseline, spacing: 12) {
				VStack(alignment: .leading, spacing: 1) {
					Text(title).font(.system(.title3, design: .rounded).weight(.bold))
					if let subtitle {
						Text(subtitle).font(.footnote).foregroundStyle(.secondary)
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
				}
			}
			content()
		}
		.padding(.top, 30)
	}

	private func _entryList(
		_ entries: [Entry],
		ranked: Bool = false,
		badge: ((Entry) -> String?)? = nil
	) -> some View {
		// Clean App Store rows: no collection box, hairlines only.
		LazyVStack(spacing: 0) {
			ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
				_appRow(entry, rank: ranked ? index + 1 : nil, badge: badge?(entry))
				if index < entries.count - 1 {
					Divider().padding(.leading, ranked ? 100 : 70)
				}
			}
		}
		.padding(.vertical, 2)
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
					HomeAppIcon(url: entry.app.iconURL, size: 58)
					VStack(alignment: .leading, spacing: 2) {
						HStack(spacing: 6) {
							Text(entry.name).font(.system(.body, design: .rounded).weight(.semibold)).lineLimit(1)
							if let badge {
								Text(badge)
									.font(.caption2.weight(.bold))
									.padding(.horizontal, 6).padding(.vertical, 2)
									.background(.orange.opacity(0.2), in: Capsule())
									.foregroundStyle(.orange)
							}
						}
						if !entry.subtitle.isEmpty {
							Text(entry.subtitle)
								.font(.footnote).foregroundStyle(.secondary)
								.lineLimit(1).truncationMode(.tail)
						}
						Text(_rowMeta(entry))
							.font(.caption).foregroundStyle(.secondary)
							.lineLimit(1).truncationMode(.tail)
							.environment(\.layoutDirection, .leftToRight)
							.multilineTextAlignment(.leading)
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

	/// Version · date · category on one LTR-isolated line so RTL
	/// layout never splits "v9.39.2" or the relative time.
	private func _rowMeta(_ entry: Entry) -> String {
		var parts: [String] = []
		if let version = entry.version { parts.append("v\(version)") }
		if entry.date != .distantPast, let dateText = entry.dateText, !dateText.isEmpty {
			parts.append(dateText)
		}
		if let category = entry.app.category, !category.isEmpty { parts.append(category) }
		return parts.joined(separator: " · ")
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
			.padding(.bottom, 110)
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
struct EditHomeView: View {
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

// MARK: - Profile picture (avatar button, Settings header, editor)

/// Storage for the user's profile picture. The image itself lives as
/// a file in Documents; UserDefaults only keeps where it came from:
/// `wasm.profileImagePath` (file name in Documents — the container
/// path itself can change, the name can't) and `wasm.profileImageURL`
/// (the external link it was downloaded from, when there is one).
/// Every save writes a fresh file name so `@AppStorage` observers
/// always see a change and repaint the avatar.
enum WasmProfileStore {
	static let pathKey = "wasm.profileImagePath"
	static let urlKey = "wasm.profileImageURL"
	static let nameKey = "wasm.profileName"

	/// The user's chosen profile name, trimmed; empty when unset.
	static var displayName: String {
		(UserDefaults.standard.string(forKey: nameKey) ?? "")
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	/// Up to two initials for the avatar placeholder.
	static func initials(for name: String) -> String {
		name.split(separator: " ").prefix(2)
			.compactMap { $0.first }.map(String.init).joined().uppercased()
	}

	static var hasImage: Bool {
		let defaults = UserDefaults.standard
		return !(defaults.string(forKey: pathKey) ?? "").isEmpty
			|| !(defaults.string(forKey: urlKey) ?? "").isEmpty
	}

	static func loadImage(path: String) -> UIImage? {
		guard !path.isEmpty else { return nil }
		let file = URL.documentsDirectory
			.appendingPathComponent((path as NSString).lastPathComponent)
		return UIImage(contentsOfFile: file.path)
	}

	/// Center-crops to a square, caps at 512px and stores as JPEG.
	/// `sourceURL` is remembered for link imports, cleared for Photos.
	@discardableResult
	static func save(_ image: UIImage, sourceURL: String? = nil) -> Bool {
		guard let data = _squareJPEG(image) else { return false }
		let name = "wasm-profile-\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
		let file = URL.documentsDirectory.appendingPathComponent(name)
		guard (try? data.write(to: file, options: .atomic)) != nil else { return false }
		let defaults = UserDefaults.standard
		if let old = defaults.string(forKey: pathKey), !old.isEmpty, old != name {
			try? FileManager.default.removeItem(
				at: URL.documentsDirectory.appendingPathComponent((old as NSString).lastPathComponent))
		}
		defaults.set(name, forKey: pathKey)
		defaults.set(sourceURL ?? "", forKey: urlKey)
		return true
	}

	static func remove() {
		let defaults = UserDefaults.standard
		if let old = defaults.string(forKey: pathKey), !old.isEmpty {
			try? FileManager.default.removeItem(
				at: URL.documentsDirectory.appendingPathComponent((old as NSString).lastPathComponent))
		}
		defaults.removeObject(forKey: pathKey)
		defaults.removeObject(forKey: urlKey)
	}

	/// Downloads an external image link and caches it as the profile
	/// picture. Only http(s), size-capped, must really decode as an image.
	static func download(from link: String) async -> Bool {
		let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let url = URL(string: trimmed),
			  ["http", "https"].contains(url.scheme?.lowercased() ?? "")
		else { return false }
		guard let (data, response) = try? await URLSession.shared.data(from: url),
			  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
			  data.count <= 15 * 1024 * 1024,
			  let image = UIImage(data: data)
		else { return false }
		return await MainActor.run { save(image, sourceURL: trimmed) }
	}

	private static func _squareJPEG(_ image: UIImage) -> Data? {
		let side = min(image.size.width, image.size.height)
		guard side > 0 else { return nil }
		let target = min(side, 512)
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		let rendered = UIGraphicsImageRenderer(
			size: CGSize(width: target, height: target), format: format
		).image { _ in
			let scale = target / side
			let size = CGSize(width: image.size.width * scale,
							  height: image.size.height * scale)
			image.draw(in: CGRect(x: (target - size.width) / 2,
								  y: (target - size.height) / 2,
								  width: size.width, height: size.height))
		}
		return rendered.jpegData(compressionQuality: 0.85)
	}
}

/// The circular avatar itself, App Store style: the user's picture
/// when set, a gradient person glyph otherwise. Observes the stored
/// path/URL so it repaints the moment the picture changes anywhere.
struct WasmProfileAvatarView: View {
	var size: CGFloat = 42
	@AppStorage(WasmProfileStore.pathKey) private var _path = ""
	@AppStorage(WasmProfileStore.urlKey) private var _url = ""
	@AppStorage(WasmProfileStore.nameKey) private var _name = ""
	@State private var _image: UIImage?

	var body: some View {
		ZStack {
			if let _image {
				Image(uiImage: _image).resizable().scaledToFill()
			} else if let url = URL(string: _url), !_url.isEmpty {
				// Link set but file not cached yet: show it live while
				// the task below downloads it into Documents.
				AsyncImage(url: url) { phase in
					if let image = phase.image {
						image.resizable().scaledToFill()
					} else {
						_placeholder
					}
				}
			} else {
				_placeholder
			}
		}
		.frame(width: size, height: size)
		.clipShape(Circle())
		.overlay(Circle().strokeBorder(.primary.opacity(0.1), lineWidth: 0.7))
		.shadow(color: .black.opacity(0.14), radius: 6, y: 3)
		.task(id: _path + "|" + _url) {
			_image = WasmProfileStore.loadImage(path: _path)
			if _image == nil, !_url.isEmpty {
				// Cache the external link locally for next time.
				if await WasmProfileStore.download(from: _url) {
					_image = WasmProfileStore.loadImage(
						path: UserDefaults.standard.string(forKey: WasmProfileStore.pathKey) ?? "")
				}
			}
		}
	}

	private var _placeholder: some View {
		ZStack {
			LinearGradient(colors: [Color(red: 0.05, green: 0.65, blue: 0.6),
									Color(red: 0.25, green: 0.35, blue: 0.9)],
						   startPoint: .topLeading, endPoint: .bottomTrailing)
			if WasmProfileStore.initials(for: _name).isEmpty {
				Image(systemName: "person.fill")
					.font(.system(size: size * 0.5, weight: .medium))
					.foregroundStyle(.white.opacity(0.95))
					.offset(y: size * 0.06)
			} else {
				Text(verbatim: WasmProfileStore.initials(for: _name))
					.font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
					.foregroundStyle(.white.opacity(0.95))
			}
		}
	}
}

/// Change the profile picture: from Photos, or from an external
/// image link (downloaded and cached). Shown from the Home avatar's
/// long-press menu, the Settings profile header and the sheet
/// Settings header picture.
struct WasmProfileEditorView: View {
	@Environment(\.dismiss) private var _dismiss
	@AppStorage(WasmProfileStore.pathKey) private var _path = ""
	@AppStorage(WasmProfileStore.urlKey) private var _url = ""
	@AppStorage(WasmProfileStore.nameKey) private var _name = ""
	@State private var _pickerItem: PhotosPickerItem?
	@State private var _showPicker = false
	@State private var _link = ""
	@State private var _isDownloading = false
	@State private var _showError = false

	var body: some View {
		NavigationStack {
			List {
				Section {
					VStack(spacing: 12) {
						WasmProfileAvatarView(size: 104)
						if !_url.isEmpty {
							Text(_url)
								.font(.caption).foregroundStyle(.secondary)
								.lineLimit(1).truncationMode(.middle)
						}
					}
					.frame(maxWidth: .infinity)
					.padding(.vertical, 10)
					.listRowBackground(Color.clear)
				}

				Section {
					HStack(spacing: 10) {
						Image(systemName: "person.text.rectangle").foregroundStyle(.secondary)
						TextField(.localized("Profile Name"), text: $_name)
							.textContentType(.name)
							.autocorrectionDisabled()
							.submitLabel(.done)
							.onSubmit { _name = WasmProfileStore.displayName }
					}
				} header: {
					Text(.localized("Profile Name"))
				} footer: {
					Text(.localized("Shown with your profile picture in Settings and on Home."))
				}

				Section {
					Button {
						_showPicker = true
					} label: {
						Label(.localized("Choose from Photos"), systemImage: "photo.on.rectangle")
					}
				} footer: {
					Text(.localized("Your picture is stored on this device and shown next to the notifications bell on Home."))
				}

				Section {
					HStack(spacing: 10) {
						Image(systemName: "link").foregroundStyle(.secondary)
						TextField(.localized("Paste image link"), text: $_link)
							.textInputAutocapitalization(.never)
							.autocorrectionDisabled()
							.keyboardType(.URL)
							.submitLabel(.done)
							.onSubmit { _useLink() }
					}
					Button {
						_useLink()
					} label: {
						HStack {
							Label(.localized("Use Image Link"), systemImage: "arrow.down.circle")
							if _isDownloading {
								Spacer()
								ProgressView()
							}
						}
					}
					.disabled(_link.trimmingCharacters(in: .whitespaces).isEmpty || _isDownloading)
				} header: {
					Text(.localized("Image Link"))
				} footer: {
					Text(.localized("The image is downloaded once and cached on this device."))
				}

				if WasmProfileStore.hasImage {
					Section {
						Button(role: .destructive) {
							WasmProfileStore.remove()
							_link = ""
							TelegramHaptics.success()
						} label: {
							Label(.localized("Remove Profile Picture"), systemImage: "trash")
						}
					}
				}
			}
			.navigationTitle(.localized("Profile"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button(.localized("Done")) { _dismiss() }
						.fontWeight(.semibold)
				}
			}
			.photosPicker(isPresented: $_showPicker, selection: $_pickerItem, matching: .images)
			.onChange(of: _pickerItem) { item in
				guard let item else { return }
				Task {
					if let data = try? await item.loadTransferable(type: Data.self),
					   let image = UIImage(data: data),
					   WasmProfileStore.save(image) {
						_link = ""
						TelegramHaptics.success()
					} else {
						_showError = true
					}
					_pickerItem = nil
				}
			}
			.alert(.localized("Couldn't load that image"), isPresented: $_showError) {
				Button(.localized("OK"), role: .cancel) {}
			} message: {
				Text(.localized("Check the link points straight to an image and try again."))
			}
		}
		.presentationDetents([.medium, .large])
	}

	private func _useLink() {
		let link = _link.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !link.isEmpty, !_isDownloading else { return }
		_isDownloading = true
		Task {
			let ok = await WasmProfileStore.download(from: link)
			_isDownloading = false
			if ok {
				_link = ""
				TelegramHaptics.success()
			} else {
				_showError = true
			}
		}
	}
}
