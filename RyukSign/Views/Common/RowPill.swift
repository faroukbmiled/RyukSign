//
//  RowPill.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct RowPill: View {
	enum Style {
		case plain, prominent, quiet, update
	}

	let title: String
	var systemImage: String?
	var style = Style.plain

	private var _foreground: Color {
		switch style {
		case .plain, .prominent: .primary
		case .quiet: Color.primary.opacity(0.55)
		case .update: .white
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
		// Plain/prominent/quiet: clear interactive glass
		// harmonious with the background, adaptive primary
		// ink (prominent adds the monochrome ring). UPDATE
		// stays green glass with white ink, everywhere.
		.wasmGlassButton(corner: 14,
						 emphasized: style == .prominent,
						 tone: style == .update ? .updateGreen : .adaptive)
	}
}
