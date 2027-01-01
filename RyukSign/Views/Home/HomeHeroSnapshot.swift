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
	/// Icon the colour field is derived from (v2). Persisted
	/// so the first frame can paint the exact field without
	/// waiting for the live catalog entry.
	var iconURL: String? = nil
	/// Spatial icon palette (v2): 4 RGB triples (top-leading,
	/// top-trailing, centre, bottom) + saturation = 13 values.
	/// First frame paints the finished gradient immediately —
	/// no slate placeholder, no icon fetch, no re-extraction.
	var palette: [Double]? = nil
	/// Arcade Games hero page: its poster fills the
	/// whole hero in Card and Full Screen; nil in
	/// older payloads.
	var isArcadeGame: Bool? = nil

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
		/// nil/1 = legacy payload; 2 adds iconURL + palette.
		var version: Int? = 2
		var items: [HomeHeroSnapshotItem]
		var page: Int
	}

	// Application Support, not Caches: iOS purges Caches under
	// storage pressure, which silently turned the next cold
	// launch back into a loading shape. Excluded from backup —
	// every byte here is re-downloadable artwork.
	static var directory: URL {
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
		cache.countLimit = 12
		// 48MB: one hero poster decoded at poster
		// resolution (2560px) costs ~15MB alone; a
		// smaller limit evicted it (and its neighbours)
		// on every insert.
		cache.totalCostLimit = 48 * 1024 * 1024
		return cache
	}()

	private static let _prepareLock = NSLock()
	private static var _prepared = false
	/// Guards _loaded + save/page generations (save runs
	/// detached, load/page run on the main thread).
	private static let _stateLock = NSLock()
	private static var _saveGeneration = 0
	private static var _pageGeneration = 0

	private static func _prepareDirectory() {
		_prepareLock.lock()
		defer { _prepareLock.unlock() }
		// Once per launch: directory creation + legacy
		// migration used to run (with a directory listing)
		// on every load, save and page change.
		guard !_prepared else { return }
		_prepared = true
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
		_stateLock.lock()
		if let cached = _loaded {
			_stateLock.unlock()
			return cached
		}
		_stateLock.unlock()
		let result = _loadFromDisk()
		_stateLock.lock()
		_loaded = result
		_stateLock.unlock()
		return result
	}

	private static func _loadFromDisk() -> HomeHeroSnapshot? {
		_prepareDirectory()
		guard let data = try? Data(contentsOf: payloadURL, options: .mappedIfSafe),
			  !data.isEmpty
		else { return nil }
		guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
			  (payload.version ?? 1) <= 2,
			  !payload.items.isEmpty
		else {
			// Corrupt / future payload: drop it so the next
			// save starts clean instead of failing every launch.
			try? FileManager.default.removeItem(at: payloadURL)
			return nil
		}
		let items = Array(payload.items.prefix(10))
		let page = min(max(payload.page, 0), items.count - 1)
		// Only the visible page decodes synchronously for the
		// first frame (neighbours used to add two more full
		// hero JPEG decodes to cold start). The rest prewarm
		// into the decoded cache behind the paint.
		var images: [Int: UIImage] = [:]
		if let image = image(for: items[page]) {
			images[page] = image
		}
		let rest = items.enumerated().filter { $0.offset != page }.map(\.element)
		if !rest.isEmpty {
			Task.detached(priority: .utility) {
				for item in rest { _ = image(for: item) }
			}
		}
		return HomeHeroSnapshot(items: items, page: page, images: images)
	}

	/// Clear Cache: hero snapshot + artwork + palettes go
	/// with the catalogs, so a cleared Home never resurrects
	/// a stale first frame.
	static func clear() {
		_stateLock.lock()
		_loaded = .some(nil)
		_saveGeneration += 1
		_pageGeneration += 1
		_stateLock.unlock()
		_decodedCache.removeAllObjects()
		HeroPaletteDiskCache.clear()
		Task.detached(priority: .utility) {
			try? FileManager.default.removeItem(at: directory)
			_prepareLock.lock()
			_prepared = false
			_prepareLock.unlock()
		}
	}

	static func image(for item: HomeHeroSnapshotItem) -> UIImage? {
		guard let file = item.artworkFile else { return nil }
		let url = directory.appendingPathComponent(file)
		// File names are content hashes (immutable), so the
		// name alone is the cache key — no filesystem stat on
		// every view-body call.
		let key = file as NSString
		if let cached = _decodedCache.object(forKey: key) { return cached }
		// Downsample during decode (ImageIO thumbnail) instead of
		// decoding the full JPEG and scaling it on every draw.
		// EVERY hero poster (game or app, Card or Full
		// Screen) decodes at poster resolution: the old
		// flat 1170px max-dimension cap shrank a portrait
		// screenshot to ~540x1170 and the restored first
		// frame upscaled it over a 1500px-tall hero —
		// visibly pixelated until the live card landed.
		// Only an icon tile (140pt) decodes smaller.
		let maxPixelSize = item.isIconArtwork ? 1170 : 2560
		guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
			  let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
				kCGImageSourceCreateThumbnailFromImageAlways: true,
				kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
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

	/// Persist the visible hero window and prefetch artwork.
	/// The text payload (names, palettes, artwork references
	/// already on disk) is written FIRST, before any network
	/// prefetch: the old order wrote the snapshot only after
	/// every prefetch finished, so a slow network left the
	/// previous launch's hero as the next first frame.
	/// Rebuild bursts coalesce (latest window wins).
	static func save(items: [HomeHeroSnapshotItem], page: Int,
					 prefetchURLs: [URL], iconStyle: Bool = false) {
		guard !items.isEmpty else { return }
		_stateLock.lock()
		_saveGeneration += 1
		let generation = _saveGeneration
		_stateLock.unlock()
		Task.detached(priority: .utility) {
			// Coalesce rebuild bursts during launch.
			try? await Task.sleep(nanoseconds: 250_000_000)
			guard _isCurrentSave(generation) else { return }
			let fm = FileManager.default
			_prepareDirectory()
			var saved = Array(items.prefix(10))
			// Reuse artwork files / palettes from the previous
			// snapshot for the same apps, so the immediate
			// payload below is already a finished first frame.
			if let previous = _diskPayload() {
				let byID = Dictionary(previous.items.map { ($0.id, $0) },
									  uniquingKeysWith: { first, _ in first })
				for index in saved.indices {
					guard let old = byID[saved[index].id] else { continue }
					// Reuse only current-generation files:
					// an older downscaled copy (hero4 /
					// hero-arcade6) must never be served
					// again as the sharp first frame.
					if saved[index].artworkFile == nil,
					   let file = old.artworkFile,
					   file.hasPrefix(saved[index].isIconArtwork
							? "hero-icon" : "hero-poster7-"),
					   fm.fileExists(atPath: directory.appendingPathComponent(file).path) {
						saved[index].artworkFile = file
					}
					if saved[index].palette == nil {
						saved[index].palette = old.palette
							?? saved[index].iconURL.flatMap(HeroPaletteDiskCache.components(for:))
					}
				}
			}
			for index in saved.indices where saved[index].palette == nil {
				saved[index].palette = saved[index].iconURL
					.flatMap(HeroPaletteDiskCache.components(for:))
			}
			_writePayload(saved, page: page)
			// Warm the pipeline for the visible window + next
			// batch, a few at a time. The request must match
			// the hero view's exactly, per page: every poster
			// (game or app, Card or Full Screen) 2560, icon
			// tile 560. (The old 1200px artwork prefetch
			// never warmed the poster's real request, so its
			// page decoded cold mid-swipe — and upscaled in
			// landscape Full Screen.)
			let widthByURL: [String: CGFloat] = Dictionary(
				saved.compactMap { item -> (String, CGFloat)? in
					guard let raw = item.artworkURL else { return nil }
					if !item.isIconArtwork,
					   item.isArcadeGame == true || !iconStyle {
						return (raw, 2560)
					}
					return (raw, 560)
				},
				uniquingKeysWith: { first, _ in first })
			var seen = Set<String>()
			let requests: [ImageRequest] = prefetchURLs.compactMap { url in
				guard seen.insert(url.absoluteString).inserted else { return nil }
				let width = widthByURL[url.absoluteString]
					?? (iconStyle ? 560 : 2560)
				return ImageRequest(url: url,
									processors: [.resize(width: width)],
									priority: .low)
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
			guard _isCurrentSave(generation) else { return }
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
							let name = item.isIconArtwork ? "hero-icon4-\(hash).jpg" : "hero-poster7-\(hash).jpg"
							let file = directory.appendingPathComponent(name)
							if fm.fileExists(atPath: file.path) {
								return (index, name)
							}
							// Every poster keeps a poster-
							// resolution local copy (2560px,
							// matching the live decode) so the
							// restored first frame is sharp at
							// @3x in Card and Full Screen,
							// never an upscaled downscale; an
							// icon is only a 140pt tile (560px).
							// Filename bumped (hero-poster7) so
							// no older copy is ever reused.
							let width: CGFloat = item.isIconArtwork ? 560 : 2560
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
			guard _isCurrentSave(generation) else { return }
			_writePayload(saved, page: page)
			// Prune artwork no longer referenced (palettes stay).
			let keep = Set(saved.compactMap(\.artworkFile))
				.union(["snapshot.json", HeroPaletteDiskCache.fileName])
			if let files = try? fm.contentsOfDirectory(atPath: directory.path) {
				for file in files where !keep.contains(file) {
					try? fm.removeItem(at: directory.appendingPathComponent(file))
				}
			}
		}
	}

	private static func _isCurrentSave(_ generation: Int) -> Bool {
		_stateLock.lock()
		defer { _stateLock.unlock() }
		return generation == _saveGeneration
	}

	private static func _diskPayload() -> Payload? {
		guard let data = try? Data(contentsOf: payloadURL, options: .mappedIfSafe)
		else { return nil }
		return try? JSONDecoder().decode(Payload.self, from: data)
	}

	private static func _writePayload(_ items: [HomeHeroSnapshotItem], page: Int) {
		guard !items.isEmpty else { return }
		let clamped = min(max(page, 0), items.count - 1)
		let payload = Payload(version: 2, items: items, page: clamped)
		if let data = try? JSONEncoder().encode(payload) {
			try? data.write(to: payloadURL, options: .atomic)
		}
		_stateLock.lock()
		if var current = _loaded ?? nil {
			current.items = items
			current.page = clamped
			_loaded = current
		}
		_stateLock.unlock()
	}

	/// Cheap page-only update so a relaunch resumes on the page
	/// the user left. Debounced and served from the in-memory
	/// snapshot — swiping/auto-advance used to read + decode +
	/// rewrite the whole payload on every page change.
	static func savePage(_ page: Int) {
		_stateLock.lock()
		_pageGeneration += 1
		let generation = _pageGeneration
		if var current = _loaded ?? nil, !current.items.isEmpty {
			current.page = min(max(page, 0), current.items.count - 1)
			_loaded = current
		}
		_stateLock.unlock()
		Task.detached(priority: .utility) {
			try? await Task.sleep(nanoseconds: 600_000_000)
			_stateLock.lock()
			let current = generation == _pageGeneration
			let snapshot = _loaded ?? nil
			_stateLock.unlock()
			guard current else { return }
			_prepareDirectory()
			if let snapshot, !snapshot.items.isEmpty {
				_writePayload(snapshot.items, page: page)
			} else if var payload = _diskPayload(), !payload.items.isEmpty {
				payload.version = 2
				payload.page = min(max(page, 0), payload.items.count - 1)
				if let encoded = try? JSONEncoder().encode(payload) {
					try? encoded.write(to: payloadURL, options: .atomic)
				}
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
		return rendered.jpegData(compressionQuality: 0.95)
	}
}

/// Persisted hero icon palettes (13 doubles per icon URL),
/// so a cold launch paints the exact colour field on the
/// first frame instead of slate-then-crossfade while the
/// icon re-downloads/re-extracts. One small JSON beside the
/// hero snapshot; loaded once, written debounced, capped.
enum HeroPaletteDiskCache {
	static let fileName = "palettes.json"
	private static let _limit = 240
	private static let _lock = NSLock()
	private static var _loaded = false
	private static var _values: [String: [Double]] = [:]
	private static var _order: [String] = []
	private static var _generation = 0

	private static var _url: URL {
		HomeHeroSnapshotStore.directory.appendingPathComponent(fileName)
	}

	static func components(for url: String) -> [Double]? {
		_lock.lock()
		defer { _lock.unlock() }
		_loadLocked()
		guard let value = _values[url], value.count == 13 else { return nil }
		return value
	}

	static func store(_ components: [Double], for url: String) {
		guard components.count == 13, !url.isEmpty else { return }
		_lock.lock()
		_loadLocked()
		if _values[url] == components {
			_lock.unlock()
			return
		}
		if _values[url] == nil { _order.append(url) }
		_values[url] = components
		while _order.count > _limit {
			_values.removeValue(forKey: _order.removeFirst())
		}
		_generation += 1
		let generation = _generation
		let snapshot = _values
		_lock.unlock()
		Task.detached(priority: .utility) {
			try? await Task.sleep(nanoseconds: 800_000_000)
			_lock.lock()
			let current = generation == _generation
			_lock.unlock()
			guard current,
				  let data = try? JSONEncoder().encode(snapshot)
			else { return }
			try? FileManager.default.createDirectory(
				at: HomeHeroSnapshotStore.directory,
				withIntermediateDirectories: true)
			try? data.write(to: _url, options: .atomic)
		}
	}

	static func clear() {
		_lock.lock()
		_values = [:]
		_order = []
		_loaded = true
		_generation += 1
		_lock.unlock()
		Task.detached(priority: .utility) {
			try? FileManager.default.removeItem(at: _url)
		}
	}

	private static func _loadLocked() {
		guard !_loaded else { return }
		_loaded = true
		guard let data = try? Data(contentsOf: _url, options: .mappedIfSafe),
			  let decoded = try? JSONDecoder().decode([String: [Double]].self, from: data)
		else { return }
		_values = decoded.filter { $0.value.count == 13 }
		_order = Array(_values.keys)
	}
}
