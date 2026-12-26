//
//  SourceNewsView.swift
//  RyukSign
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit
import NimbleViews

// MARK: - View
struct SourceNewsView: View {
	@State var isLoading = true
	@State var hasLoadedInitialData = false
	
	@State private var _selectedNewsPresenting: ASRepository.News?
	
	@Namespace private var _namespace
	
	var news: [ASRepository.News]?

	private var _visibleNews: [ASRepository.News] {
		(news ?? [])
			.filter { $0.isVisible() }
			.sorted { $0.pinned && !$1.pinned }
	}
	
	// MARK: Body
	var body: some View {
		VStack {
			if !_visibleNews.isEmpty {
				ScrollView(.horizontal, showsIndicators: false) {
					LazyHStack(spacing: 10) {
						ForEach(_visibleNews, id: \.id) { new in
							Button {
								_selectedNewsPresenting = new
							} label: {
								SourceNewsCardView(new: new)
									.compatMatchedTransitionSource(id: new.id, ns: _namespace)
							}
						}
					}
					.padding(.horizontal, 16)
				}
				.frame(height: 160)
				.opacity(isLoading ? 0 : 1)
				.transition(.opacity)
			}
		}
		.frame(height: _visibleNews.isEmpty ? 0 : 150)
		.onAppear {
			if !hasLoadedInitialData && !_visibleNews.isEmpty {
				_load()
				hasLoadedInitialData = true
			}
		}
		.fullScreenCover(item: $_selectedNewsPresenting) { new in
			SourceNewsCardInfoView(new: new)
				.compatNavigationTransition(id: new.id, ns: _namespace)
		}
	}
	
	private func _load() {
		withAnimation(.easeIn(duration: 0.3)) {
			isLoading = false
		}
	}
}
