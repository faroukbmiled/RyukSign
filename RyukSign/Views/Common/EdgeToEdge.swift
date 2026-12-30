//
//  EdgeToEdge.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct EdgeToEdge<Content: View>: View {
	@ViewBuilder let content: (EdgeInsets) -> Content

	var body: some View {
		GeometryReader { proxy in
			content(proxy.safeAreaInsets).ignoresSafeArea(edges: .vertical)
		}
	}
}

extension UIScrollView {
	/// SwiftUI's own bars don't count as safe area in UIKit views
	func setInsets(_ insets: EdgeInsets) {
		let insets = UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0)
		guard contentInset != insets else { return }
		let isAtTop = contentOffset.y <= 1 - contentInset.top
		contentInset = insets
		scrollIndicatorInsets = insets
		if isAtTop, !isTracking { contentOffset.y = -insets.top }
	}
}
