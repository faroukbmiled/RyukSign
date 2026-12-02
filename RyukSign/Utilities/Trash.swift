//
//  Trash.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

struct Trash {
	private static var _root: URL {
		URL.applicationSupportDirectory.appendingPathComponent("Trash", isDirectory: true)
	}

	private let _bucket: URL
	private let _items: [(original: URL, trashed: URL)]

	// Same container volume as Documents, so moving in and out is a rename.
	init(_ urls: [URL]) {
		let fm = FileManager.default
		let bucket = Self._root.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try? fm.createDirectory(at: bucket, withIntermediateDirectories: true)

		_bucket = bucket
		_items = urls.enumerated().compactMap { index, url in
			let trashed = bucket.appendingPathComponent("\(index)")
			guard (try? fm.moveItem(at: url, to: trashed)) != nil else { return nil }
			return (url, trashed)
		}
	}

	func restore() {
		let fm = FileManager.default
		let moved = _items.map { item in
			try? fm.createDirectory(at: item.original.deletingLastPathComponent(), withIntermediateDirectories: true)
			return (try? fm.moveItem(at: item.trashed, to: item.original)) != nil
		}
		// Anything left behind is purged at next launch instead of lost now.
		if !moved.contains(false) { empty() }
	}

	func empty() {
		let bucket = _bucket
		DispatchQueue.global(qos: .utility).async {
			try? FileManager.default.removeItem(at: bucket)
		}
	}

	static func purge() {
		let root = _root
		DispatchQueue.global(qos: .utility).async {
			try? FileManager.default.removeItem(at: root)
		}
	}
}
