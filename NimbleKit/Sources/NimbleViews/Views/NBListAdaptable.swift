//
//  NBListAdaptable.swift
//  NimbleKit
//
//  Created by samara on 7.05.2025.
//

import SwiftUI

public struct NBListAdaptable<Content>: View where Content: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@Environment(\.verticalSizeClass) private var verticalSizeClass
	
	private var _content: Content
	
	public init(@ViewBuilder content: () -> Content) {
		self._content = content()
	}
	
	public var body: some View {
		// Phone landscape (compact height) grids like regular
		// width instead of one stretched full-width row per
		// item: Library/Sources/Tweaks get two-plus columns.
		// Portrait phones keep the flat list untouched.
		if horizontalSizeClass == .compact && verticalSizeClass != .compact {
			NBFlatList {
				_content
			}
		} else {
			NBGrid {
				_content
			}
		}
	}
}
