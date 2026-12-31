//
//  HomeUpdatesView.swift
//  RyukSign
//
//  The Updates page behind Home's avatar, App Store account-page style,
//  but general: updates for installed apps, new versions of any app in
//  your sources/GitHub, and your Telegram channels. The tab/avatar
//  badge counts the same scope (installed updates + unseen new
//  versions); notifications already cover library + source/GitHub
//  releases via UpdateNotifications.
//

import SwiftUI
import Combine
import UserNotifications
import CoreData
import AltSourceKit
import NimbleExtensions

// MARK: - General updates model

@MainActor
final class GeneralUpdatesModel: ObservableObject {
	static let shared = GeneralUpdatesModel()

	/// A recent release of an app that is not in the library.
	struct NewVersion: Identifiable, Sendable {
		let source: ASRepository
		let app: ASRepository.App
		let sourceID: String?
		let sourceName: String
		let isGitHub: Bool
		let date: Date
		/// Stable identity for seen-tracking: source|app|version.
		let key: String
		var id: String { key }
	}

	@Published private(set) var newVersions: [NewVersion] = []
	@Published private(set) var unseenKeys: Set<String> = []

	/// Last computed badge, persisted so Home/tab show the count
	/// instantly on open. It only changes on a complete recompute
	/// (sources loaded), never counts up from 0 while loading.
	@Published private(set) var cachedBadgeCount: Int =
		UserDefaults.standard.integer(forKey: "RyukSign.generalUpdates.cachedBadge")
	@Published private(set) var cachedInstalledCount: Int =
		UserDefaults.standard.integer(forKey: "RyukSign.generalUpdates.cachedInstalled")
	@Published private(set) var cachedUnseenCount: Int =
		UserDefaults.standard.integer(forKey: "RyukSign.generalUpdates.cachedUnseen")

	/// Installed updates plus unseen new versions, from cache until
	/// a complete background refresh replaces it silently.
	var badgeCount: Int { cachedBadgeCount }

	private func _persistBadge(installed: Int, unseen: Int) {
		// Equality guards: identical recomputes must not
		// republish, rewrite defaults, or re-set the icon
		// badge (each invalidated Home/tab observers).
		if cachedInstalledCount != installed { cachedInstalledCount = installed }
		if cachedUnseenCount != unseen { cachedUnseenCount = unseen }
		if cachedBadgeCount != installed + unseen { cachedBadgeCount = installed + unseen }
		let defaults = UserDefaults.standard
		defaults.set(cachedBadgeCount, forKey: "RyukSign.generalUpdates.cachedBadge")
		defaults.set(installed, forKey: "RyukSign.generalUpdates.cachedInstalled")
		defaults.set(unseen, forKey: "RyukSign.generalUpdates.cachedUnseen")
		defaults.set(newVersions.map(\.key), forKey: "RyukSign.generalUpdates.cachedSummary")
		defaults.set(Date.now.timeIntervalSince1970, forKey: "RyukSign.generalUpdates.cachedAt")
		_syncIconBadge()
	}

	/// iOS app-icon badge mirrors the Home bell count exactly,
	/// on every recompute and on clear (markAllSeen).
	func _syncIconBadge() {
		UNUserNotificationCenter.current().setBadgeCount(badgeCount)
	}

	private static let _seenKey = "RyukSign.generalUpdates.seen"
	private static let _seededKey = "RyukSign.generalUpdates.seeded"
	/// How far back a release still counts as a new version.
	private static let _window: TimeInterval = 14 * 24 * 3600
	private static let _cap = 60

	private var _task: Task<Void, Never>?
	private var _cancellables = Set<AnyCancellable>()

	private init() {
		Publishers.MergeMany(
			SourcesViewModel.shared.$sources.map { _ in }.eraseToAnyPublisher(),
			SourcesViewModel.shared.$isFinished.map { _ in }.eraseToAnyPublisher(),
			AppUpdateChecker.shared.$updates.map { _ in }.eraseToAnyPublisher(),
			SourceCollections.shared.$hiddenApps.removeDuplicates().map { _ in }.eraseToAnyPublisher()
		)
		.debounce(for: .milliseconds(300), scheduler: RunLoop.main)
		.sink { [weak self] in self?._recompute() }
		.store(in: &_cancellables)
		_syncIconBadge()
		_recompute()
	}

