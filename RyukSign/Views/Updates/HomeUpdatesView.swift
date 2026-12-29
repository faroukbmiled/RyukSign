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
		cachedInstalledCount = installed
		cachedUnseenCount = unseen
		cachedBadgeCount = installed + unseen
		let defaults = UserDefaults.standard
		defaults.set(cachedBadgeCount, forKey: "RyukSign.generalUpdates.cachedBadge")
		defaults.set(installed, forKey: "RyukSign.generalUpdates.cachedInstalled")
		defaults.set(unseen, forKey: "RyukSign.generalUpdates.cachedUnseen")
		defaults.set(newVersions.map(\.key), forKey: "RyukSign.generalUpdates.cachedSummary")
		defaults.set(Date.now.timeIntervalSince1970, forKey: "RyukSign.generalUpdates.cachedAt")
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
		let snapshots: [_Snapshot] = SourcesViewModel.shared.sources.map { alt, repo in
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
			newVersions = built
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
			unseenKeys = []
			return
		}
		let seen = Set(defaults.stringArray(forKey: Self._seenKey) ?? [])
		unseenKeys = keys.subtracting(seen)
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
			LazyVStack(alignment: .leading, spacing: 0) {
				WasmPullMarker(model: _pullRefresh, space: "wasmUpdatesScroll")
				_header
				if !_checker.updates.isEmpty { _installedSection }
				if !_general.newVersions.isEmpty { _newVersionsSection }
				if !_channels.isEmpty { _telegramSection }
				if _checker.updates.isEmpty && _general.newVersions.isEmpty && _channels.isEmpty {
					_empty
				}
			}
			.padding(.horizontal, 20)
			.padding(.bottom, 32)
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

	// MARK: Header

	private var _header: some View {
		HStack(spacing: 14) {
			ZStack {
				Circle().fill(LinearGradient(colors: [.blue, .purple],
											 startPoint: .topLeading, endPoint: .bottomTrailing))
				Image(systemName: "arrow.triangle.2.circlepath")
					.font(.wasm(.title2).weight(.semibold))
					.foregroundStyle(.white)
			}
			.frame(width: 56, height: 56)

			VStack(alignment: .leading, spacing: 2) {
				Text(verbatim: .localized("Updates"))
					.font(.wasm(.title2).weight(.bold))
				Text(_summary)
					.font(.wasm(.subheadline))
					.foregroundStyle(.secondary)
			}
			Spacer()
		}
		.padding(.vertical, 16)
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
		VStack(alignment: .leading, spacing: 0) {
			_sectionHeader(title: .localized("Available Updates")) {
				Button(String.localized("Update All")) { _showUpdateAll = true }
					.font(.wasm(.subheadline).weight(.semibold))
			}
			ForEach(Array(_checker.updates.enumerated()), id: \.element.id) { index, update in
				_installedRow(update)
				if index < _checker.updates.count - 1 { _divider }
			}
		}
	}

	private func _installedRow(_ update: AppUpdate) -> some View {
		let app = update.best.app
		return HStack(alignment: .top, spacing: 14) {
			NavigationLink {
				SourceAppsDetailView(source: update.best.repository, app: app)
			} label: {
				HStack(alignment: .top, spacing: 14) {
					HomeAppIcon(url: app.iconURL, size: 60)
					VStack(alignment: .leading, spacing: 3) {
						HStack(spacing: 6) {
							Text(update.name).font(.wasm(.headline)).lineLimit(1)
							_tag(String.localized("INSTALLED"), color: .orange)
						}
						Text(_metaLine(app: app, version: update.best.version))
							.font(.wasm(.caption)).foregroundStyle(.secondary).lineLimit(1)
						Text(String(format: .localized("You have %@ · from %@"),
									update.installedVersion, update.best.sourceName))
							.font(.wasm(.caption)).foregroundStyle(.secondary).lineLimit(1)
						if let notes = _notes(app) {
							Text(notes)
								.font(.wasm(.subheadline)).foregroundStyle(.secondary)
								.lineLimit(2)
								.multilineTextAlignment(.leading)
						}
						if update.candidates.count > 1 {
							Text(String(format: .localized("Also in %d other sources"),
										update.candidates.count - 1))
								.font(.wasm(.caption2)).foregroundStyle(.secondary)
						}
					}
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)

			Spacer(minLength: 8)
			HomeGetButton(app: app, source: update.best.repository, sourceID: update.best.sourceID)
				.padding(.top, 4)
		}
		.padding(.vertical, 14)
		.contextMenu {
			SourceAppMenu(app: app, repository: update.best.repository,
						  sourceID: update.best.sourceID, updateKey: update.id)
		}
	}

	// MARK: New versions (any app)

	private var _newVersionsSection: some View {
		VStack(alignment: .leading, spacing: 0) {
			_sectionHeader(title: .localized("New Versions")) {
				Text(verbatim: .localized("Last 14 days"))
					.font(.wasm(.caption)).foregroundStyle(.secondary)
			}
			ForEach(Array(_general.newVersions.enumerated()), id: \.element.id) { index, item in
				_newVersionRow(item)
				if index < _general.newVersions.count - 1 { _divider }
			}
		}
	}

	private func _newVersionRow(_ item: GeneralUpdatesModel.NewVersion) -> some View {
		HStack(alignment: .top, spacing: 14) {
			NavigationLink {
				SourceAppsDetailView(source: item.source, app: item.app)
			} label: {
				HStack(alignment: .top, spacing: 14) {
					HomeAppIcon(url: item.app.iconURL, size: 60)
					VStack(alignment: .leading, spacing: 3) {
						HStack(spacing: 6) {
							if _unseenOnOpen.contains(item.key) {
								Circle().fill(Color.accentColor).frame(width: 8, height: 8)
							}
							Text(item.app.currentName).font(.wasm(.headline)).lineLimit(1)
							_tag(item.isGitHub ? String.localized("GITHUB") : String.localized("NEW"),
								 color: item.isGitHub ? .purple : .blue)
						}
						Text(_metaLine(app: item.app, version: item.app.currentVersion ?? ""))
							.font(.wasm(.caption)).foregroundStyle(.secondary).lineLimit(1)
						Text(item.sourceName)
							.font(.wasm(.caption)).foregroundStyle(.secondary).lineLimit(1)
						if let notes = _notes(item.app) {
							Text(notes)
								.font(.wasm(.subheadline)).foregroundStyle(.secondary)
								.lineLimit(2)
								.multilineTextAlignment(.leading)
						}
					}
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)

			Spacer(minLength: 8)
			HomeGetButton(app: item.app, source: item.source, sourceID: item.sourceID)
				.padding(.top, 4)
		}
		.padding(.vertical, 14)
		.contextMenu {
			SourceAppMenu(app: item.app, repository: item.source, sourceID: item.sourceID)
		}
	}

	// MARK: Telegram

	private var _telegramSection: some View {
		VStack(alignment: .leading, spacing: 0) {
			_sectionHeader(title: .localized("Telegram")) {
				NavigationLink {
					TelegramFilesView()
				} label: {
					Text(verbatim: .localized("See All")).font(.wasm(.subheadline).weight(.semibold)).foregroundStyle(Color.wasmSeeAll)
				}
			}
			ForEach(Array(_channels.enumerated()), id: \.element.id) { index, chat in
				NavigationLink {
					TelegramChatFilesView(chat: chat)
				} label: {
					HStack(spacing: 14) {
						ChannelAvatar(chat: chat, size: 48)
						VStack(alignment: .leading, spacing: 2) {
							Text(chat.title).font(.wasm(.headline)).lineLimit(1)
							Text(String(format: .localized("%d files"), chat.fileCount))
								.font(.wasm(.caption)).foregroundStyle(.secondary)
						}
						Spacer()
						Image(systemName: "chevron.right")
							.font(.wasm(.caption).weight(.semibold))
							.foregroundStyle(.tertiary)
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.padding(.vertical, 10)
				if index < _channels.count - 1 { _divider }
			}
		}
	}

	// MARK: Pieces

	private func _sectionHeader<Trailing: View>(
		title: String, @ViewBuilder trailing: () -> Trailing
	) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			Divider()
			HStack(alignment: .firstTextBaseline) {
				Text(title).font(.wasm(.title3).weight(.bold))
				Spacer()
				trailing()
			}
			.padding(.top, 18)
			.padding(.bottom, 4)
		}
	}

	private var _divider: some View {
		Divider().padding(.leading, 74)
	}

	private func _tag(_ title: String, color: Color) -> some View {
		Text(title)
			.font(.wasm(.caption2).weight(.bold))
			.padding(.horizontal, 6).padding(.vertical, 2)
			.background(color.opacity(0.16), in: Capsule())
			.foregroundStyle(color)
	}

	private func _metaLine(app: ASRepository.App, version: String) -> String {
		var parts: [String] = []
		if !version.isEmpty {
			parts.append(String(format: .localized("Version %@"), version))
		}
		if let bytes = app.currentAppVersion?.size.map(Int64.init) ?? app.size, bytes > 0 {
			parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
		}
		if let date = app.currentDate?.date {
			parts.append(date.formatted(.relative(presentation: .named)))
		}
		return parts.joined(separator: " · ")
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
		VStack(spacing: 10) {
			Image(systemName: "checkmark.circle.fill")
				.font(.wasm(.largeTitle)).foregroundStyle(.green)
			Text(verbatim: .localized("Up to Date")).font(.wasm(.headline))
			Text(verbatim: .localized("No updates or new versions in your sources, GitHub or Telegram."))
				.font(.wasm(.subheadline)).foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 40)
	}
}
