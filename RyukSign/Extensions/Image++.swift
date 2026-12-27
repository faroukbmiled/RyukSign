//
//  Image+appIconStyle.swift
//  RyukSign
//
//  Created by samara on 11.04.2025.
//

import SwiftUI
import UIKit

extension Image {
	static var currentAppIcon: Image {
		Image(uiImage: Bundle.main.iconFileName.flatMap(UIImage.init(named:)) ?? AppIconView.altImage(UIApplication.shared.alternateIconName))
	}

	static func appIconCornerRadius(_ size: CGFloat) -> CGFloat {
		if #available(iOS 26.0, *) {
			return size * 0.2677
		}
		return size * 0.2337
	}

	/// Applies a standard icon style with firmware-aware corner radius
	func appIconStyle(
		size: CGFloat = 56,
		lineWidth: CGFloat = 1,
		isCircle: Bool = false,
		background: Color = .clear
	) -> some View {
		let radius = isCircle ? (size / 2) : Self.appIconCornerRadius(size)

		return self.resizable()
			.scaledToFit()
			.frame(width: size, height: size)
			.background(
				RoundedRectangle(cornerRadius: radius, style: .continuous)
					.fill(background)
			)
			.overlay {
				RoundedRectangle(cornerRadius: radius, style: .continuous)
					.strokeBorder(Color.primary.opacity(0.15), lineWidth: lineWidth)
			}
			.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
	}
}

