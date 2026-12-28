//
//  AppPreview.swift
//  RyukSign
//

import SwiftUI

/// Live stand-in page + tab bar for settings. Pure SwiftUI with
/// equal-width columns: a real UITabBar squeezed into this card
/// overlapped its icons and labels (screenshot 2026-12-28), and
/// only rebuilt items when titles changed, so edits looked dead.
/// Every input here is observed/passed live, so any settings
/// change redraws the preview immediately.
struct AppPreview<Header: View, Overlay: View>: View {

	@ObservedObject var prefs: TabBarPreferences
	var downloads = DownloadStatus.State()
	/// Home profile button mock (Tab Bar settings); nil hides it.
	var profileButton: Bool? = nil
	@ViewBuilder var header: () -> Header
	@ViewBuilder var overlay: () -> Overlay

	private var _bar: [TabEnum] { prefs.inBarTabs }
	private var _selected: TabEnum { _bar.contains(prefs.resolvedLaunchTab) ? prefs.resolvedLaunchTab : _bar.first ?? .library }
	private var _compact: Bool { prefs.collapses }

	var body: some View {
		VStack(spacing: 0) {
			header()
			_page
		}
		.frame(height: 262, alignment: .top)
		.overlay(alignment: .bottom) {
			HStack(alignment: .center, spacing: 10) {
				_sampleBar
				if let separate = prefs.separateTab {
					Image(systemName: separate.roundIcon)
						.font(.body.weight(.semibold))
						.frame(width: 52, height: 52)
						.background(.ultraThinMaterial, in: Circle())
						.overlay { Circle().strokeBorder(.primary.opacity(0.12)) }
						.transition(.scale.combined(with: .opacity))
				}
			}
			.padding(.horizontal, 14)
			.padding(.bottom, 12)
		}
		.overlay { overlay() }
		.background(Color(.systemBackground))
		.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
		.overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.primary.opacity(0.12)) }
		.animation(.smooth, value: _bar)
		.animation(.smooth, value: prefs.separateTab)
		.animation(.smooth, value: prefs.showsNames)
		.animation(.smooth, value: prefs.collapses)
		.animation(.smooth, value: _selected)
		.animation(.smooth, value: profileButton)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
		.listRowInsets(EdgeInsets())
		.listRowBackground(Color.clear)
		.listRowSeparator(.hidden)
	}

	/// Equal columns, icon above label, selected pill behind its
	/// own column only — nothing can overlap at any tab count.
	private var _sampleBar: some View {
		HStack(spacing: 0) {
			ForEach(_bar, id: \.self) { tab in
				VStack(spacing: 3) {
					_icon(for: tab)
						.font(.system(size: _compact ? 17 : 20, weight: .semibold))
						.frame(height: 24)
					if prefs.showsNames && !_compact {
						Text(tab.title)
							.font(.system(size: 10, weight: .medium))
							.lineLimit(1)
							.minimumScaleFactor(0.7)
					}
				}
				.foregroundStyle(tab == _selected ? Color.accentColor : Color.primary.opacity(0.75))
				.frame(maxWidth: .infinity)
				.padding(.vertical, _compact ? 7 : 8)
				.background {
					if tab == _selected {
						Capsule().fill(Color.primary.opacity(0.10))
							.padding(.horizontal, 2)
					}
				}
				.transition(.opacity.combined(with: .scale(scale: 0.8)))
			}
		}
		.padding(.horizontal, 6)
		.background(.ultraThinMaterial, in: Capsule())
		.overlay { Capsule().strokeBorder(.primary.opacity(0.12)) }
		.frame(maxWidth: _compact ? 220 : .infinity)
	}

	@ViewBuilder
	private func _icon(for tab: TabEnum) -> some View {
		if tab == .downloads && downloads.isActive {
			// Live progress ring instead of a stale static icon.
			ZStack {
				Circle().stroke(Color.primary.opacity(0.2), lineWidth: 2.5)
				Circle()
					.trim(from: 0, to: max(0.05, downloads.progress))
					.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
					.rotationEffect(.degrees(-90))
				Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold))
			}
			.frame(width: 22, height: 22)
		} else {
			Image(systemName: tab.icon)
		}
	}

	private var _page: some View {
		VStack(alignment: .leading, spacing: 14) {
			HStack {
				Text(_selected.title).font(.title2.bold())
				Spacer()
				if profileButton == true {
					Image(systemName: "person.crop.circle.fill")
						.font(.title3)
						.foregroundStyle(.secondary)
						.transition(.scale.combined(with: .opacity))
				}
			}
			ForEach(0..<2, id: \.self) { row in
				HStack(spacing: 12) {
					RoundedRectangle(cornerRadius: 9, style: .continuous).frame(width: 38, height: 38)
					VStack(alignment: .leading, spacing: 7) {
						Capsule().frame(width: row == 0 ? 120 : 90, height: 9)
						Capsule().frame(width: row == 0 ? 80 : 130, height: 7).opacity(0.6)
					}
				}
				.foregroundStyle(Color(.tertiarySystemFill))
			}
		}
		.padding(18)
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}

enum AppPreviewMetrics {
	static let barHeight: CGFloat = 83
}

extension AppPreview where Header == EmptyView, Overlay == EmptyView {
	init(prefs: TabBarPreferences, profileButton: Bool? = nil) {
		self.init(prefs: prefs, profileButton: profileButton, header: { EmptyView() }, overlay: { EmptyView() })
	}
}
