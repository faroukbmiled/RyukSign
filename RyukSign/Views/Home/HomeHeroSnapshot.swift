//
//  HomeHeroSnapshot.swift
//  RyukSign
//
//  Instant Home, first frame: the last hero the user saw is
//  persisted (text + downscaled artwork files) and restored
//  synchronously at view creation, so a cold launch paints the
//  finished hero immediately — artwork, title, meta — instead
//  of a loading shape while catalogs decode and images fetch.
//  The live catalog rebuild replaces it behind the scenes and
//  re-saves the snapshot (prefetching the next batch's artwork
//  into the image pipeline at the same time).
//

import SwiftUI
import Nuke

struct HomeHeroSnapshotItem: Codable, Identifiable, Sendable {
	let id: String
	let name: String
	let subtitle: String
	let meta: String
	/// Remote artwork (screenshot, or icon when no screenshot).
	let artworkURL: String?
	let isIconArtwork: Bool
	/// Local downscaled copy in the snapshot cache directory.
	var artworkFile: String?
	let tintRed: Double
	let tintGreen: Double
	let tintBlue: Double

	var tint: Color { Color(red: tintRed, green: tintGreen, blue: tintBlue) }
}

struct HomeHeroSnapshot {
	var items: [HomeHeroSnapshotItem]
	var page: Int
	/// Decoded artwork by page index (current page + neighbours
	/// at load; the rest decode on demand from the local file).
	var images: [Int: UIImage]
}

enum HomeHeroSnapshotStore {
	private struct Payload: Codable {
		var items: [HomeHeroSnapshotItem]
		var page: Int
	}

	private static var directory: URL {
		let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
			?? URL.temporaryDirectory
		return base.appendingPathComponent("wasm-home-hero", isDirectory: true)
	}

	private static var payloadURL: URL {
		directory.appendingPathComponent("snapshot.json")
	}

	/// Synchronous restore for the first frame: tiny JSON plus
	/// the visible page's (and neighbours') local artwork.
	/// Returns nil when nothing was ever saved (first install).
	private static var _loaded: HomeHeroSnapshot??
	static func load() -> HomeHeroSnapshot? {
		if let cached = _loaded { return cached }
		let result = _loadFromDisk()
		_loaded = result
		return result
	}

	private static func _loadFromDisk() -> HomeHeroSnapshot? {
		guard let data = try? Data(contentsOf: payloadURL),
			  let payload = try? JSONDecoder().decode(Payload.self, from: data),
			  !payload.items.isEmpty
		else { return nil }
		let page = min(max(payload.page, 0), payload.items.count - 1)
		var images: [Int: UIImage] = [:]
		for index in max(0, page - 1)...min(payload.items.count - 1, page + 1) {
			if let file = payload.items[index].artworkFile,
			   let image = UIImage(contentsOfFile: directory.appendingPathComponent(file).path) {
				images[index] = image
			}
		}
		return HomeHeroSnapshot(items: payload.items, page: page, images: images)
	}

	static func image(for item: HomeHeroSnapshotItem) -> UIImage? {
		guard let file = item.artworkFile else { return nil }
		return UIImage(contentsOfFile: directory.appendingPathComponent(file).path)
	}

	/// Persist the visible hero window and prefetch artwork:
	/// local downscaled copies for the snapshot pages (first
	/// frame next launch) plus Nuke pipeline warming for every
	/// URL handed in (visible window + next batch), so swiping
	/// and the following rotation never wait on the network.
	static func save(items: [HomeHeroSnapshotItem], page: Int, prefetchURLs: [URL]) {
		guard !items.isEmpty else { return }
		Task.detached(priority: .utility) {
			let fm = FileManager.default
			try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
			var saved = items
			// Warm the pipeline for everything upcoming.
			for url in prefetchURLs {
				_ = try? await ImagePipeline.shared.image(for: url)
			}
			for index in saved.indices {
				guard let raw = saved[index].artworkURL, let url = URL(string: raw) else { continue }
				// Stable across launches (String.hashValue is not).
				var hash: UInt64 = 5381
				for byte in raw.utf8 { hash = hash &* 33 &+ UInt64(byte) }
				let name = "hero-\(hash).jpg"
				let file = directory.appendingPathComponent(name)
				if fm.fileExists(atPath: file.path) {
					saved[index].artworkFile = name
					continue
				}
				guard let image = try? await ImagePipeline.shared.image(for: url),
					  let data = downscaledJPEG(image, maxWidth: saved[index].isIconArtwork ? 400 : 900)
				else { continue }
				if (try? data.write(to: file, options: .atomic)) != nil {
					saved[index].artworkFile = name
				}
			}
			let payload = Payload(items: saved, page: min(max(page, 0), saved.count - 1))
			if let data = try? JSONEncoder().encode(payload) {
				try? data.write(to: payloadURL, options: .atomic)
			}
			// Prune artwork no longer referenced.
			let keep = Set(saved.compactMap(\.artworkFile)).union(["snapshot.json"])
			if let files = try? fm.contentsOfDirectory(atPath: directory.path) {
				for file in files where !keep.contains(file) {
					try? fm.removeItem(at: directory.appendingPathComponent(file))
				}
			}
		}
	}

	/// Cheap page-only update so a relaunch resumes on the page
	/// the user left, without re-downloading artwork.
	static func savePage(_ page: Int) {
		Task.detached(priority: .utility) {
			guard let data = try? Data(contentsOf: payloadURL),
				  var payload = try? JSONDecoder().decode(Payload.self, from: data),
				  !payload.items.isEmpty
			else { return }
			payload.page = min(max(page, 0), payload.items.count - 1)
			if let encoded = try? JSONEncoder().encode(payload) {
				try? encoded.write(to: payloadURL, options: .atomic)
			}
		}
	}

	private static func downscaledJPEG(_ image: UIImage, maxWidth: CGFloat) -> Data? {
		let width = image.size.width * image.scale
		guard width > 0 else { return nil }
		let scale = min(1, maxWidth / width)
		let size = CGSize(width: image.size.width * scale,
						  height: image.size.height * scale)
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		let rendered = UIGraphicsImageRenderer(size: size, format: format)
			.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
		return rendered.jpegData(compressionQuality: 0.82)
	}
}