	func markAllSeen() {
		guard !unseenKeys.isEmpty else { return }
		var seen = Set(UserDefaults.standard.stringArray(forKey: Self._seenKey) ?? [])
		seen.formUnion(newVersions.map(\.key))
		UserDefaults.standard.set(Array(seen.suffix(500)), forKey: Self._seenKey)
		UserDefaults.standard.set(true, forKey: Self._seededKey)
		unseenKeys = []
		_persistBadge(installed: AppUpdateChecker.shared.updateCount, unseen: 0)
	}

	private struct _Snapshot: Sendable {
		let sourceID: String?
		let sourceName: String
		let repository: ASRepository
		let isGitHub: Bool
	}

	private func _recompute() {
		let snapshots: [_Snapshot] = SourcesViewModel.shared.sources
			.filter { $0.key.identifier != BuiltInSources.gamesIdentifier }
			.map { alt, repo in
			_Snapshot(
				sourceID: alt.identifier,
				sourceName: alt.name ?? repo.name ?? "",
				repository: repo,
				isGitHub: alt.sourceURL.flatMap { GitHubSource.parse($0) } != nil
			)
		}
		let libraryKeys = AppUpdateChecker.shared.libraryKeys
		let hidden = SourceCollections.shared.hiddenApps
		let window = Self._window
		let cap = Self._cap

		_task?.cancel()
		_task = Task {
			let built = await Task.detached(priority: .utility) { () -> [NewVersion] in
				let now = Date.now
				var bestByApp: [String: NewVersion] = [:]
				for snapshot in snapshots {
					for app in snapshot.repository.apps {
						guard let version = app.currentVersion, !version.isEmpty,
							  let date = app.currentDate?.date,
							  date <= now.addingTimeInterval(24 * 3600),
							  date >= now.addingTimeInterval(-window)
						else { continue }
						// Installed apps live in the updates section,
						// never duplicated here.
						if let bundleID = app.id, libraryKeys.contains(bundleID) { continue }
						if SourceCollections.isHidden(app, in: snapshot.repository, hidden: hidden) { continue }
						let item = NewVersion(
							source: snapshot.repository,
							app: app,
							sourceID: snapshot.sourceID,
							sourceName: snapshot.sourceName,
							isGitHub: snapshot.isGitHub,
							date: date,
							key: (snapshot.sourceID ?? snapshot.sourceName) + "|" + app.currentUniqueId + "|" + version
						)
						let dedupeKey = app.id ?? app.currentUniqueId
						if let existing = bestByApp[dedupeKey] {
							let existingVersion = existing.app.currentVersion ?? ""
							if date > existing.date
								|| (date == existing.date
									&& AppUpdateChecker.isNewerVersion(version, than: existingVersion)) {
								bestByApp[dedupeKey] = item
							}
						} else {
							bestByApp[dedupeKey] = item
						}
					}
				}
				return Array(bestByApp.values.sorted { $0.date > $1.date }.prefix(cap))
			}.value
			guard !Task.isCancelled else { return }
			// Incomplete load (sources still fetching / installed
			// updates not computed yet): keep showing the cached
			// badge and list; the finished-load trigger recomputes.
			let configured = Storage.shared.getSources().count
			guard configured == 0
				|| (SourcesViewModel.shared.isFinished && !snapshots.isEmpty
					&& AppUpdateChecker.shared.hasComputed)
			else { return }
			if newVersions.map(\.key) != built.map(\.key) { newVersions = built }
			_updateUnseen()
			_persistBadge(
				installed: AppUpdateChecker.shared.updates.count,
				unseen: unseenKeys.count
			)
		}
	}

	private func _updateUnseen() {
		let defaults = UserDefaults.standard
		let keys = Set(newVersions.map(\.key))
		// First run records the baseline so the badge doesn't open
		// with two weeks of releases already in it.
		guard defaults.bool(forKey: Self._seededKey) else {
			if !keys.isEmpty {
				defaults.set(Array(keys), forKey: Self._seenKey)
				defaults.set(true, forKey: Self._seededKey)
			}
			if !unseenKeys.isEmpty { unseenKeys = [] }
			return
		}
		let seen = Set(defaults.stringArray(forKey: Self._seenKey) ?? [])
		let unseen = keys.subtracting(seen)
		if unseenKeys != unseen { unseenKeys = unseen }
	}
}

