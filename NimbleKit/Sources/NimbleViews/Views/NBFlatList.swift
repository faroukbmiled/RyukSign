//
//  NBFlatList.swift
//  NimbleKit
//
//  Created by Ryuk
//

import SwiftUI

// Grouped unless asked, because plain pins section headers over the rows
public struct NBFlatList<Content: View>: View {
	private let _selection: Binding<Set<String>>?
	private let _pinsHeaders: Bool
	private let _content: Content

	public init(selection: Binding<Set<String>>? = nil, pinsHeaders: Bool = false, @ViewBuilder content: () -> Content) {
		_selection = selection
		_pinsHeaders = pinsHeaders
		_content = content()
	}

	public var body: some View {
		List(selection: _selection) {
			_content
				.listRowBackground(Color.clear)
				.listSectionSeparator(.hidden)
				.textCase(nil)
		}
		.modifier(NBFlatListStyle(isPlain: _pinsHeaders))
		.scrollContentBackground(.hidden)
	}
}

private struct NBFlatListStyle: ViewModifier {
	let isPlain: Bool

	func body(content: Content) -> some View {
		if isPlain { content.listStyle(.plain) } else { content.listStyle(.grouped) }
	}
}
