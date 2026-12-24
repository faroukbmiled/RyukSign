//
//  RecordIcons.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit

/// Icons kept next to a history, so rows still have one after the app is gone from the library
struct RecordIcons {
	let directory: URL
	let queue: DispatchQueue

	func url(for id: String) -> URL { directory.appendingPathComponent("\(id).png") }

	func save(from bundle: URL, for id: String, then update: @escaping () -> Void) {
		let destination = url(for: id)
		queue.async {
			guard let icon = iconTest(bundle) else { return }
			let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).image { _ in
				icon.draw(in: CGRect(x: 0, y: 0, width: 120, height: 120))
			}
			try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
			try? image.pngData()?.write(to: destination, options: .atomic)
			DispatchQueue.main.async(execute: update)
		}
	}

	func remove(_ ids: [String]) {
		let files = ids.map(url(for:))
		queue.async { files.forEach { try? FileManager.default.removeItem(at: $0) } }
	}

	func removeAll() {
		queue.async { try? FileManager.default.removeItem(at: directory) }
	}
}
