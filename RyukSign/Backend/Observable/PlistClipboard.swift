//
//  PlistClipboard.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

final class PlistClipboard: ObservableObject {
	static let shared = PlistClipboard()

	@Published private(set) var entries: [String: Any] = [:]

	private init() {}

	func set(_ entries: [String: Any]) {
		self.entries = entries
	}
}
