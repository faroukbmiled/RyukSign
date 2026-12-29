//
//  HomeHeroSnapshot.swift
//  RyukSign
//
//  Instant Home, first frame: the last hero the user saw is
//  persisted (text + downscaled artwork files) and restored
//  synchronously at view creation, so a cold launch paints the
//  finished hero immediately — artwork, title, description — instead
//  of a loading shape while catalogs decode and images fetch.
//  The live catalog rebuild replaces it behind the scenes and
//  re-saves the snapshot (prefetching the next batch's artwork
//  into the image pipeline at the same time).
//

import SwiftUI
import ImageIO
import Nuke

struct HomeHeroSnapshotItem: Codable, Identifiable, Sendable {
	let id: String
	let name: String
	let subtitle: String
	/// Legacy: hero meta line removed (title + description
	/// only); field kept so old snapshots still decode.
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

	// Application Support, not Caches: iOS purges Caches under
	// storage pressure, which silently turned the next cold
	// launch back into a loading shape. Excluded from backup —
	// every byte here is re-downloadable artwork.
	private static var directory: URL {
		URL.applicationSupportDirectory
			.appendingPathComponent("WasmSign", isDirectory: true)
			.appendingPathComponent("HomeHero", isDirectory: true)
	}

	private static var _legacyDirectory: URL {
		let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
			?? URL.temporaryDirectory
		return base.appendingPathComponent("wasm-home-hero", isDirectory: true)
	}

	/// Decoded snapshot artwork. `image(for:)` is called from
	/// view bodies, so without this every render re-decoded the
	/// JPEG from disk on the main thread while scrolling.
	private static let _decodedCache: NSCache<NSString, UIImage> = {
		let cache = NSCache<NSString, UIImage>()
		cache.countLimit = 24
		cache.totalCostLimit = 48 * 1024 * 1024
		return cache
	}()

	private static let _prepareLock = NSLock()

	private static func _prepareDirectory() {
		_prepareLock.lock()
		defer { _prepareLock.unlock() }
		let fm = FileManager.default
		try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
		var values = URLResourceValues()
		values.isExcludedFromBackup = true
		var dir = directory
		try? dir.setResourceValues(values)
		// One-time migration from the old Caches location.
		guard let legacy = try? fm.contentsOfDirectory(
			at: _legacyDirectory, includingPropertiesForKeys: nil
		) else { return }
		for file in legacy {
			let destination = directory.appendingPathComponent(file.lastPathComponent)
			if fm.fileExists(atPath: destination.path) {
				try? fm.removeItem(at: file)
			} else {
				try? fm.moveItem(at: file, to: destination)
			}
		}
		try? fm.removeItem(at: _legacyDirectory)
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
		_prepareDirectory()
		guard let data = try? Data(contentsOf: payloadURL),
			  let payload = try? JSONDecoder().decode(Payload.self, from: data),
			  !payload.items.isEmpty
		else { return nil }
		let page = min(max(payload.page, 0), payload.items.count - 1)
		var images: [Int: UIImage] = [:]
		for index in max(0, page - 1)...min(payload.items.count - 1, page + 1) {
			if let image = image(for: payload.items[index]) {
				images[index] = image
			}
		}
		return HomeHeroSnapshot(items: payload.items, page: page, images: images)
	}

