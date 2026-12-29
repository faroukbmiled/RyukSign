//
//  SectionProminentHeaderWrapper.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import SwiftUI

public struct NBSection<Content, Footer>: View
where 	Content: View,
		Footer: View
{
	private var _headerText: String
	private var _headerTextSecondary: String?
	private var _systemName: String?
	private var _content: Content
	private var _footer: Footer
	
	public init(_ headerText: String,
		 secondary headerTextSecondary: String? = nil,
			systemName: String? = nil,
		 @ViewBuilder content: () -> Content,
		 @ViewBuilder footer: () -> Footer
	) {
		self._headerText = headerText
		self._headerTextSecondary = headerTextSecondary
		self._systemName = systemName
		self._content = content()
		self._footer = footer()
	}
	
	public init(_ headerText: String,
		 secondary headerTextSecondary: String? = nil,
		 systemName: String? = nil,
		 @ViewBuilder content: () -> Content
	) where Footer == EmptyView {
		self._headerText = headerText
		self._headerTextSecondary = headerTextSecondary
		self._systemName = systemName
		self._content = content()
		self._footer = EmptyView()
	}
	
	public var body: some View {
		Section(
			header:
				HStack(alignment: .center, spacing: 4) {
					if let _systemName {
						Image(systemName: _systemName)
							.font(.nbWasm(size: 12))
							.offset(y: -2)
							.accessibilityHidden(true)
					}

					Text(_headerText)
						.fontWeight(.bold)
						.font(.nbWasm(.title2))
						.foregroundStyle(.primary)
						.lineLimit(1)
						.layoutPriority(1)
						
					
                    Spacer()
                    
					if let _headerTextSecondary {
						// Plain secondary text, no grey capsule or
						// glass pill behind it — clean headers.
						// Long secondaries (Library "3 - Ready to
						// install") shrink to one line instead of
						// squeezing the title.
						Text(_headerTextSecondary)
							.font(.nbWasm(.caption))
							.foregroundStyle(.secondary)
							.lineLimit(1)
							.minimumScaleFactor(0.8)
							.contentTransition(.numericText())
					}
				}
				.offset(y: 2)
			,
			footer: _footer
				.font(.nbWasm(.caption))
				.foregroundColor(.secondary)
		) {
			_content
		}
		.headerProminence(.increased)
	}
}
