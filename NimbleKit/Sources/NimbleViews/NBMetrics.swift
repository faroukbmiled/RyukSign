//
//  NBMetrics.swift
//  NimbleKit
//

import SwiftUI

public enum NBRadius {
	public static var large: CGFloat {
		if #available(iOS 26.0, *) { 28 } else { 12 }
	}

	public static let card: CGFloat = 18

	public static let medium: CGFloat = 12
}

public enum NBSpacing {
	public static let row: CGFloat = 14

	public static let cellPadding: CGFloat = 12
}

public extension View {
	func adaptiveCard() -> some View { modifier(_AdaptiveCard()) }
}

private struct _AdaptiveCard: ViewModifier {
	@Environment(\.horizontalSizeClass) private var _sizeClass

	func body(content: Content) -> some View {
		if _sizeClass == .compact {
			content
		} else {
			content
				.padding(NBSpacing.cellPadding)
				.background(Color(.quaternarySystemFill), in: RoundedRectangle(cornerRadius: NBRadius.card, style: .continuous))
		}
	}
}
