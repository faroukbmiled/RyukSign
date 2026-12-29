//
//  FRButton.swift
//  Feather
//
//  Created by samara on 16.04.2025.
//

import SwiftUI

public struct NBButton: View {
	private var _title: String
	private var _icon: String
	private var _style: NBToolbarMenuStyle
	private var _horizontalPadding: CGFloat
	
	public init(
		_ title: String = "",
		systemImage: String = "",
		style: NBToolbarMenuStyle = .icon,
		horizontalPadding: CGFloat = 12
	) {
		self._title = title
		self._icon = systemImage
		self._style = style
		self._horizontalPadding = horizontalPadding
	}
	
	public var body: some View {
		switch _style {
		case .icon:
			Image(systemName: _icon)
				.font(.caption).bold()
				.foregroundStyle(Color.primary)
				.frame(width: 29, height: 29)
				.nbGlass(in: Circle())
			
		case .text:
			Text(_title)
				.font(.footnote).bold()
				.foregroundStyle(Color.primary)
				.padding(.horizontal, _horizontalPadding)
				.frame(height: 29)
				.nbGlass(in: Capsule())
		}
    }
}


/// Clear interactive glass for the small toolbar-style
/// buttons, harmonious with the background — never a
/// solid white/black slab. Real `.clear.interactive()`
/// Liquid Glass on iOS 26; clear ultra-thin material
/// with a whisper of primary wash + hairline edge before
/// that. Icon/text stay adaptive `.primary` (set by the
/// caller above), black in light mode, white in dark.
private extension View {
	func nbGlass<S: InsettableShape>(in shape: S) -> some View {
		modifier(NBGlassModifier(shape: shape))
	}
}

private struct NBGlassModifier<S: InsettableShape>: ViewModifier {
	let shape: S

	func body(content: Content) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26.0, *) {
			content
				.background(Color.primary.opacity(0.08), in: shape)
				.glassEffect(Glass.clear.interactive(), in: shape)
				.overlay(shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.7))
				.contentShape(shape)
		} else { _material(content) }
		#else
		_material(content)
		#endif
	}

	private func _material(_ content: Content) -> some View {
		content
			.background {
				ZStack {
					shape.fill(.ultraThinMaterial)
					shape.fill(Color.primary.opacity(0.08))
				}
			}
			.overlay(shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.7))
			.contentShape(shape)
	}
}
