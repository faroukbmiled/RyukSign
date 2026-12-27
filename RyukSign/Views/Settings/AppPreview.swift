//
//  AppPreview.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

/// The real tab bar on a stand-in page, with room for whatever a settings page is about
struct AppPreview<Header: View, Overlay: View>: View {

	@ObservedObject var prefs: TabBarPreferences
	var downloads = DownloadStatus.State()
	@ViewBuilder var header: () -> Header
	@ViewBuilder var overlay: () -> Overlay

	private var _extra: TabEnum? { TabBarPreferences.hasExtra ? prefs.extra : nil }
	private var _isFloating: Bool { if #available(iOS 26.0, *) { true } else { false } }
	private var _bar: [TabEnum] { prefs.visibleTabs.filter { $0 != _extra } }
	private var _selected: TabEnum { _bar.contains(prefs.resolvedLaunchTab) ? prefs.resolvedLaunchTab : _bar.first ?? .library }

	var body: some View {
		VStack(spacing: 0) {
			header()
			_page
		}
		.frame(height: 262, alignment: .top)
		.overlay(alignment: .bottom) {
			SampleTabBar(tabs: _bar, selected: _selected, showsNames: prefs.showsNames && _bar.count <= 5, downloads: downloads)
				.frame(height: AppPreviewMetrics.barHeight, alignment: _isFloating ? .center : .top)
				.background { if !_isFloating { Rectangle().fill(.bar) } }
				.overlay(alignment: .topTrailing) {
					if let _extra {
						ExtraTabFace(tab: _extra, downloads: downloads)
							.offset(x: -20, y: -ExtraTabButton.size - 10)
							.transition(.scale.combined(with: .opacity))
							.id(_extra)
					}
				}
		}
		.overlay { overlay() }
		.background(Color(.systemBackground))
		.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
		.overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.primary.opacity(0.12)) }
		.animation(.smooth, value: _extra)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
		.listRowInsets(EdgeInsets())
		.listRowBackground(Color.clear)
		.listRowSeparator(.hidden)
	}

	private var _page: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text(_selected.title).font(.title2.bold())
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
	init(prefs: TabBarPreferences) {
		self.init(prefs: prefs, header: { EmptyView() }, overlay: { EmptyView() })
	}
}

private struct SampleTabBar: UIViewRepresentable {
	let tabs: [TabEnum]
	let selected: TabEnum
	let showsNames: Bool
	let downloads: DownloadStatus.State

	func makeUIView(context: Context) -> UITabBar { UITabBar() }

	func updateUIView(_ bar: UITabBar, context: Context) {
		let titles = tabs.map { showsNames ? $0.title : nil }
		if bar.items?.map(\.title) != titles || bar.items?.map(\.tag) != tabs.map(\.hashValue) {
			let items = tabs.map { tab in
				let item = UITabBarItem(title: showsNames ? tab.title : nil, image: _image(for: tab), selectedImage: nil)
				item.tag = tab.hashValue
				return item
			}
			bar.setItems(items, animated: bar.items != nil && context.transaction.animation != nil)
		}
		bar.selectedItem = bar.items?.first { $0.tag == selected.hashValue }
	}

	private func _image(for tab: TabEnum) -> UIImage? {
		tab == .downloads && downloads.isActive ? DownloadTabIcon.image(for: downloads) : UIImage(systemName: tab.icon + ".fill")
	}
}
