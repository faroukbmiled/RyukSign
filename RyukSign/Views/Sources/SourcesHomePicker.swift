//
//  SourcesHomePicker.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NukeUI

struct SourcesLayoutPicker: View {
	static let key = "RyukSign.sourcesGrid"
	@AppStorage(key) private var _isGrid = false

	var body: some View {
		Picker(selection: $_isGrid.animation()) {
			Label(String.localized("List"), systemImage: "list.bullet").tag(false)
			Label(String.localized("Grid"), systemImage: "square.grid.2x2").tag(true)
		} label: {
			HStack(spacing: 8) {
				Text(verbatim: .localized("Layout"))
				NewTag(setting: "sourcesLayout")
			}
		}
	}
}

struct SourcesHomePicker: View {
	@ObservedObject private var _collections = SourceCollections.shared
	var isInMenu = false

	var body: some View {
		Picker(selection: $_collections.home) {
			Label(String.localized("Repositories"), systemImage: "list.bullet").tag(SourcesHome.list)
			Label(String.localized("All Repositories"), systemImage: "square.stack").tag(SourcesHome.all)
			Label(String.localized("Favorite Apps"), systemImage: "star").tag(SourcesHome.favorites)
			ForEach(_collections.groups) { group in
				Label(group.name, systemImage: "rectangle.stack").tag(SourcesHome.group(group.id))
			}
		} label: {
			if isInMenu {
				Label(String.localized("Default View"), systemImage: "house")
			} else {
				HStack(spacing: 8) {
					Text(verbatim: .localized("Default View"))
					NewTag(setting: "sourcesHome")
				}
			}
		}
	}
}

struct SourceCollectionIcon: View {
	let icons: [URL]
	let systemImage: String
	var badge: String?
	var size: CGFloat = 56

	private var _padding: CGFloat { size * 0.13 }
	private var _gap: CGFloat { size * 0.07 }
	private var _cell: CGFloat { (size - _padding * 2 - _gap) / 2 }

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: Image.appIconCornerRadius(size), style: .continuous)

		Group {
			if icons.isEmpty {
				Image(systemName: systemImage)
					.font(.wasm(size: size * 0.4, weight: .semibold))
					.foregroundStyle(.tint)
			} else {
				LazyVGrid(columns: Array(repeating: GridItem(.fixed(_cell), spacing: _gap), count: 2), spacing: _gap) {
					ForEach(icons.prefix(4), id: \.self) { url in
						LazyImage(url: url) { state in
							if let image = state.image {
								image.resizable().scaledToFill()
							} else {
								Image("App_Unknown").resizable().scaledToFill()
							}
						}
						.processors([.resize(width: _cell * 3)])
						.frame(width: _cell, height: _cell)
						.clipShape(RoundedRectangle(cornerRadius: _cell * 0.26, style: .continuous))
					}
				}
				.frame(width: size - _padding * 2, height: size - _padding * 2, alignment: .topLeading)
			}
		}
		.frame(width: size, height: size)
		.background(Color(.tertiarySystemFill), in: shape)
		.overlay(shape.strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
		.overlay(alignment: .bottomTrailing) {
			if let badge {
				Image(systemName: badge)
					.font(.wasm(size: size * 0.2, weight: .bold))
					.foregroundStyle(.white)
					.frame(width: size * 0.36, height: size * 0.36)
					.background(Color.orange, in: Circle())
					.overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 2))
					.offset(x: size * 0.08, y: size * 0.08)
			}
		}
	}
}