// MARK: - Updates icon

/// The Updates mark: a glass squircle in the app's teal→blue→
/// purple family with the refresh arrows, replacing the old flat
/// blue/purple circle. Static layers only (gradient + rim +
/// highlight), so it costs nothing while scrolling.
struct WasmUpdatesIcon: View {
	var size: CGFloat = 56

	var body: some View {
		let corner = size * 0.30
		ZStack {
			RoundedRectangle(cornerRadius: corner, style: .continuous)
				.fill(LinearGradient(
					colors: [
						Color(red: 0.10, green: 0.78, blue: 0.72),
						Color(red: 0.16, green: 0.48, blue: 0.96),
						Color(red: 0.55, green: 0.30, blue: 0.95),
					],
					startPoint: .topLeading, endPoint: .bottomTrailing))
			// Glass sheen across the top half.
			RoundedRectangle(cornerRadius: corner, style: .continuous)
				.fill(LinearGradient(
					colors: [Color.white.opacity(0.35), Color.white.opacity(0.0)],
					startPoint: .top, endPoint: .center))
			Image(systemName: "arrow.triangle.2.circlepath")
				.font(.system(size: size * 0.44, weight: .semibold))
				.foregroundStyle(.white)
				.shadow(color: .black.opacity(0.18), radius: 2, y: 1)
		}
		.frame(width: size, height: size)
		.overlay(
			RoundedRectangle(cornerRadius: corner, style: .continuous)
				.strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8))
		.shadow(color: Color(red: 0.16, green: 0.48, blue: 0.96).opacity(0.35),
				radius: 10, y: 4)
		.accessibilityHidden(true)
	}
}

// MARK: - Updates page

struct HomeUpdatesView: View {
	@ObservedObject private var _checker = AppUpdateChecker.shared
	@ObservedObject private var _general = GeneralUpdatesModel.shared
	@ObservedObject private var _telegram = TelegramFilesModel.shared
	@ObservedObject private var _sourcesVM = SourcesViewModel.shared
	@AppStorage("telegramPinnedChatIds") private var _pinnedRaw = ""
	@State private var _pullRefresh = HomePullRefreshModel()
	@State private var _showUpdateAll = false
	/// Unseen keys as they were when the page opened, so the NEW dots
	/// stay visible for this visit even though the badge clears.
	@State private var _unseenOnOpen: Set<String> = []
	@State private var _filter: _Filter = .all
	@Namespace private var _filterNS

