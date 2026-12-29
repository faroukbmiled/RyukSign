//
//  DownloadsSettingsView.swift
//  RyukSign
//
//  Created by Ryuk on 13.10.2025.
//
import SwiftUI
import NimbleViews

// MARK: - View
struct DownloadsSettingsView: View {
	@AppStorage(DownloadDisplay.key) private var _display = DownloadDisplay.floating
	@AppStorage(DownloadBubble.sizeKey) private var _size = DownloadBubble.defaultSize
	@AppStorage("Feather.dynamicOverlaySize") private var _fitsMenu = true
	@AppStorage("Feather.backgroundDownloadHeaderStartState") private var _headerState = ConditionalDownloadHeaderView.HeaderState.collapsed
	@AppStorage("Feather.showDownloadHeaderInSourcesTab") private var _showsHeaderInSources = true
	@AppStorage(DownloadManager.keepRecentKey) private var _keepsRecent = true
	@ObservedObject private var _tabs = TabBarPreferences.shared

	private var _hasTab: Bool { !_tabs.isHidden(.downloads) }

	// MARK: Body
	var body: some View {
		NBList(String.localized("Downloads")) {
			Section {
				DownloadDisplayPreview(prefs: _tabs, display: _display, size: _size, headerState: _headerState, fitsMenu: _fitsMenu, showsHeaderInSources: _showsHeaderInSources)
			}

			Section {
				Picker(selection: $_display) {
					ForEach(DownloadDisplay.allCases, id: \.self) { Text($0.title).tag($0) }
				} label: {
					Label(String.localized("Show Progress"), systemImage: "eye")
				}
				.settingsAnchor(String.localized("Show Progress"))

				switch _display {
				case .floating: _floatingOptions
				case .header: _headerOptions
				case .off: EmptyView()
				}
			} footer: {
				Text(_display.note(hasTab: _hasTab))
			}

			Section {
				Toggle(String.localized("Downloads Tab"), systemImage: TabEnum.downloads.icon, isOn: Binding(
					get: { _hasTab },
					set: { _tabs.setHidden(.downloads, !$0) }
				))
				.settingsAnchor(String.localized("Downloads Tab"))
			} footer: {
				if let note = _tabs.delayNote {
					Text(note)
				}
			}

			Section {
				Toggle(String.localized("Keep Recent Downloads"), systemImage: "clock", isOn: $_keepsRecent)
					.settingsAnchor(String.localized("Keep Recent Downloads"))
					.onChange(of: _keepsRecent) { keeps in
						if !keeps { DownloadManager.shared.clearFinished() }
					}
				RowButton(String.localized("Open Downloads"), systemImage: "arrow.up.forward") { DownloadsNavigator.shared.open() }
			} footer: {
				Text(verbatim: .localized("Failed downloads always stay so you can retry them."))
			}
		}
		.animation(.default, value: _display)
	}

	@ViewBuilder
	private var _floatingOptions: some View {
		VStack(spacing: 6) {
			HStack(spacing: 10) {
				Label {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Icon Size"))
						NewTag(setting: DownloadBubble.sizeKey)
					}
				} icon: {
					Image(systemName: "circle.dashed")
				}
				Spacer()
				if _size != DownloadBubble.defaultSize {
					Button { withAnimation(.smooth) { _size = DownloadBubble.defaultSize } } label: {
						Image(systemName: "arrow.counterclockwise")
							.font(.wasm(.footnote).weight(.semibold))
							.accessibilityLabel(String.localized("Reset to Default"))
					}
					.buttonStyle(.borderless)
					.transition(.opacity)
				}
				Text(verbatim: "\(Int(_size))")
					.monospacedDigit()
					.foregroundStyle(.secondary)
			}
			Slider(value: Binding(get: { _size }, set: { _size = $0.rounded() }), in: DownloadBubble.sizes)
				.accessibilityLabel(String.localized("Icon Size"))
		}
		.settingsAnchor(String.localized("Icon Size"))

