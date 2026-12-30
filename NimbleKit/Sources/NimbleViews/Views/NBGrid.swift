//
//  NBGrid.swift
//  NimbleKit
//
//  Created by samara on 10.05.2025.
//

import SwiftUI

public struct NBGrid<Content>: View where Content: View {
	@Environment(\.verticalSizeClass) private var verticalSizeClass
	private var _content: Content

	private var _adaptiveColumns: [GridItem] {
		// 340 in portrait/regular (unchanged); phone
		// landscape is ~844pt wide, so 300 keeps two
		// comfortable columns instead of one wide row.
		[GridItem(.adaptive(minimum: verticalSizeClass == .compact ? 300 : 340), spacing: 16)]
	}
	
	public init(@ViewBuilder content: () -> Content) {
		self._content = content()
	}
	
	public var body: some View {
		ScrollView {
			LazyVGrid(columns: _adaptiveColumns, spacing: 16) {
				_content
			}.padding(.horizontal)
		}
	}
}
