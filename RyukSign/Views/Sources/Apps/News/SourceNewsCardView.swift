//
//  SourceNewsCardView.swift
//  RyukSign
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit
import NukeUI
import NimbleViews

// MARK: - View
struct SourceNewsCardView: View {
	@Environment(\.colorScheme) private var _colorScheme
	var new: ASRepository.News
	
	// MARK: Body
	var body: some View {
		ZStack(alignment: .bottomLeading) {
			let placeholderView = {
				Color.gray.opacity(0.2)
			}()
			
			if let iconURL = new.bannerURL(dark: _colorScheme == .dark) {
				LazyImage(url: iconURL) { state in
					if let image = state.image {
						image
							.resizable()
							.aspectRatio(contentMode: .fill)
							.frame(width: 250, height: 150)
							.clipped()
					} else {
						placeholderView
					}
				}
				.processors([.resize(width: 750)])
			} else {
				placeholderView
			}
			
			LinearGradient(
				gradient: Gradient(colors: [.black.opacity(0.8), .clear]),
				startPoint: .bottom,
				endPoint: .top
			)
			.frame(height: 70)
			.frame(maxWidth: .infinity, alignment: .bottom)
			// No per-card variable blur: a live blur over every
			// card in a scrolling shelf is a frame killer on
			// iPhone 12; the gradient above carries the text.
			.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
			
			if new.pinned {
				Image(systemName: "pin.fill")
					.font(.wasm(.caption).bold())
					.foregroundColor(.white)
					.padding(6)
					.background(Color.orange, in: Circle())
					.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
					.padding(8)
			}

			Text(new.title)
				.font(.wasm(.headline))
				.foregroundColor(.white)
				.lineLimit(2)
				.multilineTextAlignment(.leading)
				.padding()
		}
		.frame(width: 250, height: 150)
		.background(new.tintColor ?? Color.secondary)
		.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.strokeBorder(Color.gray.opacity(0.2), lineWidth: 1)
		)
	}
}

