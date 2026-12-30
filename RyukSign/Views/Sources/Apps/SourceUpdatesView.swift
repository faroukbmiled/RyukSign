//
//  SourceUpdatesView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NukeUI
import AltSourceKit
import NimbleViews
import NimbleExtensions

struct UpdateRoute: Identifiable, Hashable {
	let id = UUID()
	let key: String
	let sourceIDs: Set<String>?

	/// Scoped routes live inside the Sources stack, where jumping to Sources would race the pop.
	var isInSources: Bool { sourceIDs != nil }

	static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
	func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct SourceUpdatesView: View {
	@ObservedObject private var _checker = AppUpdateChecker.shared
	@AppStorage(AppUpdateChecker.groupKey) private var _groupsByApp = true
	@AppStorage(AppUpdateChecker.updateAllKey) private var _showsUpdateAll = true
	@State private var _isUpdatingAll = false

	let tabs: SourceTabBarView?
	let updates: [AppUpdate]
	let sort: SourceAppsView.SortOption
	let ascending: Bool
	var onSelect: (AppUpdate) -> Void
	var onOpen: (AppUpdate.Candidate) -> Void

	var body: some View {
		NBFlatList(pinsHeaders: true) {
			if let tabs {
				tabs
					.listRowInsets(EdgeInsets())
					.listRowSeparator(.hidden)
			}
			if _showsUpdateAll, updates.count > 1 {
				_updateAllHeader
			}

			if _groupsByApp {
				_sections(updates, name: \.name, date: \.best.date) { update in
					if _checker.isAutomatic(update) {
						_candidateRow(update.best, of: update, subtitle: update.summary)
					} else {
						AppUpdateRow(update: update) {
							onSelect(update)
						}
						.contextMenu {
							SourceAppMenu(app: update.best.app, repository: update.best.repository, sourceID: update.best.sourceID, updateKey: update.id)
						}
					}
				}
			} else {
				let rows = updates.flatMap { update in update.candidates.map { (update: update, candidate: $0) } }
				_sections(rows, name: \.candidate.app.currentName, date: \.candidate.date) { row in
					_candidateRow(row.candidate, of: row.update, subtitle: row.candidate.subtitle(detail: row.candidate.sourceName, row.candidate.app.currentDescription))
				}
			}
		}
		.compactTopMargin()
		.sheet(isPresented: $_isUpdatingAll) {
			UpdateAllView(updates: updates, sort: sort, ascending: ascending)
		}
	}

	private var _updateAllHeader: some View {
		HStack {
			Text(verbatim: .localized("%lld Updates", arguments: updates.count))
				.font(.headline)
			Spacer()
			Button(.localized("Update All")) {
				NBHaptic.tap()
				_isUpdatingAll = true
			}
			.font(.headline)
			.buttonStyle(.borderless)
		}
		.listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16))
		.listRowSeparator(.hidden)
	}

	private func _sections<Item, Row: View>(
		_ items: [Item],
		name: (Item) -> String,
		date: (Item) -> Date?,
		@ViewBuilder row: @escaping (Item) -> Row
	) -> some View {
		ForEach(sort.sections(items, ascending: ascending, name: name, date: date)) { section in
			Section {
				ForEach(section.items.indices, id: \.self) { index in
					row(section.items[index])
						.listRowSeparator(.hidden, edges: index == 0 ? .top : [])
				}
			} header: {
				if let title = section.title {
					Text(title)
						.font(.headline)
				}
			}
		}
	}

	private func _candidateRow(_ candidate: AppUpdate.Candidate, of update: AppUpdate, subtitle: String) -> some View {
		SourceAppsCellView(source: candidate.repository, app: candidate.app, subtitle: subtitle)
			.contentShape(Rectangle())
			.onTapGesture { onOpen(candidate) }
			.contextMenu {
				OtherSourcesButton(update: update) { onSelect(update) }
				SourceAppMenu(app: candidate.app, repository: candidate.repository, sourceID: candidate.sourceID, updateKey: update.id)
			}
	}
}

struct OtherSourcesButton: View {
	let update: AppUpdate
	var onChooseSource: () -> Void

	var body: some View {
		if update.candidates.count > 1 {
			Button(.localized("Other Sources"), systemImage: "square.stack", action: onChooseSource)
		}
	}
}

private extension View {
	@ViewBuilder
	func compactTopMargin() -> some View {
		if #available(iOS 17, *) {
			contentMargins(.top, 0, for: .scrollContent)
		} else {
			self
		}
	}
}

struct UpdateIcon: View {
	let update: AppUpdate
	var size: CGFloat = 54

	var body: some View {
		if let app = AppUpdateChecker.shared.libraryApp(for: update) {
			FRAppIconView(app: app, size: size)
		} else {
			LazyImage(url: update.best.app.iconURL) { state in
				(state.image ?? Image("App_Unknown")).appIconStyle(size: size)
			}
		}
	}
}

struct AppUpdateRow: View {
	@ObservedObject private var _downloads = DownloadManager.shared