	private enum _Filter: String, CaseIterable {
		case all, yourApps, github, telegram
		var title: String {
			switch self {
			case .all: return .localized("All")
			case .yourApps: return .localized("Your Apps")
			case .github: return "GitHub"
			case .telegram: return "Telegram"
			}
		}
	}
	private var _githubVersions: [GeneralUpdatesModel.NewVersion] {
		_general.newVersions.filter(\.isGitHub)
	}

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)]
	) private var _sources: FetchedResults<AltSource>

	private var _channels: [TelegramChatSummary] {
		let pinned = TelegramFilesModel.parsePinnedIds(_pinnedRaw)
		let byId = Dictionary(_telegram.chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		let pinnedChats = pinned.compactMap { byId[$0] }
		let rest = _telegram.chats
			.filter { !pinned.contains($0.id) }
			.sorted { $0.fileCount > $1.fileCount }
		return Array((pinnedChats + rest).prefix(10))
	}

	var body: some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 14) {
				WasmPullMarker(model: _pullRefresh, space: "wasmUpdatesScroll")
				_header
				_filterRow
				Group {
					if (_filter == .all || _filter == .yourApps) && !_checker.updates.isEmpty { _installedSection }
					if _filter == .all && !_general.newVersions.isEmpty { _newVersionsSection }
					if _filter == .github && !_githubVersions.isEmpty { _newVersionsSection }
					if (_filter == .all || _filter == .telegram) && !_channels.isEmpty { _telegramSection }
					if _isEmptyForFilter { _empty }
				}
				.id(_filter)
				.transition(.opacity.combined(with: .offset(y: 10)))
			}
			.padding(.horizontal, 16)
			.padding(.bottom, 32)
			.frame(maxWidth: 820)
			.frame(maxWidth: .infinity)
		}
		.navigationTitle(String.localized("Updates"))
		.navigationBarTitleDisplayMode(.large)
		.wasmPullRefresh(model: _pullRefresh, space: "wasmUpdatesScroll") {
			await _sourcesVM.fetchSources(Array(_sources), refresh: true)
			await _checker.recompute()
		}
		.sheet(isPresented: $_showUpdateAll) {
			UpdateAllView(updates: _checker.updates, sort: .date, ascending: false)
		}
		.onAppear {
			_unseenOnOpen = _general.unseenKeys
			_general.markAllSeen()
		}
	}

	private var _isEmptyForFilter: Bool {
		switch _filter {
		case .all: return _checker.updates.isEmpty && _general.newVersions.isEmpty && _channels.isEmpty
		case .yourApps: return _checker.updates.isEmpty
		case .github: return _githubVersions.isEmpty
		case .telegram: return _channels.isEmpty
		}
	}

	private var _filterRow: some View {
		HStack(spacing: 7) {
			ForEach(_Filter.allCases, id: \.self) { filter in
				Button {
					guard _filter != filter else { return }
					withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) { _filter = filter }
				} label: {
					Text(filter.title)
						.font(.wasm(.subheadline).weight(.semibold))
						.lineLimit(1).minimumScaleFactor(0.72)
						.frame(maxWidth: .infinity).frame(height: 40)
						.background {
							if _filter == filter {
								Capsule().fill(Color.primary.opacity(0.16))
									.matchedGeometryEffect(id: "updatesFilter", in: _filterNS)
							}
						}
						.wasmGlassSurface(corner: 20)
						.scaleEffect(_filter == filter ? 1.02 : 1)
				}
				.buttonStyle(.plain)
			}
		}
		.animation(.spring(response: 0.34, dampingFraction: 0.85), value: _filter)
	}

	// MARK: Header

	private var _header: some View {
		HStack(spacing: 14) {
			WasmUpdatesIcon(size: 60)
			VStack(alignment: .leading, spacing: 3) {
				Text(verbatim: .localized("Updates"))
					.font(.wasm(.title2).weight(.bold))
					.fixedSize(horizontal: false, vertical: true)
				Text(_summary)
					.font(.wasm(.subheadline))
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: 0)
		}
		.padding(16)
		.wasmGlassSurface(corner: 24)
	}

	private var _summary: String {
		var parts: [String] = []
		if !_checker.updates.isEmpty {
			parts.append(String(format: .localized("%d installed updates"), _checker.updates.count))
		}
		if !_general.newVersions.isEmpty {
			parts.append(String(format: .localized("%d new versions"), _general.newVersions.count))
		}
		return parts.isEmpty ? String.localized("Everything is up to date") : parts.joined(separator: " · ")
	}

	// MARK: Installed updates

	private var _installedSection: some View {
		VStack(alignment: .leading, spacing: 12) {
			_sectionHeader(title: .localized("Available Updates")) {
				Button(String.localized("Update All")) { _showUpdateAll = true }
					.font(.wasm(.subheadline).weight(.semibold))
					.padding(.horizontal, 14).padding(.vertical, 7)
					.wasmGlassButton(corner: 16)
			}
			ForEach(Array(_checker.updates.enumerated()), id: \.element.id) { index, update in
				_installedCard(update)
					.wasmRowAppear(index: index)
			}
		}
	}

	private func _installedCard(_ update: AppUpdate) -> some View {
		let app = update.best.app
		return VStack(alignment: .leading, spacing: 10) {
			NavigationLink {
				SourceAppsDetailView(source: update.best.repository, app: app)
			} label: {
				VStack(alignment: .leading, spacing: 10) {
					HStack(alignment: .top, spacing: 14) {
						HomeAppIcon(url: app.iconURL, size: 60)
						VStack(alignment: .leading, spacing: 5) {
							_title(update.name)
							_tag(String.localized("INSTALLED"), color: .orange)
						}
						Spacer(minLength: 0)
					}
					_metaChips(app: app, version: update.best.version)
					Text(String(format: .localized("You have %@ · from %@"),
								update.installedVersion, update.best.sourceName))
						.font(.wasm(.caption)).foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
					if let notes = _notes(app) { _notesText(notes) }
					if update.candidates.count > 1 {
						Text(String(format: .localized("Also in %d other sources"),
									update.candidates.count - 1))
							.font(.wasm(.caption2)).foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.wasmPress(scale: 0.98))

			HStack(spacing: 10) {
				_sourceLabel(update.best.sourceName)
				Spacer(minLength: 8)
				HomeGetButton(app: app, source: update.best.repository, sourceID: update.best.sourceID)
			}
		}
		.padding(16)
		.wasmGlassSurface(corner: 24)
		.contextMenu {
			SourceAppMenu(app: app, repository: update.best.repository,
						  sourceID: update.best.sourceID, updateKey: update.id)
		}
	}

	// MARK: New versions (any app)

	private var _newVersionsSection: some View {
		VStack(alignment: .leading, spacing: 12) {
			_sectionHeader(title: .localized("New Versions")) {
				Text(verbatim: .localized("Last 14 days"))
					.font(.wasm(.caption)).foregroundStyle(.secondary)
					.padding(.horizontal, 12).padding(.vertical, 6)
					.wasmGlassSurface(corner: 14)
			}
			ForEach(Array((_filter == .github ? _githubVersions : _general.newVersions).enumerated()), id: \.element.id) { index, item in
				_newVersionCard(item)
					.wasmRowAppear(index: index)
			}
		}
	}

	private func _newVersionCard(_ item: GeneralUpdatesModel.NewVersion) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			NavigationLink {
				SourceAppsDetailView(source: item.source, app: item.app)
			} label: {
				VStack(alignment: .leading, spacing: 10) {
					HStack(alignment: .top, spacing: 14) {
						HomeAppIcon(url: item.app.iconURL, size: 60)
						VStack(alignment: .leading, spacing: 5) {
							HStack(alignment: .top, spacing: 7) {
								if _unseenOnOpen.contains(item.key) {
									Circle().fill(Color.accentColor)
										.frame(width: 8, height: 8)
										.padding(.top, 7)
								}
								_title(item.app.currentName)
							}
							_tag(item.isGitHub ? String.localized("GITHUB") : String.localized("NEW"),
								 color: item.isGitHub ? .purple : .blue)
						}
						Spacer(minLength: 0)
					}
					_metaChips(app: item.app, version: item.app.currentVersion ?? "")
					if let notes = _notes(item.app) { _notesText(notes) }
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.wasmPress(scale: 0.98))

			HStack(spacing: 10) {
				_sourceLabel(item.sourceName)
				Spacer(minLength: 8)
				HomeGetButton(app: item.app, source: item.source, sourceID: item.sourceID)
			}
		}
		.padding(16)
		.wasmGlassSurface(corner: 24)
		.contextMenu {
			SourceAppMenu(app: item.app, repository: item.source, sourceID: item.sourceID)
		}
	}

	// MARK: Telegram

	private var _telegramSection: some View {
		VStack(alignment: .leading, spacing: 12) {
			_sectionHeader(title: .localized("Telegram")) {
				NavigationLink {
					TelegramFilesView()
				} label: {
					Text(verbatim: .localized("See All"))
						.font(.wasm(.subheadline).weight(.semibold))
						.foregroundStyle(Color.wasmSeeAll)
						.padding(.horizontal, 14).padding(.vertical, 7)
						.wasmGlassButton(corner: 16)
				}
			}
			ForEach(Array(_channels.enumerated()), id: \.element.id) { index, chat in
				NavigationLink {
					TelegramChatFilesView(chat: chat)
				} label: {
					HStack(spacing: 14) {
						ChannelAvatar(chat: chat, size: 52)
						VStack(alignment: .leading, spacing: 3) {
							Text(chat.title).font(.wasm(.headline))
								.lineLimit(2)
								.fixedSize(horizontal: false, vertical: true)
								.multilineTextAlignment(.leading)
							Text(String(format: .localized("%d files"), chat.fileCount))
								.font(.wasm(.caption)).foregroundStyle(.secondary)
						}
						Spacer(minLength: 8)
						Image(systemName: "chevron.right")
							.font(.wasm(.caption).weight(.semibold))
							.foregroundStyle(.tertiary)
					}
					.padding(14)
					.contentShape(Rectangle())
				}
				.buttonStyle(.wasmPress(scale: 0.98))
				.wasmGlassSurface(corner: 22)
				.wasmRowAppear(index: index)
			}
		}
	}

	// MARK: Pieces

	/// Titles wrap to two full lines and shrink a little before
	/// that — never cut with an ellipsis.
	private func _title(_ text: String) -> some View {
		Text(text)
			.font(.wasm(.headline))
			.lineLimit(2)
			.minimumScaleFactor(0.85)
			.fixedSize(horizontal: false, vertical: true)
			.multilineTextAlignment(.leading)
	}

	private func _notesText(_ notes: String) -> some View {
		Text(notes)
			.font(.wasm(.subheadline)).foregroundStyle(.secondary)
			.lineLimit(3)
			.fixedSize(horizontal: false, vertical: true)
			.multilineTextAlignment(.leading)
	}

	/// Version / size / time as separate labelled chips that wrap
	/// onto the next line instead of truncating mid-value.
	private func _metaChips(app: ASRepository.App, version: String) -> some View {
		let chips = _metaItems(app: app, version: version)
		return LazyVGrid(
			columns: [GridItem(.adaptive(minimum: 104), spacing: 8, alignment: .leading)],
			alignment: .leading, spacing: 8
		) {
			ForEach(chips, id: \.self) { chip in
				HStack(spacing: 5) {
					Image(systemName: chip.icon)
						.font(.wasm(.caption2).weight(.semibold))
					Text(chip.text)
						.font(.wasm(.caption).weight(.medium))
						.fixedSize(horizontal: false, vertical: true)
				}
				.foregroundStyle(.secondary)
				.padding(.horizontal, 10).padding(.vertical, 5)
				.wasmGlassSurface(corner: 12)
			}
		}
	}

	private struct _MetaItem: Hashable {
		let icon: String
		let text: String
	}

	private func _metaItems(app: ASRepository.App, version: String) -> [_MetaItem] {
		var items: [_MetaItem] = []
		if !version.isEmpty {
			items.append(_MetaItem(icon: "number",
				text: String(format: .localized("Version %@"), version)))
		}
		if let bytes = app.currentAppVersion?.size.map(Int64.init) ?? app.size, bytes > 0 {
			items.append(_MetaItem(icon: "internaldrive",
				text: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)))
		}
		if let date = app.currentDate?.date {
			items.append(_MetaItem(icon: "clock",
				text: date.formatted(.relative(presentation: .named))))
		}
		return items
	}

	private func _sourceLabel(_ name: String) -> some View {
		HStack(spacing: 5) {
			Image(systemName: "tray.full")
				.font(.wasm(.caption2).weight(.semibold))
			Text(name)
				.font(.wasm(.caption).weight(.medium))
				.lineLimit(2)
				.fixedSize(horizontal: false, vertical: true)
				.multilineTextAlignment(.leading)
		}
		.foregroundStyle(.secondary)
	}

	private func _sectionHeader<Trailing: View>(
		title: String, @ViewBuilder trailing: () -> Trailing
	) -> some View {
		HStack(alignment: .center, spacing: 10) {
			Text(title).font(.wasm(.title3).weight(.bold))
				.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: 8)
			trailing()
		}
		.padding(.top, 10)
	}

	private func _tag(_ title: String, color: Color) -> some View {
		Text(title)
			.font(.wasm(.caption2).weight(.bold))
			.padding(.horizontal, 8).padding(.vertical, 3)
			.background(color.opacity(0.16), in: Capsule())
			.foregroundStyle(color)
			.fixedSize()
	}

	private func _notes(_ app: ASRepository.App) -> String? {
		let text = app.currentAppVersion?.localizedDescription
			?? app.versionDescription
			?? app.currentDescription
		guard let text else { return nil }
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? nil : trimmed
	}

	private var _empty: some View {
		VStack(spacing: 12) {
			WasmUpdatesIcon(size: 64)
			Text(verbatim: .localized("Up to Date")).font(.wasm(.headline))
			Text(verbatim: .localized("No updates or new versions in your sources, GitHub or Telegram."))
				.font(.wasm(.subheadline)).foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
				.fixedSize(horizontal: false, vertical: true)
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 36)
		.padding(.horizontal, 20)
		.wasmGlassSurface(corner: 24)
	}
}
