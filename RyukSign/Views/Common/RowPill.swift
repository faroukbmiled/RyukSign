//
//  RowPill.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct RowPill: View {
	enum Style {
		case plain, prominent, quiet
	}

	let title: String
	var systemImage: String?
	var style = Style.plain

	private var _foreground: Color {
		switch style {
		case .plain: .accentColor
		case .prominent: .white
		case .quiet: .secondary
		}
	}

	private var _background: Color {
		switch style {
		case .plain, .quiet: Color(.quaternarySystemFill)
		case .prominent: .accentColor
		}
	}

	var body: some View {
		HStack(spacing: 4) {
			if let systemImage { Image(systemName: systemImage) }
			Text(title)
		}
		.font(.headline.bold())
		.lineLimit(1)
		.fixedSize()
		.foregroundStyle(_foreground)
		.padding(.horizontal, 14)
		.padding(.vertical, 6)
		.background(_background, in: Capsule())
		.contentShape(Capsule())
	}
}