	let update: AppUpdate
	var onSelect: () -> Void

	var body: some View {
		HStack(spacing: 2) {
			HStack(spacing: NBSpacing.row) {
				UpdateIcon(update: update)
				NBTitleWithSubtitleView(title: update.name, subtitle: update.summary, linelimit: 0)
			}

			Spacer(minLength: 8)

			if let download = _downloads.download(for: update) {
				DownloadProgressButton(download: download)
			} else {
				UpdateCapsuleButton(action: onSelect)
			}
		}
		.contentShape(Rectangle())
		.onTapGesture(perform: onSelect)
	}
}

struct UpdateCapsuleButton: View {
	var title: String = .localized("Update")
	var isProminent = true
	var action: () -> Void

	var body: some View {
		Button {
			NBHaptic.tap()
			action()
		} label: {
			RowPill(title: title, style: isProminent ? .prominent : .plain)
		}
		.buttonStyle(.borderless)
	}
}

/// Closures passed down these pages loop forever on iOS 16
final class UpdateSelection: ObservableObject {
	@Published var choices: [String: AppUpdate.Candidate]
	@Published var route: UpdateRoute?

	init(choices: [String: AppUpdate.Candidate]) { self.choices = choices }
}

struct SourceChoice {
	let candidate: AppUpdate.Candidate
	let key: String
	let selection: UpdateSelection

	var isSelected: Bool { selection.choices[key] == candidate }

	func select() {
		selection.choices[key] = candidate
		selection.route = nil
	}
}

struct SelectSourceButton: View {
	let choice: SourceChoice

	var body: some View {
		UpdateCapsuleButton(
			title: .localized(choice.isSelected ? "Selected" : "Select"),
			isProminent: !choice.isSelected,
			action: choice.select
		)
	}
}

struct UpdatePickerView: View {
	@Environment(\.dismiss) private var _dismiss
	@ObservedObject private var _checker = AppUpdateChecker.shared
	@State private var _route: AppUpdate.Candidate?
	@State private var _searchText = ""
	@State private var _sort = SourceAppsView.SortOption.saved
	@AppStorage(SourceAppsView.sortAscendingKey) private var _ascending = true

	let route: UpdateRoute
	/// Picks a source for Update All instead of downloading
	var selection: UpdateSelection? = nil

	private var _update: AppUpdate? {
		let update = _checker.updates.first { $0.id == route.key }
		return route.sourceIDs.map { ids in update?.scoped(to: ids) } ?? update
	}

	var body: some View {
		Group {
			if let update = _update {
				_list(update)
					.if(update.candidates.count > 5) {
						$0.searchable(text: $_searchText, placement: .navigationBarDrawer(displayMode: .automatic))
					}
			} else {
				NBContentUnavailable(
					.localized("Up to Date"),
					systemImage: "checkmark.circle",
					description: .localized(_checker.activePin(for: route.key) == nil ? "No newer version in your sources." : "No newer version in the source you chose.")
				) {
					if _checker.pins[route.key] != nil {
						Button(MenuAction.updateSource.title) { UpdateSourceView.present(for: route.key) }
							.buttonStyle(.bordered)
					}
				}
			}
		}
		.navigationTitle(.localized(selection == nil ? "Update" : "Choose Source"))
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .primaryAction) {
				Menu {
					SortPicker(selection: $_sort)
					if _sort != .default {
						SortOrderPicker(ascending: $_ascending)
					}
				} label: {
					Image(systemName: "line.3.horizontal.decrease")
						.accessibilityLabel(String.localized("Options"))
				}
			}
		}
		.navigationDestinationIfAvailable(item: $_route) { candidate in
			SourceAppsDetailView(
				source: candidate.repository,
				app: candidate.app,
				choice: _choice(candidate)
			)
		}
	}

	private func _choice(_ candidate: AppUpdate.Candidate) -> SourceChoice? {
		selection.map { SourceChoice(candidate: candidate, key: route.key, selection: $0) }
	}

	private func _list(_ update: AppUpdate) -> some View {
		let candidates = _searchText.isEmpty ? update.candidates : update.candidates.filter { candidate in
			[candidate.sourceName, candidate.version, candidate.app.currentDescription ?? ""]
				.contains { $0.localizedCaseInsensitiveContains(_searchText) }
		}
		let app = _checker.libraryApp(for: update)
		let origin = app?.uuid.flatMap { AppOrigins.shared.all[$0] }
		let sameMod = candidates.filter { $0.isSameMod(as: origin) }
		let showsSource = update.candidates.contains { $0.sourceID != update.best.sourceID }
		let lookalikes = Dictionary(grouping: update.candidates) { [$0.app.name, $0.version, $0.sourceID] }.filter { $1.count > 1 }
		let subtitle = { (candidate: AppUpdate.Candidate) in
			let isLookalike = lookalikes[[candidate.app.name, candidate.version, candidate.sourceID]] != nil
			return candidate.subtitle(detail: showsSource && !isLookalike ? candidate.sourceName : candidate.app.currentDescription)
		}
		let sections = _sort.sections(
			candidates.filter { !$0.isSameMod(as: origin) },
			ascending: _ascending,
			name: \.sourceName,
			date: \.date
		)

		return NBFlatList(pinsHeaders: true) {
			HStack(spacing: NBSpacing.row) {
				if let app {
					FRAppIconView(app: app, size: 54)
				}
				VStack(alignment: .leading, spacing: 2) {
					Text(update.name)
						.font(.headline)
					Text(verbatim: .localized("Installed %@", arguments: update.installedVersion))
						.font(.subheadline)
						.foregroundStyle(.secondary)
					if selection == nil {
						LinkLabelButton(.localized("Update Source: %@", arguments: _checker.pinnedSource(for: update.id)?.name ?? .localized("All Sources"))) {
							UpdateSourceView.present(for: update.id, app: app)
						}
					}
				}
			}
			.listRowSeparator(.hidden, edges: .top)

			if !sameMod.isEmpty {
				Section {
					ForEach(sameMod) { _row($0, subtitle: subtitle($0), key: update.id) }
				} header: {
					Text(.localized("Same as Yours"))
						.font(.headline)
				}
			}

			ForEach(sections) { section in
				Section {
					ForEach(section.items) { _row($0, subtitle: subtitle($0), key: update.id) }
				} header: {
					Text(section.title ?? .localized("Available"))
						.font(.headline)
				}
			}
		}
	}

	private func _row(_ candidate: AppUpdate.Candidate, subtitle: String, key: String) -> some View {
		HStack(spacing: 2) {
			FRIconCellView(
				title: candidate.app.currentName,
				subtitle: subtitle,
				iconUrl: candidate.app.iconURL,
				titleLines: 2
			)
			Spacer(minLength: 8)
			if let choice = _choice(candidate) {
				SelectSourceButton(choice: choice)
			} else {
				UpdateCapsuleButton {
					DownloadManager.shared.startDownload(for: candidate.app, from: candidate.sourceID)
					_dismiss()
				}
			}
		}
		.contentShape(Rectangle())
		.onTapGesture {
			_route = candidate
		}
		.contextMenu {
			if !route.isInSources {
				Button(.localized("View in Sources"), systemImage: TabEnum.sources.icon) {
					_dismiss()
					ViewInSources.open(candidate)
				}
			}
			SourceAppMenu(app: candidate.app, repository: candidate.repository, sourceID: candidate.sourceID, updateKey: key)
		}
	}
}

