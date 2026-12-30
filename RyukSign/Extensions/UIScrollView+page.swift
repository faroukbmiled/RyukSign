//
//  UIScrollView+page.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit

extension UIScrollView {
	/// The tab bar only shrinks for a list its page knows, SwiftUI doesn't find UIKit ones
	func connectToPage(isCovered: Bool = false) {
		guard window != nil else { return }
		let page = sequence(first: self as UIResponder, next: \.next).lazy
			.compactMap { $0 as? UIViewController }
			.first { $0.parent is UINavigationController }
		page?.setContentScrollView(isCovered ? nil : self, for: .bottom)
	}
}
