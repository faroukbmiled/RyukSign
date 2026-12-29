//
//  SourceNewsCardInfoView.swift
//  RyukSign
//
//  Created by samara on 8.06.2025.
//

import SwiftUI
import AltSourceKit
import NukeUI
import NimbleViews

// MARK: - View
struct SourceNewsCardInfoView: View {
	var new: ASRepository.News
	
	// MARK: Body
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 20) {
					ZStack(alignment: .bottomLeading) {
						let placeholderView = {
							Color.gray.opacity(0.2)
						}()
						
						if let iconURL = new.allImageURLs.first {
							LazyImage(url: iconURL) { state in
								if let image = state.image {
									Color.clear.overlay(
									image
										.resizable()
										.aspectRatio(contentMode: .fill)
									)
								} else {
									placeholderView
								}
							}
							.processors([.resize(width: 1050)])
						} else {
							placeholderView
						}
					}
					.frame(height: 220)
					.frame(maxWidth: .infinity)
					.background(new.tintColor ?? Color.secondary)
					.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
					.overlay(
						RoundedRectangle(cornerRadius: 12, style: .continuous)
							.strokeBorder(Color.gray.opacity(0.2), lineWidth: 1)
					)
					
					VStack(alignment: .leading, spacing: 12) {
						Text(new.title)
							.font(.wasm(.title).bold())
							.foregroundStyle(.tint)
							.multilineTextAlignment(.leading)
						
						if !new.caption.isEmpty {
							Text(new.caption)
								.font(.wasm(.body))
								.foregroundStyle(.secondary)
								.multilineTextAlignment(.leading)
						}
						
						if new.allImageURLs.count > 1 {
						ScrollView(.horizontal, showsIndicators: false) {
							LazyHStack(spacing: 10) {
								ForEach(new.allImageURLs, id: \.self) { imageURL in
									LazyImage(url: imageURL) { state in
										if let image = state.image {
											image
												.resizable()
												.aspectRatio(contentMode: .fill)
												.frame(width: 260, height: 160)
												.clipped()
										} else {
											Color.gray.opacity(0.2)
												.frame(width: 260, height: 160)
										}
									}
									.processors([.resize(width: 780)])
									.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
								}
							}
						}
					}

					ForEach(new.buttons) { button in
						Button {
							UIApplication.shared.open(button.url)
						} label: {
							NBSheetButton(title: button.title, systemImage: "arrow.up.right")
						}
						.buttonStyle(.plain)
					}

					if let url = new.url {
							Button {
								UIApplication.shared.open(url)
							} label: {
								NBSheetButton(title: .localized("Open"), systemImage: "arrow.up.right")
							}
							.buttonStyle(.plain)
						}
						
						if let date = new.date?.date {
							Text(date.formatted(date: .abbreviated, time: .omitted))
								.font(.wasm(.footnote))
								.foregroundStyle(.secondary)
						}
					}
				}
				.frame(
					minWidth: 0,
					maxWidth: .infinity,
					minHeight: 0,
					maxHeight: .infinity,
					alignment: .topLeading
				)
				.padding()
			}
			.background(Color(uiColor: .systemBackground))
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
	}
}