	static func image(for item: HomeHeroSnapshotItem) -> UIImage? {
		guard let file = item.artworkFile else { return nil }
		let url = directory.appendingPathComponent(file)
		let stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
			.contentModificationDate?.timeIntervalSince1970 ?? 0
		let key = "\(file)|\(stamp)" as NSString
		if let cached = _decodedCache.object(forKey: key) { return cached }
		// Downsample during decode (ImageIO thumbnail) instead of
		// decoding the full JPEG and scaling it on every draw.
		// The hero is ~390pt wide at @3x, so artwork is kept
		// at 1170px — the old 780px cap upscaled 1.5x on the
		// first frame and read as pixelated.
		guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
			  let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
				kCGImageSourceCreateThumbnailFromImageAlways: true,
				kCGImageSourceThumbnailMaxPixelSize: 1170,
				kCGImageSourceCreateThumbnailWithTransform: true
			  ] as CFDictionary)
		else { return nil }
		let image = UIImage(cgImage: cgImage)
		_decodedCache.setObject(
			image, forKey: key,
			cost: cgImage.width * cgImage.height * 4
		)
		return image
	}

	/// Persist the visible hero window and prefetch artwork:
	/// local downscaled copies for the snapshot pages (first
	/// frame next launch) plus Nuke pipeline warming for every
	/// URL handed in (visible window + next batch), so swiping
	/// and the following rotation never wait on the network.
	static func save(items: [HomeHeroSnapshotItem], page: Int,
					 prefetchURLs: [URL], iconStyle: Bool = false) {
		guard !items.isEmpty else { return }
		Task.detached(priority: .utility) {
			let fm = FileManager.default
			_prepareDirectory()
			var saved = items
			// Warm the pipeline for everything upcoming, a few at
			// a time (sequential warming of ~20 hero images took
			// longer than the rotation it was preparing for).
			// The request must match the hero view's exactly —
			// artwork resize(width: 1170), icon tile 560 — or
			// the prefetch caches a variant the view never
			// asks for and the swipe still waits on the
			// network. Visible window first at normal
			// priority, next batch low.
			var seen = Set<String>()
			// Hero picture AND its ambient-background twin
			// (160): the background blends continuously with
			// the swipe, so the neighbour's tiny variant must
			// already be cached or it pops in mid-blend.
			let heroWidth: CGFloat = iconStyle ? 560 : 1170
			let requests: [ImageRequest] = prefetchURLs.enumerated().flatMap { index, url -> [ImageRequest] in
				guard seen.insert(url.absoluteString).inserted else { return [] }
				return [
					ImageRequest(
						url: url,
						processors: [.resize(width: heroWidth)],
						priority: index < items.count ? .normal : .low
					),
					ImageRequest(
						url: url,
						processors: [.resize(width: 160)],
						priority: .low
					),
				]
			}
			for start in stride(from: 0, to: requests.count, by: 4) {
				let chunk = Array(requests[start..<min(start + 4, requests.count)])
				await withTaskGroup(of: Void.self) { group in
					for request in chunk {
						group.addTask {
							_ = try? await ImagePipeline.shared.image(for: request)
						}
					}
				}
			}
			// Local downscaled copies for the snapshot pages,
			// encoded a few at a time; the pipeline hits above
			// make these memory/disk reads, not downloads.
			for start in stride(from: 0, to: saved.count, by: 3) {
				let end = min(start + 3, saved.count)
				let written: [(Int, String)] = await withTaskGroup(
					of: (Int, String)?.self
				) { group in
					for index in start..<end {
						let item = saved[index]
						group.addTask {
							guard let raw = item.artworkURL,
								  let url = URL(string: raw) else { return nil }
							// Stable across launches (String.hashValue is not).
							var hash: UInt64 = 5381
							for byte in raw.utf8 { hash = hash &* 33 &+ UInt64(byte) }
							// v4: artwork copies are 1170px now; the
							// new name forces a re-save instead of
							// keeping the old 780px file forever
							// (existence check just below). Old
							// files are pruned as unreferenced.
							let name = item.isIconArtwork ? "hero-icon4-\(hash).jpg" : "hero4-\(hash).jpg"
							let file = directory.appendingPathComponent(name)
							if fm.fileExists(atPath: file.path) {
								return (index, name)
							}
							// Artwork fills the hero at @3x (1170px);
							// an icon is only a 140pt tile (560px).
							let width: CGFloat = item.isIconArtwork ? 560 : 1170
							let request = ImageRequest(
								url: url,
								processors: [.resize(width: width)]
							)
							guard let image = try? await ImagePipeline.shared.image(for: request),
								  let data = downscaledJPEG(image, maxWidth: width),
								  (try? data.write(to: file, options: .atomic)) != nil
							else { return nil }
							return (index, name)
						}
					}
					var out: [(Int, String)] = []
					for await hit in group { if let hit { out.append(hit) } }
					return out
				}
				for (index, name) in written {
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
		return rendered.jpegData(compressionQuality: 0.9)
	}
}
