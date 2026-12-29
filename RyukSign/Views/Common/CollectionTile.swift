//
//  CollectionTile.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import NukeUI

struct CollectionTile<Icon: View>: View {
	let title: String
	var caption: String?
	var badge: String?
	var previews: [URL] = []
	var fill = Color(.secondarySystemBackground)
	var isWide = false
	@ViewBuilder let icon: () -> Icon

	var body: some View {
		Group {
			if isWide {
				HStack(spacing: NBSpacing.row) {
					icon()
					VStack(alignment: .leading, spacing: 3) {
						_title
						_caption
					}
					Spacer(minLength: 0)
					_IconStack(urls: previews, border: fill)
					_badge
				}
			} else {
				VStack(alignment: .leading, spacing: 14) {
					HStack(alignment: .top) {
						icon()
						Spacer(minLength: 0)
						_badge
					}
					VStack(alignment: .leading, spacing: 3) {
						_title
						HStack(spacing: 6) {
							_caption
							Spacer(minLength: 0)
							_IconStack(urls: previews, border: fill)
						}
						.frame(height: 24)
					}
				}
			}
		}
		.foregroundStyle(Color.primary)
		.padding(14)
		.background(fill, in: _shape)
		.contentShape(.contextMenuPreview, _shape)
		.contentShape(_shape)
		.accessibilityElement(children: .combine)
	}

	private var _title: some View {
		Text(title)
			.font(.wasm(.headline))
			.lineLimit(1)
			.minimumScaleFactor(0.85)
	}

	private var _caption: some View {
		Text(caption ?? " ")
			.font(.wasm(.subheadline).weight(.medium))
			.foregroundStyle(.secondary)
			.lineLimit(1)
			.contentTransition(.numericText())
	}

	@ViewBuilder
	private var _badge: some View {
		if let badge {
			Image(systemName: badge)
				.font(.wasm(.footnote))
				.foregroundStyle(badge == "crown.fill" ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
		}
	}

	private var _shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }
}

private struct _IconStack: View {
	let urls: [URL]
	let border: Color

	var body: some View {
		HStack(spacing: -7) {
			ForEach(urls, id: \.self) { url in
				LazyImage(url: url) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
					} else {
						Color(.tertiarySystemFill)
					}
				}
				.processors([.resize(width: 66)])
				.frame(width: 22, height: 22)
				.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
				.padding(1.5)
				.background(border, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
			}
		}
		.accessibilityHidden(true)
	}
}

struct CollectionRow<Icon: View>: View {
	let title: String
	let subtitle: String
	let count: Int?
	let action: () -> Void
	@ViewBuilder let icon: () -> Icon

	@Environment(\.horizontalSizeClass) private var _sizeClass

	var body: some View {
		Button(action: action) {
			HStack(spacing: NBSpacing.row) {
				icon()
				NBTitleWithSubtitleView(title: title, subtitle: subtitle, linelimit: 1)
				RowCount(count: count)
				if _sizeClass == .compact {
					Image(systemName: "chevron.forward")
						.font(.wasm(.footnote).weight(.semibold))
						.foregroundStyle(.tertiary)
				}
			}
			.foregroundStyle(Color.primary)
			.adaptiveCard()
		}
	}
}

struct RowCount: View {
	let count: Int?

	var body: some View {
		if let count {
			Text(count, format: .number.notation(.compactName))
				.font(.wasm(.subheadline).weight(.medium))
				.foregroundStyle(.secondary)
				.contentTransition(.numericText())
				.fixedSize()
		}
	}
}

struct CollectionTileGrid<Content: View>: View {
	@ViewBuilder let content: () -> Content

	var body: some View {
		LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12, content: content)
	}
}
