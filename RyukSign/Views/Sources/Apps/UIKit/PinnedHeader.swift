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
		var height: CGFloat = 34
		/// How far the next title has pushed this one out
		var push: CGFloat = 0
	}

	@Published var state = State()
}

struct PinnedTitleView: View {
	@ObservedObject var title: PinnedTitle

	var body: some View {
		if let text = title.state.text {
			Text(verbatim: text)
				.font(.wasm(.headline))
				.foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, 20)
				.offset(y: -title.state.push)
				.opacity(1 - title.state.push / title.state.height)
				.frame(height: title.state.height)
				// The list keeps its place, only the header's blur grows
				.padding(.bottom, -title.state.height)
		}
	}
}