		// The menu is clear glass now, like the install
		// card — no opaque menu colour to pick anymore.
		Toggle(isOn: $_fitsMenu) {
			Label {
				HStack(spacing: 8) {
					Text(verbatim: .localized("Fit Menu to Downloads"))
					NewTag(setting: "downloads.glassSheet")
				}
			} icon: {
				Image(systemName: "arrow.up.and.down")
			}
		}
		.settingsAnchor(String.localized("Fit Menu to Downloads"))
	}

	@ViewBuilder
	private var _headerOptions: some View {
		Picker(selection: $_headerState) {
			Text(verbatim: .localized("Minimized")).tag(ConditionalDownloadHeaderView.HeaderState.minimized)
			Text(verbatim: .localized("Collapsed")).tag(ConditionalDownloadHeaderView.HeaderState.collapsed)
			Text(verbatim: .localized("Expanded")).tag(ConditionalDownloadHeaderView.HeaderState.expanded)
		} label: {
			Label(String.localized("Starts As"), systemImage: "rectangle.topthird.inset.filled")
		}
		.settingsAnchor(String.localized("Starts As"))

		Toggle(String.localized("Show in Sources Tab"), systemImage: TabEnum.sources.icon, isOn: $_showsHeaderInSources)
			.settingsAnchor(String.localized("Show in Sources Tab"))
	}
}

// MARK: - Preview
/// The real button and header in their real size
private struct DownloadDisplayPreview: View {
	@ObservedObject var prefs: TabBarPreferences
	let display: DownloadDisplay
	let size: CGFloat
	let headerState: ConditionalDownloadHeaderView.HeaderState
	let fitsMenu: Bool
	let showsHeaderInSources: Bool

	private static let _sample: Download = {
		let download = Download(id: "preview", url: URL(fileURLWithPath: "/WasmSign.ipa"))
		download.isActive = true
		download.totalBytes = 48_000_000
		download.bytesDownloaded = 30_000_000
		download.progress = 0.625
		return download
	}()
	private static let _status = DownloadStatus.State(phase: .downloading, count: 1, step: 10)

	private var _bottom: CGFloat {
		AppPreviewMetrics.barHeight + FloatingButtonStage.margin
	}

	var body: some View {
		AppPreview(prefs: prefs, downloads: Self._status) {
			if display == .header && showsHeaderInSources {
				_header
					.padding(.top, 10)
					.transition(.move(edge: .top).combined(with: .opacity))
			}
		} overlay: {
			if display == .floating {
				VStack(alignment: .trailing, spacing: 8) {
					_menuMock
					// The face carries its own glass now,
					// exactly as it floats over the app.
					DownloadBubbleFace(state: .running(DownloadProgressSummary([Self._sample]), count: 1), size: size)
						.frame(width: size, height: size)
				}
				.padding(.trailing, FloatingButtonStage.margin)
				.padding(.bottom, _bottom)
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
				.transition(.scale(scale: 0.5).combined(with: .opacity))
			}
		}
		.animation(.smooth, value: display)
		.animation(.smooth, value: headerState)
		.animation(.smooth, value: size)
		.animation(.smooth, value: fitsMenu)
		.animation(.smooth, value: showsHeaderInSources)
	}

	/// Live mock of the floating menu: the same clear-glass
	/// surface the real sheet uses, and the fit-to-downloads
	/// height changes the moment its setting changes.
	private var _menuMock: some View {
		VStack(alignment: .leading, spacing: 6) {
			Capsule().frame(width: 86, height: 8)
			Capsule().frame(width: 60, height: 8).opacity(0.6)
			if !fitsMenu {
				Capsule().frame(width: 74, height: 8).opacity(0.35)
				Capsule().frame(width: 52, height: 8).opacity(0.2)
			}
		}
		.foregroundStyle(.primary.opacity(0.85))
		.padding(12)
		.wasmGlassSurface(corner: 16)
		.shadow(color: .black.opacity(0.18), radius: 12, y: 6)
	}

	@ViewBuilder
	private var _header: some View {
		switch headerState {
		case .minimized: MinimizedConditionalHeader(downloads: [Self._sample], viewState: .constant(.minimized))
		case .collapsed: CollapsedConditionalHeader(downloads: [Self._sample], viewState: .constant(.collapsed))
		case .expanded: ExpandedConditionalHeader(downloads: [Self._sample], viewState: .constant(.expanded))
		}
	}
}
