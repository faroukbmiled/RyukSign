//
//  FRIconCellView.swift
//  NimbleKit
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import UIKit
import NukeUI
import NimbleViews

// MARK: - View
struct FRIconCellView: View {
	var title: String
	var subtitle: String
	var iconUrl: URL?
	var size: CGFloat = 54
	var isCircle: Bool = false
	
	// MARK: Body
	var body: some View {
		HStack(spacing: NBSpacing.row) {
			if let iconURL = iconUrl, iconURL.isFileURL,
			   let bundled = UIImage(contentsOfFile: iconURL.path) {
				// Bundled artwork (Arcade Games): load the
				// local file directly, never the network.
				Image(uiImage: bundled)
					.appIconStyle(size: size, isCircle: isCircle)
			} else if let iconURL = iconUrl {
				LazyImage(url: iconURL) { state in
					if let image = state.image {
						image.appIconStyle(size: size, isCircle: isCircle)
					} else {
						standardIcon
					}
				}
				// Decode at display size: row icons were decoding
				// full 512/1024px artwork for a 54pt slot, which is
				// the classic scroll hitch + memory purge on iPhone 12.
				.processors([.resize(width: size * 3)])
			} else {
				standardIcon
			}
			
			NBTitleWithSubtitleView(
				title: title,
				subtitle: subtitle,
				linelimit: 0
			)
		}
	}
	
	var standardIcon: some View {
		Image("App_Unknown")
			.appIconStyle(size: size, isCircle: isCircle)
	}
}
