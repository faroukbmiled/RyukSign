//
//  AppIconView.swift
//  RyukSign
//
//  Created by samara on 19.06.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View extension: Model
extension AppIconView {
	struct AltIcon: Identifiable {
		var displayName: String
		var author: String
		var key: String?
		var image: UIImage
		var id: String { key ?? displayName }

		init(displayName: String, author: String, key: String? = nil) {
			self.displayName = displayName
			self.author = author
			self.key = key
			self.image = altImage(key)
		}
	}

	static func altImage(_ name: String?) -> UIImage {
		let path = Bundle.main.bundleURL.appendingPathComponent((name ?? "AppIcon60x60") + "@2x.png")
		return UIImage(contentsOfFile: path.path) ?? UIImage()
	}
}

// MARK: - View
struct AppIconView: View {
	@State private var _currentIcon = UIApplication.shared.alternateIconName

	// dont translate
	var sections: [String: [AltIcon]] = [
		"Main": [
			AltIcon(displayName: "RyukIcon", author: "Ryuk", key: nil),
			AltIcon(displayName: "Feather (macOS)", author: "claration", key: "V2Mac"),
			AltIcon(displayName: "Feather v1", author: "claration", key: "V1"),
			AltIcon(displayName: "Feather v1 (macOS)", author: "claration", key: "V1Mac"),
			AltIcon(displayName: "Feather v0", author: "claration", key: "V0"),
			AltIcon(displayName: "Feather Donor", author: "claration", key: "Donor")
		],
		"Wingio": [
			AltIcon(displayName: "Feather", author: "Wingio", key: "Wing"),
		]
	]

	// MARK: Body
	var body: some View {
		NBList(.localized("App Icon")) {
			ForEach(sections.keys.sorted(), id: \.self) { section in
				if let icons = sections[section] {
					NBSection(section) {
						ForEach(icons) { icon in
							_icon(icon: icon)
						}
					}
				}
			}
		}
	}
}

// MARK: - View extension
extension AppIconView {
	@ViewBuilder
	private func _icon(
		icon: AppIconView.AltIcon
	) -> some View {
		Button {
			UIApplication.shared.setAlternateIconName(icon.key) { error in
				DispatchQueue.main.async {
					if let error { Toast.error(error.localizedDescription) }
					_currentIcon = UIApplication.shared.alternateIconName
				}
			}
		} label: {
			HStack(spacing: 18) {
				Image(uiImage: icon.image)
					.appIconStyle()

				NBTitleWithSubtitleView(
					title: icon.displayName,
					subtitle: icon.author,
					linelimit: 0
				)

				if _currentIcon == icon.key {
					Image(systemName: "checkmark").bold()
				}
			}
		}
	}
}
