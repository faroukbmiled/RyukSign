//
//  PinnedHeader.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

/// Section titles stay bare until they stick to the top, then get a see through stripe
enum PinnedHeader {
	/// The page's own header draws the stuck title since iOS 26, so both share one blur
	static var isInBar: Bool {
		if #available(iOS 26.0, *) { true } else { false }
	}

	static func background(isPinned: Bool) -> UIBackgroundConfiguration {
		var background = UIBackgroundConfiguration.clear()
		if isPinned, !isInBar { background.backgroundColor = .systemBackground }
		return background
	}
}

final class PinnedTitle: ObservableObject {
	struct State: Equatable {
		var text: String?
		var opensDates = false
		var height: CGFloat = 34
		/// How far the next title has pushed this one out
		var push: CGFloat = 0
	}

	@Published var state = State()
	var pickDate: () -> Void = {}
}

struct SectionTitle: View {
	let text: String
	let opensDates: Bool

	var body: some View {
		HStack(spacing: 5) {
			Text(verbatim: text)
				.font(.headline)
			if opensDates {
				Image(systemName: "chevron.down")
					.font(.caption2.weight(.bold))
					.accessibilityHidden(true)
			}
		}
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(opensDates ? .isButton : [])
	}
}

struct PinnedTitleView: View {
	@ObservedObject var title: PinnedTitle

	var body: some View {
		if let text = title.state.text {
			SectionTitle(text: text, opensDates: title.state.opensDates)
				.foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, 20)
				.offset(y: -title.state.push)
				.opacity(1 - title.state.push / title.state.height)
				.frame(height: title.state.height)
				// The list keeps its place, only the header's blur grows
				.padding(.bottom, -title.state.height)
				.allowsHitTesting(false)
		}
	}
}