enum ViewInSources {
	static func open(_ candidate: AppUpdate.Candidate) {
		Presentation.afterDismiss {
			AppNavigationManager.shared.navigateToApp(
				appId: candidate.app.currentUniqueId,
				appName: candidate.app.currentName,
				sourceIdentifier: candidate.sourceID,
				opensDetail: true
			)
		}
	}
}

extension AppUpdate {
	var summary: String {
		let count = Set(candidates.map(\.sourceID)).count
		let sources = count == 1 ? best.sourceName : .localized("%lld Sources", arguments: count)
		return "\(installedVersion) → \(best.version) • \(sources)"
	}
}

extension AppUpdate.Candidate {
	var date: Date? { app.currentDate?.date }

	func subtitle(detail: String?...) -> String {
		([version] + detail)
			.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
			.joined(separator: " • ")
	}
}

struct SortedSection<Item>: Identifiable {
	let title: String?
	var items: [Item]
	var id: String { title ?? "" }
}

extension SourceAppsView.SortOption {
	private static let _dayFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateFormat = "MMMM d, yyyy"
		return formatter
	}()

	func sections<Item>(
		_ items: [Item],
		ascending: Bool,
		name: (Item) -> String,
		date: (Item) -> Date?
	) -> [SortedSection<Item>] {
		switch self {
		case .default:
			return items.isEmpty ? [] : [SortedSection(title: nil, items: ascending ? items : items.reversed())]

		case .name:
			let sorted = items.sorted {
				let order = name($0).localizedCaseInsensitiveCompare(name($1))
				return order == (ascending ? .orderedAscending : .orderedDescending)
			}
			var groups: [String: [Item]] = [:]
			var keys: [String] = []
			for item in sorted {
				let first = name(item).trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "#"
				let key = first.range(of: "[A-Z]", options: .regularExpression) != nil ? first : "#"
				if groups[key] == nil { keys.append(key) }
				groups[key, default: []].append(item)
			}
			keys = keys.filter { $0 != "#" } + keys.filter { $0 == "#" }
			return keys.map { SortedSection(title: $0, items: groups[$0] ?? []) }

		case .date:
			let days = Dictionary(grouping: items) { date($0)?.stripTime() ?? .distantPast }
			return days.keys
				.sorted { ascending ? $0 > $1 : $0 < $1 }
				.map { day in
					SortedSection(
						title: Self._dayFormatter.string(from: day),
						items: (days[day] ?? []).sorted { (date($0) ?? .distantPast) > (date($1) ?? .distantPast) }
					)
				}
		}
	}
}
