//
//  RecordIcons.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit

/// Decoded local images by path. `UIImage(contentsOfFile:)`
/// bypasses the system image cache, so rows that called it
/// in `body` re-read and re-decoded the same icon file on
/// every render and every scroll pass. NSCache evicts under
/// memory pressure on its own; writers invalidate their path.
enum LocalImageCache {
	private static let _cache: NSCache<NSString, UIImage> = {
		let cache = NSCache<NSString, UIImage>()
		cache.countLimit = 240
		cache.totalCostLimit = 24 * 1024 * 1024
		return cache
	}()

	static func image(atPath path: String) -> UIImage? {
		if let cached = _cache.object(forKey: path as NSString) { return cached }
		guard let image = UIImage(contentsOfFile: path) else { return nil }
		let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
		_cache.setObject(image, forKey: path as NSString, cost: cost)
		return image
	}

	static func invalidate(atPath path: String) {
		_cache.removeObject(forKey: path as NSString)
	}

	static func removeAll() {
		_cache.removeAllObjects()
	}
}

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
			LocalImageCache.invalidate(atPath: destination.path)
			DispatchQueue.main.async(execute: update)
		}
	}

	func remove(_ ids: [String]) {
		let files = ids.map(url(for:))
		files.forEach { LocalImageCache.invalidate(atPath: $0.path) }
		queue.async { files.forEach { try? FileManager.default.removeItem(at: $0) } }
	}

	func removeAll() {
		LocalImageCache.removeAll()
		queue.async { try? FileManager.default.removeItem(at: directory) }
	}
}
