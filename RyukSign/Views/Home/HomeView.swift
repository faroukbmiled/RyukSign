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
	@ObservedObject private var _downloads = DownloadManager.shared
	@ObservedObject private var _telegram = TelegramFilesModel.shared
	@AppStorage("telegramPinnedChatIds") private var _pinnedRaw = ""

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>

	@State private var _category: String?
	@State private var _heroIndex = 0
	@State private var _appeared = false
	@State private var _search = ""
	@State private var _filter = "For You"

	// MARK: - Real data, derived

	private struct Entry: Identifiable {
		let source: ASRepository
		let app: ASRepository.App
		let isGitHub: Bool
		var id: String { (source.id ?? source.name ?? "") + "/" + app.currentUniqueId }
		var date: Date { app.currentDate?.date ?? .distantPast }
	}

	private var _entries: [Entry] {
		_sourcesVM.sources.flatMap { alt, repo in
			let gh = alt.sourceURL.flatMap { GitHubSource.parse($0) } != nil
			return repo.apps.map { Entry(source: repo, app: $0, isGitHub: gh) }
		}
	}

	/// Featured apps the sources themselves picked, else newest with artwork.
	private var _hero: [Entry] {
		let featured = _entries.filter { entry in
			(entry.source.featuredApps ?? []).contains { $0 == entry.app.id }
		}
		let pool = featured.isEmpty
			? _entries.filter { !$0.app.currentScreenshotURLs.isEmpty }
			: featured
		return Array(pool.sorted { $0.date > $1.date }.prefix(8))
	}

	/// Suggested = featured by sources + newest with screenshots. Sources
	/// carry no download counts, so no "most downloaded" numbers invented.
	private var _suggested: [Entry] {
		var seen = Set<String>(); var out: [Entry] = []
		for e in _hero + _entries.filter({ !$0.app.currentScreenshotURLs.isEmpty }).sorted(by: { $0.date > $1.date }) {
			if seen.insert(e.id).inserted { out.append(e) }
			if out.count >= 12 { break }
		}
		return out
	}
	private var _searchResults: [Entry] {
		let q = _search.trimmingCharacters(in: .whitespaces).lowercased()
		guard !q.isEmpty else { return [] }
		return Array(_entries.filter { $0.app.currentName.lowercased().contains(q) || ($0.source.name ?? "").lowercased().contains(q) }.prefix(20))
	}
	private var _news: [(source: ASRepository, item: ASRepository.News)] {
		_sourcesVM.sources.values
			.flatMap { repo in (repo.news ?? []).map { (repo, $0) } }
			.filter { $0.1.endDate.map { $0.date > .now } ?? true }
			.sorted {
				if $0.1.pinned != $1.1.pinned { return $0.1.pinned }
				return ($0.1.date?.date ?? .distantPast) > ($1.1.date?.date ?? .distantPast)
			}
			.prefix(6)
			.map { $0 }
	}

	private var _gitHubReleases: [Entry] {
		Array(_entries.filter(\.isGitHub).sorted { $0.date > $1.date }.prefix(10))
	}

	/// Recently Added: newest apps across every source, real dates only.
	private var _recentlyAdded: [Entry] {
		Array(_entries.filter { $0.date != .distantPast }
			.sorted { $0.date > $1.date }.prefix(12))
	}

	/// Newest from your top sources: sources ranked by how many apps they
	/// carry (then latest activity), each with its own newest-apps row.
	private struct SourceRow: Identifiable {
		let source: ASRepository
		let apps: [Entry]
		var id: String { source.id ?? source.name ?? apps.first?.id ?? "" }
	}

	private var _topSourceRows: [SourceRow] {
		var bySource: [String: [Entry]] = [:]
		for entry in _entries {
			bySource[entry.source.id ?? entry.source.name ?? "", default: []].append(entry)
		}
		return bySource.values
			.filter { !$0.isEmpty }
			.sorted {
				if $0.count != $1.count { return $0.count > $1.count }
				return ($0.map(\.date).max() ?? .distantPast) > ($1.map(\.date).max() ?? .distantPast)
			}
			.prefix(5)
			.map { entries in
				SourceRow(source: entries[0].source,
						  apps: Array(entries.sorted { $0.date > $1.date }.prefix(10)))
			}
	}

	private var _categories: [(name: String, count: Int)] {
		var counts: [String: Int] = [:]
		for entry in _entries {
			if let category = entry.app.category?.trimmingCharacters(in: .whitespaces),
			   !category.isEmpty {
				counts[category, default: 0] += 1
			}
		}
		return counts.sorted { $0.value > $1.value }.prefix(12).map { ($0.key, $0.value) }
	}

	private var _topApps: [Entry] {
		let pool = _category.map { cat in
			_entries.filter { $0.app.category?.caseInsensitiveCompare(cat) == .orderedSame }
		} ?? _entries
		// Newest first; sources carry no ratings/downloads, so nothing invented.
		return Array(pool.sorted { $0.date > $1.date }.prefix(15))
	}

	private var _activeDownloads: [Download] {
		_downloads.downloads.filter { $0.phase != .completed }
	}

	private var _pinnedChannels: [TelegramChatSummary] {
		let ids = _pinnedRaw.split(separator: ",").compactMap { Int64($0) }
		return ids.compactMap { id in _telegram.chats.first { $0.id == id } }
	}

	// MARK: - Body

	var body: some View {
		NavigationStack {
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 26) {
					_header
					_searchBar
					_filterChips
					if !_searchResults.isEmpty { _searchSection }
					if !_hero.isEmpty && _filter == "For You" { _heroCarousel }
					if !_suggested.isEmpty && _filter == "For You" { _suggestedSection }
					_certificateRing
					if !_activeDownloads.isEmpty { _downloadingRow }
					if !_updates.updates.isEmpty && (_filter == "For You" || _filter == "Updates") { _updatesSection }
					if !_news.isEmpty && _filter == "For You" { _todaySection }
					if !_recentlyAdded.isEmpty && _filter == "For You" { _recentlyAddedSection }
					if !_topSourceRows.isEmpty && _filter == "For You" { _topSourcesSection }
					if !_gitHubReleases.isEmpty && (_filter == "For You" || _filter == "GitHub") { _gitHubSection }
					if _filter == "For You" || _filter == "Telegram" { _telegramSection }
					if !_categories.isEmpty { _categoriesSection }
					if !_topApps.isEmpty { _topSection }
					if _entries.isEmpty && _sourcesVM.isFinished { _emptyState }
				}
				.padding(.horizontal, 16)
				.padding(.bottom, 28)
				.opacity(_appeared ? 1 : 0)
				.offset(y: _appeared ? 0 : 14)
			}
			.refreshable {
				TelegramHaptics.tap()
				await _sourcesVM.fetchSources(Array(_sources), refresh: true)
				TelegramHaptics.success()
			}
			.navigationBarHidden(true)
			.task { await _sourcesVM.fetchSources(Array(_sources)) }
			.onAppear {
				withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) { _appeared = true }
			}
		}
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
		.telegramGlass(corner: 16)
	}
	private var _filterChips: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 9) {
				ForEach(["For You", "Updates", "GitHub", "Telegram"], id: \.self) { f in
					Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { _filter = f }; TelegramHaptics.tap() } label: {
						Text(.localized(f)).font(.subheadline.weight(.semibold))
							.padding(.horizontal, 16).padding(.vertical, 9)
							.background(_filter == f ? Color.primary : Color.clear, in: Capsule())
							.foregroundStyle(_filter == f ? Color(uiColor: .systemBackground) : .primary)
							.telegramGlass(corner: 20)
					}.buttonStyle(PressableStyle(scale: 0.94))
				}
			}.padding(.vertical, 4)
		}
	}
	private var _searchSection: some View {
		_section(title: .localized("Results"), subtitle: nil) {
			VStack(spacing: 10) { ForEach(_searchResults) { _appRow($0) } }
		}
	}
	private var _suggestedSection: some View {
		_section(title: .localized("Suggested for You"), subtitle: .localized("Featured and newest from your sources")) {
			ScrollView(.horizontal, showsIndicators: false) {
				HStack(spacing: 12) {
					ForEach(_suggested) { entry in
						NavigationLink { SourceAppsDetailView(source: entry.source, app: entry.app) } label: {
							VStack(alignment: .leading, spacing: 8) {
								_icon(entry.app.iconURL, size: 54)
								Text(entry.app.currentName).font(.headline).lineLimit(1)
								Text(entry.app.currentDescription ?? entry.source.name ?? "")
									.font(.caption).foregroundStyle(.secondary).lineLimit(2)
								Text(.localized("GET")).font(.caption.weight(.bold))
									.padding(.horizontal, 14).padding(.vertical, 5)
									.background(Color.accentColor.opacity(0.16), in: Capsule())
									.foregroundStyle(Color.accentColor)
							}
							.frame(width: 150, alignment: .leading).padding(14)
							.telegramGlass(corner: 22)
						}.buttonStyle(PressableStyle())
					}
				}.padding(.vertical, 4)
			}
		}
	}
	private var _certificateRing: some View {
		let cert = Storage.shared.selectedCertificate
		let days = cert?.expiration.map { Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0 }
		return Button { TabSelectionObserver.shared.selectedTab = .settings } label: {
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
			}.padding(16).telegramGlass(corner: 24)
		}.buttonStyle(PressableStyle())
	}
	private var _downloadingRow: some View {
		_section(title: .localized("Downloading"), subtitle: nil) {
			VStack(spacing: 10) {
				ForEach(_activeDownloads) { d in
					Button { TabSelectionObserver.shared.selectedTab = .downloads } label: {
						HStack(spacing: 12) {
							Image(systemName: "arrow.down.circle.fill").font(.title).foregroundStyle(Color.accentColor)
							VStack(alignment: .leading, spacing: 4) {
								Text(d.fileName).font(.headline).lineLimit(1)
								ProgressView(value: d.phaseProgress).tint(Color.accentColor)
							}
							Text("\(Int(d.phaseProgress * 100))%").font(.subheadline.weight(.bold)).foregroundStyle(Color.accentColor)
						}.padding(14).telegramGlass(corner: 20)
					}.buttonStyle(PressableStyle())
				}
			}
		}
	}

	// MARK: - Hero carousel

	private var _heroCarousel: some View {
		VStack(spacing: 10) {
			TabView(selection: $_heroIndex) {
				ForEach(Array(_hero.enumerated()), id: \.element.id) { index, entry in
					NavigationLink {
						SourceAppsDetailView(source: entry.source, app: entry.app)
					} label: {
						_heroCard(entry)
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

	private func _heroCard(_ entry: Entry) -> some View {
		ZStack(alignment: .bottomLeading) {
			if let shot = entry.app.currentScreenshotURLs.first {
				LazyImage(url: shot) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
					} else {
						LinearGradient(colors: [.accentColor.opacity(0.7), .purple.opacity(0.7)],
									   startPoint: .topLeading, endPoint: .bottomTrailing)
					}
				}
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
					Text(entry.app.currentName)
						.font(.title3.weight(.bold))
						.foregroundStyle(.white)
						.lineLimit(1)
					if let subtitle = entry.app.currentDescription {
						Text(subtitle)
							.font(.subheadline)
							.foregroundStyle(.white.opacity(0.85))
							.lineLimit(1)
					}
				}
				Spacer()
				if let version = entry.app.currentVersion {
					Text("v\(version)")
						.font(.caption.weight(.bold))
						.padding(.horizontal, 10).padding(.vertical, 5)
						.telegramGlass(corner: 20)
				}
			}
			.padding(16)
		}
		.frame(height: 300)
		.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
		.shadow(color: .black.opacity(0.18), radius: 16, y: 8)
	}

	// MARK: - Status row (certificate + downloads)

	private var _statusRow: some View {
		HStack(spacing: 12) {
			_certificateCard
			_downloadsCard
		}
	}

	private var _certificateCard: some View {
		let cert = Storage.shared.selectedCertificate
		return Button {
			TabSelectionObserver.shared.selectedTab = .settings
		} label: {
			VStack(alignment: .leading, spacing: 6) {
				Label(.localized("Certificate"), systemImage: "person.text.rectangle.fill")
					.font(.caption.weight(.semibold))
					.foregroundStyle(.secondary)
				if let cert {
					Text(cert.nickname ?? .localized("Selected"))
						.font(.headline).lineLimit(1)
					if cert.revoked {
						Label(.localized("Revoked"), systemImage: "xmark.seal.fill")
							.font(.subheadline.weight(.semibold)).foregroundStyle(.red)
					} else if let expiration = cert.expiration {
						let days = Calendar.current.dateComponents([.day], from: .now, to: expiration).day ?? 0
						Label(days >= 0
							  ? String(format: .localized("%d days left"), days)
							  : .localized("Expired"),
							  systemImage: days > 7 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
							.font(.subheadline.weight(.semibold))
							.foregroundStyle(days > 7 ? .green : .orange)
					}
				} else {
					Text(.localized("None selected"))
						.font(.headline)
					Text(.localized("Tap to set up"))
						.font(.subheadline).foregroundStyle(.secondary)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(14)
			.telegramGlass(corner: 20)
		}
		.buttonStyle(PressableStyle())
	}

	private var _downloadsCard: some View {
		Button {
			TabSelectionObserver.shared.selectedTab = .downloads
		} label: {
			VStack(alignment: .leading, spacing: 6) {
				Label(.localized("Downloads"), systemImage: "arrow.down.circle.fill")
					.font(.caption.weight(.semibold))
					.foregroundStyle(.secondary)
				if _activeDownloads.isEmpty {
					Text(.localized("Nothing downloading"))
						.font(.headline)
					Text(.localized("Tap to open"))
						.font(.subheadline).foregroundStyle(.secondary)
				} else {
					Text(String(format: .localized("%d active"), _activeDownloads.count))
						.font(.headline)
					if let first = _activeDownloads.first {
						ProgressView(value: first.phaseProgress)
							.tint(Color.accentColor)
						Text(first.fileName)
							.font(.caption).foregroundStyle(.secondary).lineLimit(1)
					}
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(14)
			.telegramGlass(corner: 20)
		}
		.buttonStyle(PressableStyle())
	}

	// MARK: - Updates

	private var _updatesSection: some View {
		_section(
			title: .localized("Updates Available"),
			subtitle: String(format: .localized("%d apps"), _updates.updates.count)
		) {
			ScrollView(.horizontal, showsIndicators: false) {
				HStack(spacing: 12) {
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
							.telegramGlass(corner: 20)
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
			VStack(spacing: 12) {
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
		.telegramGlass(corner: 24)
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
			ScrollView(.horizontal, showsIndicators: false) {
				HStack(spacing: 12) {
					ForEach(_recentlyAdded) { entry in
						NavigationLink { SourceAppsDetailView(source: entry.source, app: entry.app) } label: {
							VStack(alignment: .leading, spacing: 8) {
								_icon(entry.app.iconURL, size: 54)
								Text(entry.app.currentName).font(.headline).lineLimit(1)
								Text(entry.source.name ?? "")
									.font(.caption).foregroundStyle(.secondary).lineLimit(1)
								Text(entry.date.formatted(.relative(presentation: .named)))
									.font(.caption.weight(.semibold))
									.foregroundStyle(Color.accentColor)
							}
							.frame(width: 150, alignment: .leading).padding(14)
							.telegramGlass(corner: 22)
						}.buttonStyle(PressableStyle())
					}
				}.padding(.vertical, 4)
			}
		}
	}

	// MARK: - Newest from your top sources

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
						ScrollView(.horizontal, showsIndicators: false) {
							HStack(spacing: 12) {
								ForEach(row.apps) { entry in
									NavigationLink { SourceAppsDetailView(source: entry.source, app: entry.app) } label: {
										VStack(alignment: .leading, spacing: 8) {
											_icon(entry.app.iconURL, size: 50)
											Text(entry.app.currentName).font(.subheadline.weight(.semibold)).lineLimit(1)
											HStack(spacing: 6) {
												if let version = entry.app.currentVersion { Text("v\(version)") }
												if entry.date != .distantPast {
													Text(entry.date.formatted(.relative(presentation: .named)))
												}
											}
											.font(.caption).foregroundStyle(.secondary)
										}
										.frame(width: 138, alignment: .leading).padding(13)
										.telegramGlass(corner: 20)
									}.buttonStyle(PressableStyle())
								}
							}.padding(.vertical, 2)
						}
					}
				}
			}
		}
	}

	// MARK: - GitHub releases

	private var _gitHubSection: some View {
		_section(title: .localized("GitHub Releases"), subtitle: .localized("Newest first")) {
			VStack(spacing: 10) {
				ForEach(_gitHubReleases) { entry in
					_appRow(entry, badge: entry.app.beta == true ? "BETA" : nil)
				}
			}
		}
	}

	// MARK: - Telegram pinned channels

	private var _telegramSection: some View {
		_section(title: .localized("Telegram"), subtitle: .localized("Pinned channels")) {
			if _pinnedChannels.isEmpty {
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
					.telegramGlass(corner: 20)
				}
				.buttonStyle(PressableStyle())
			} else {
				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 14) {
						ForEach(_pinnedChannels) { chat in
							NavigationLink {
								TelegramFilesView()
							} label: {
								VStack(spacing: 8) {
									_channelPhoto(chat)
									Text(chat.title)
										.font(.caption.weight(.semibold))
										.lineLimit(1)
										.frame(width: 76)
									Text(String(format: .localized("%d files"), chat.fileCount))
										.font(.caption2).foregroundStyle(.secondary)
								}
								.padding(12)
								.telegramGlass(corner: 20)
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
				HStack(spacing: 10) {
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
				.animation(.spring(response: 0.35, dampingFraction: 0.8), value: _category)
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
			.telegramGlass(corner: 20)
			.foregroundStyle(selected ? .white : .primary)
		}
		.buttonStyle(PressableStyle(scale: 0.94))
	}

	private var _topSection: some View {
		_section(
			title: _category ?? .localized("Top Apps"),
			subtitle: .localized("Newest from your sources")
		) {
			VStack(spacing: 10) {
				ForEach(Array(_topApps.enumerated()), id: \.element.id) { index, entry in
					_appRow(entry, rank: index + 1)
				}
			}
			.animation(.spring(response: 0.45, dampingFraction: 0.85), value: _category)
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
						Text(entry.app.currentName).font(.headline).lineLimit(1)
						if let badge {
							Text(badge)
								.font(.caption2.weight(.bold))
								.padding(.horizontal, 6).padding(.vertical, 2)
								.background(.orange.opacity(0.2), in: Capsule())
								.foregroundStyle(.orange)
						}
					}
					Text(entry.app.currentDescription ?? entry.source.name ?? "")
						.font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
					HStack(spacing: 8) {
						if let version = entry.app.currentVersion {
							Text("v\(version)")
						}
						if entry.date != .distantPast {
							Text(entry.date.formatted(.relative(presentation: .named)))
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
			.telegramGlass(corner: 20)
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
		.telegramGlass(corner: 24)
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
		.telegramGlass(corner: 24)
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
		.telegramGlass(corner: 22)
	}
}
