//
//  NBSheetButton.swift
//  NimbleKit
//
//  Created by samara on 8.05.2025.
//

import SwiftUI

public struct NBSheetButton: View {
	public enum NSSheetButtonStyle {
		case prominent
		case standard
	}
	
	@Environment(\.isEnabled) private var isEnabled
	
	private var _title: String
	private var _systemImage: String?
	private var _style: NSSheetButtonStyle
	
	public init(
		title: String,
		systemImage: String? = nil,
		style: NSSheetButtonStyle = .standard
	) {
		self._title = title
		self._systemImage = systemImage
		self._style = style
	}
	
	public var body: some View {
		ZStack {
			if isEnabled {
				Label {
					Text(_title)
				} icon: {
					if let image = _systemImage {
						Image(systemName: image)
					}
				}
				.labelStyle(.titleAndIcon)
			.transition(.scale(scale: 0.85).combined(with: .opacity))
			} else {
				ProgressView()
					.progressViewStyle(.circular)
					.opacity(1)
					.transition(.scale(scale: 0.85).combined(with: .opacity))
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background { adaptiveGlassBackground() }
		.foregroundColor(foregroundColor)
		.opacity(isEnabled ? 1 : 0.35)
		.clipShape(RoundedRectangle(cornerRadius: _cornerRadius, style: .continuous))
		.overlay {
			if _style == .prominent {
				RoundedRectangle(cornerRadius: _cornerRadius, style: .continuous)
					.strokeBorder(Color.nbAction.opacity(0.55), lineWidth: 1.5)
			}
		}
		.contentShape(RoundedRectangle(cornerRadius: _cornerRadius, style: .continuous))
		.fontWeight(.semibold)
		.frame(height: 50)
		.animation(.spring(response: 0.4, dampingFraction: 0.84), value: isEnabled)
	}
	
	@ViewBuilder
	private var content: some View {
		Label {
			Text(_title)
		} icon: {
			if let image = _systemImage {
				Image(systemName: image)
			}
		}
		.labelStyle(.titleAndIcon)
	}

	
	/// White/black glass in both styles (the app-wide button
	/// rule), inverted against the page: black glass +
	/// white text in light mode, white glass + black text
	/// in dark. Prominent is told apart by the monochrome
	/// ring, never an accent fill.
	private var foregroundColor: Color { .nbAction }

	private var _cornerRadius: CGFloat { NBRadius.large }
}

/// Inverted button pair shared by the NimbleKit buttons
/// so they match the app's WasmGlassButton exactly: white
/// ground + black text in dark mode, black ground +
/// white text in light mode.
extension Color {
	static let nbAction = Color(UIColor {
		$0.userInterfaceStyle == .dark ? .black : .white
	})
	static let nbGlassSurface = Color(UIColor {
		$0.userInterfaceStyle == .dark
			? UIColor(white: 1, alpha: 1)
			: UIColor(white: 0.04, alpha: 1)
	})
}

private extension View {
	@ViewBuilder
	func adaptiveGlassBackground() -> some View {
		if #available(iOS 26.0, *) {
			Color.nbGlassSurface.opacity(0.88)
				.glassEffect(.clear.interactive(),
							 in: .rect(cornerRadius: NBRadius.large, style: .continuous))
		} else {
			ZStack {
				RoundedRectangle(cornerRadius: NBRadius.large, style: .continuous)
					.fill(.ultraThinMaterial)
				RoundedRectangle(cornerRadius: NBRadius.large, style: .continuous)
					.fill(Color.nbGlassSurface.opacity(0.88))
			}
		}
	}
}
