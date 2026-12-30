//
//  ConsoleView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import IDeviceSwift

// MARK: - View
struct ConsoleView: View {
	@Environment(\.scenePhase) private var _scenePhase
	@StateObject private var _console = DeviceConsole()
	@State private var _isPaired = InstallConnection.current.isPaired
	@State private var _selected: DeviceLogEntry?
	@State private var _isPickingProcesses = false

	// MARK: Body
	var body: some View {
		EdgeToEdge { ConsoleTableView(lines: _console.lines, insets: $0, filter: $_console.filter) { _selected = $0 } }
			.overlay { _placeholder }
			.pinnedSearch(text: $_console.filter.search, prompt: .localized("Search"), hasLargeTitle: false) {
				if _isPaired { ConsoleFilterBar(filter: $_console.filter, isPickingProcesses: $_isPickingProcesses) }
			}
			.toolbar { _toolbar }
			.navigationTitle(.localized("Console"))
			.navigationBarTitleDisplayMode(.inline)
			.sheet(item: $_selected) { ConsoleEntryView(entry: $0, filter: $_console.filter) }
			.sheet(isPresented: $_isPickingProcesses) { ConsoleProcessesView(console: _console) }
			.onAppear {
				_isPaired = InstallConnection.current.isPaired
				if _isPaired { _console.appear() }
			}
			.onDisappear { _console.disappear() }
			.onChange(of: _scenePhase) { phase in
				if phase == .background { _console.enterBackground() }
				if phase == .active { _console.enterForeground() }
			}
			.onChange(of: _console.phase) { phase in
				if case .failed(let message) = phase, !_console.lines.entries.isEmpty { Toast.error(message) }
			}
	}

	@ViewBuilder
	private var _placeholder: some View {
		if !_isPaired {
			NBContentUnavailable(
				.localized("Pair This Device"),
				systemImage: "link",
				description: .localized("This connects like IDevice installs. Choose IDevice in Installation and pair this device.")
			) {
				NavigationLink { InstallationView() } label: { RowPill(title: .localized("Installation")) }
					.buttonStyle(.plain)
			}
		} else if _console.lines.entries.isEmpty {
			switch _console.phase {
			case .connecting:
				ProgressView()
			case .failed(let message):
				NBContentUnavailable(.localized("Couldn't Connect"), systemImage: "exclamationmark.triangle", description: message) {
					Button(action: _console.resume) { RowPill(title: .localized("Try Again")) }
						.buttonStyle(.plain)
				}
			case .live, .paused:
				Text(_emptyText)
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
		}
	}

	private var _emptyText: String {
		if !_console.filter.search.isEmpty { return .localized("No Results") }
		return _console.phase == .live ? .localized("Waiting for logs") : .localized("No logs yet")
	}

	// MARK: Toolbar
	@ToolbarContentBuilder
	private var _toolbar: some ToolbarContent {
		ToolbarItem(placement: .principal) {
			VStack(spacing: 1) {
				Text(.localized("Console")).font(.headline)
				if _isPaired { _status }
			}
			.accessibilityElement(children: .combine)
		}
		ToolbarItemGroup(placement: .topBarTrailing) {
			if _isPaired {
				Button { _console.isRunning ? _console.pause() : _console.resume() } label: {
					Image(systemName: _console.isRunning ? "pause.fill" : "play.fill")
						.accessibilityLabel(_console.isRunning ? String.localized("Pause") : String.localized("Resume"))
				}
				Menu { _menu } label: {
					Image(systemName: "ellipsis").accessibilityLabel(String.localized("Options"))
				}
			}
		}
	}

	private var _status: some View {
		let status: (title: String, color: Color) = switch _console.phase {
		case .connecting: (.localized("Connecting…"), .orange)
		case .live: (.localized("Live"), .green)
		case .paused: (.localized("Paused"), .secondary)
		case .failed: (.localized("Disconnected"), .red)
		}
		return HStack(spacing: 4) {
			Circle().fill(status.color).frame(width: 6, height: 6)
			Text(status.title).foregroundStyle(.secondary)
		}
		.font(.caption2.weight(.medium))
	}

	@ViewBuilder
	private var _menu: some View {
		Button(.localized("Share"), systemImage: "square.and.arrow.up", action: _share)
			.disabled(_console.lines.entries.isEmpty)
		if !_console.filter.isDefault {
			Button(.localized("Reset Filters"), systemImage: "arrow.counterclockwise") {
				_console.filter = ConsoleFilter(search: _console.filter.search)
			}
		}
		Button(.localized("Clear"), systemImage: "trash", role: .destructive, action: _console.clear)
	}

	private func _share() {
		Task {
			do {
				UIActivityViewController.show(activityItems: [try await _console.export()])
			} catch {
				Toast.error(error.message)
			}
		}
	}
}

// MARK: - ConsoleFilterBar
private struct ConsoleFilterBar: View {
	@Binding var filter: ConsoleFilter
	@Binding var isPickingProcesses: Bool

	var body: some View {
		FilterBar {
			Menu {
				Picker(.localized("Level"), selection: $filter.level) {
					Text(.localized("Everything")).tag(DeviceLogEntry.Level.debug)
					Text(.localized("Info and Above")).tag(DeviceLogEntry.Level.info)
					Text(.localized("Default and Above")).tag(DeviceLogEntry.Level.notice)
					Text(.localized("Errors Only")).tag(DeviceLogEntry.Level.error)
				}
			} label: {
				FilterChip(isSelected: filter.level != .notice) {
					Text(filter.level == .debug ? .localized("Everything") : filter.level.title)
					Image(systemName: "chevron.down").font(.caption2.weight(.bold))
				}
			}
			Button { filter.isAppsOnly.toggle() } label: {
				FilterChip(isSelected: filter.isAppsOnly) { Text(.localized("Apps")) }
			}
			Button { isPickingProcesses = true } label: {
				FilterChip(isSelected: false) { Text(.localized("Processes")) }
			}
			ForEach(filter.shownProcesses.sorted(), id: \.self) { name in
				_processChip(name, isShown: true) { filter.shownProcesses.remove(name) }
			}
			ForEach(filter.hiddenProcesses.sorted(), id: \.self) { name in
				_processChip(name, isShown: false) { filter.hiddenProcesses.remove(name) }
			}
		}
	}

	private func _processChip(_ name: String, isShown: Bool, remove: @escaping () -> Void) -> some View {
		Button(action: remove) {
			FilterChip(isSelected: isShown) {
				if !isShown { Image(systemName: "eye.slash").font(.caption) }
				Text(name)
				Image(systemName: "xmark").font(.caption2.weight(.bold))
			}
		}
		.accessibilityLabel(isShown ? name : "\(name), \(String.localized("Hidden"))")
		.accessibilityHint(String.localized("Remove"))
	}
}
