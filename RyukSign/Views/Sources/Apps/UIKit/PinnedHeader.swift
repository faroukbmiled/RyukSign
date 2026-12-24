//
//  PinnedHeader.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit

/// Section titles stay bare until they stick to the top, then get a see through stripe
enum PinnedHeader {
	static func background(isPinned: Bool) -> UIBackgroundConfiguration {
		var background = UIBackgroundConfiguration.clear()
		if isPinned { background.visualEffect = UIBlurEffect(style: .systemChromeMaterial) }
		return background
	}
}
