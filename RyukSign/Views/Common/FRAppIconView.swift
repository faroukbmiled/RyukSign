//
//  FRAppIconView.swift
//  RyukSign
//
//  Created by samara on 18.04.2025.
//

import SwiftUI

enum FRIconAppearance: Int {
	case light = 0
	case dark = 1
}

@MainActor
final class FRIconCache {
	static let shared = FRIconCache()
	private init() {}

	private let cache = NSCache<NSString, UIImage>()

	/// NSCache purges under memory pressure (which a large install triggers), blanking
	/// the icon mid-render. This bounded LRU keeps recent icons resident so they never flash.
	private var _pinned: [NSString: UIImage] = [:]
	private var _pinnedOrder: [NSString] = []
	private let _pinnedLimit = 24

	private func key(url: URL, appearance: FRIconAppearance, tint: String, isTinted: Bool, dynamic: Bool) -> NSString {
		"\(url.path)#\(appearance.rawValue)#\(tint)#\(isTinted)#\(dynamic)" as NSString
	}

	func image(for url: URL, appearance: FRIconAppearance, tint: String, isTinted: Bool, dynamic: Bool) -> UIImage? {
		let k = key(url: url, appearance: appearance, tint: tint, isTinted: isTinted, dynamic: dynamic)
		if let img = cache.object(forKey: k) { return img }
		if let img = _pinned[k] {
			cache.setObject(img, forKey: k) // repopulate tier 1 after a purge
			// Bump recency so a frequently-shown icon isn't evicted as "oldest".
			if let idx = _pinnedOrder.firstIndex(of: k) {
				_pinnedOrder.remove(at: idx)
				_pinnedOrder.append(k)
			}
			return img
		}
		return nil
	}

	func insert(_ image: UIImage, for url: URL, appearance: FRIconAppearance, tint: String, isTinted: Bool, dynamic: Bool) {
		let k = key(url: url, appearance: appearance, tint: tint, isTinted: isTinted, dynamic: dynamic)
		cache.setObject(image, forKey: k)

		if let idx = _pinnedOrder.firstIndex(of: k) {
			_pinnedOrder.remove(at: idx)
		}
		_pinnedOrder.append(k)
		_pinned[k] = image

		if _pinnedOrder.count > _pinnedLimit {
			let evict = _pinnedOrder.removeFirst()
			_pinned[evict] = nil
		}
	}

	func invalidateAll() {
		cache.removeAllObjects()
		_pinned.removeAll()
		_pinnedOrder.removeAll()
	}
}

@MainActor
final class FRAppIconLoader: ObservableObject {
	@Published private(set) var image: UIImage?
	private(set) var bundleURL: URL?
	private var task: Task<Void, Never>?

	func load(bundleURL: URL, appearance: FRIconAppearance, tint: String, isTinted: Bool, dynamic: Bool) {
		task?.cancel()
		if self.bundleURL != bundleURL {
			self.bundleURL = bundleURL
			image = nil
		}

		if let cached = FRIconCache.shared.image(for: bundleURL, appearance: appearance, tint: tint, isTinted: isTinted, dynamic: dynamic) {
			self.image = cached
			return
		}

		task = Task {
			let generated = await Task.detached(priority: .userInitiated) {
				return iconTest(bundleURL)
			}.value

			guard !Task.isCancelled else { return }

			if let generated {
				FRIconCache.shared.insert(generated, for: bundleURL, appearance: appearance, tint: tint, isTinted: isTinted, dynamic: dynamic)
				self.image = generated
			}
		}
	}

	func cancel() {
		task?.cancel()
	}
}

struct FRAppIconView: View {
	private let app: AppInfoPresentable?
	private let size: CGFloat

	@Environment(\.colorScheme) private var colorScheme
	@StateObject private var loader = FRAppIconLoader()

	@AppStorage("Feather.userTintColor") private var selectedColorHex: String = "#848ef9"
	@AppStorage("Feather.shouldTintIcons") private var shouldTintIcons: Bool = false
	@AppStorage("Feather.shouldChangeIconsBasedOffStyle") private var shouldChangeIconsBasedOffStyle: Bool = false

	init(app: AppInfoPresentable? = nil, size: CGFloat = 87) {
		self.app = app
		self.size = size
	}

	private var appearance: FRIconAppearance {
		colorScheme == .dark ? .dark : .light
	}

	/// Resolving the .app inside a Library folder lists that
	/// folder on disk; doing it in body meant 3 directory
	/// listings per visible cell per render while scrolling.
	/// The path is stable per app copy, so resolve once and
	/// cache by uuid + date + icon name.
	private static var _bundleURLCache: [String: URL] = [:]

	private var _bundleURL: URL? {
		guard let app else { return Bundle.main.bundleURL }
		let key = "\(app.uuid ?? "")|\(app.date?.timeIntervalSince1970 ?? 0)|\(app.icon ?? "")"
		if let cached = Self._bundleURLCache[key] { return cached }
		guard let resolved = Storage.shared.getAppDirectory(for: app) else { return nil }
		if Self._bundleURLCache.count > 512 { Self._bundleURLCache.removeAll() }
		Self._bundleURLCache[key] = resolved
		return resolved
	}

	/// A fresh loader has `image == nil` until its async `.task` runs; reading the cache
	/// synchronously here shows an already-cached icon without a placeholder flash.
	private func _cachedImage(_ bundleURL: URL?) -> UIImage? {
		guard let bundleURL else { return nil }
		return FRIconCache.shared.image(
			for: bundleURL,
			appearance: appearance,
			tint: selectedColorHex,
			isTinted: shouldTintIcons,
			dynamic: shouldChangeIconsBasedOffStyle
		)
	}

	var body: some View {
		let bundleURL = _bundleURL
		return Group {
			if let image = _cachedImage(bundleURL) ?? (loader.bundleURL == bundleURL ? loader.image : nil) {
				Image(uiImage: image)
					.appIconStyle(size: size)
			} else {
				Image("App_Unknown")
					.appIconStyle(size: size)
			}
		}
		.task(id: "\(bundleURL?.path ?? "")\(appearance.rawValue)\(selectedColorHex)\(shouldTintIcons)\(shouldChangeIconsBasedOffStyle)") {
			_load(bundleURL)
		}
		.onDisappear {
			loader.cancel()
		}
	}

	private func _load(_ bundleURL: URL?) {
		guard let bundleURL else { return }

		loader.load(
			bundleURL: bundleURL,
			appearance: appearance,
			tint: selectedColorHex,
			isTinted: shouldTintIcons,
			dynamic: shouldChangeIconsBasedOffStyle
		)
	}
}
