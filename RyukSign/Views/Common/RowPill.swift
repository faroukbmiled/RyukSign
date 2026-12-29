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
		case .plain: .wasmAction
		case .prominent: .wasmAction
		case .quiet: Color.wasmAction.opacity(0.55)
		}
	}

	var body: some View {
		HStack(spacing: 4) {
			if let systemImage { Image(systemName: systemImage) }
			Text(title)
		}
		.font(.wasm(.headline).bold())
		.lineLimit(1)
		.fixedSize()
		.foregroundStyle(_foreground)
		.padding(.horizontal, 16)
		.frame(minHeight: 38)
		// Clear glass has no tint fill, so prominent (UPDATE) is
		// told apart by the monochrome ring, not a stronger fill.
		.wasmGlassButton(corner: 14, emphasized: style == .prominent)
	}
}
