//
//  SigningAppAlternativeIconView.swift
//  RyukSign
//
//  Created by samara on 18.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningAlternativeIconView: View {
	@Environment(\.dismiss) var dismiss

	@State private var _icons: [AppIconVariant]?
	@State private var _library: [LibraryApp]?
	@State private var _isLoadingLibrary = false
	@State private var _query = ""

	var app: AppInfoPresentable
	@Binding var appIcon: UIImage?
	let isModifing: Bool

	// MARK: Body
	var body: some View {
		NBList(.localized("Alternative Icons"), displayMode: .inline, type: .list) {
			Section {
				if let icons = _icons {
					if icons.isEmpty {
						Text(.localized("No Icons Found."))
							.font(.footnote)
							.foregroundColor(.disabled())
					} else {
						ForEach(icons.filter { $0.name.matches(search: _query) }) { icon in
							Button {
								_pick(icon)
							} label: {
								HStack(spacing: 12) {
									Image(uiImage: icon.thumbnail).appIconStyle(size: 32)
									Text(icon.name)
										.font(.headline)
										.foregroundColor(.primary)
								}
								.padding(.vertical, 4)
							}
							.disabled(!isModifing)
						}
					}
				}
			}

			if isModifing {
				NBSection(.localized("Library")) {
					if let library = _library {
						ForEach(library.filter { $0.name.matches(search: _query) }) { other in
							_AppIconStrip(app: other, onPick: _pick)
						}
						if library.isEmpty {
							Text(.localized("No Icons Found."))
								.font(.footnote)
								.foregroundColor(.disabled())
						}
					} else if _isLoadingLibrary {
						ProgressView()
							.frame(maxWidth: .infinity)
					} else {
						Button(.localized("Show Icons from Other Apps"), systemImage: "square.grid.2x2") {
							_loadLibrary()
						}
					}
				}
			}
		}
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic))
		.task {
			let url = Storage.shared.getAppDirectory(for: app)
			_icons = await Task.detached(priority: .userInitiated) { url.map(AppIconVariant.load(from:)) ?? [] }.value
		}
		.toolbar {
			if isModifing {
				NBToolbarButton(role: .close)
			}
		}
	}

	private func _pick(_ icon: AppIconVariant) {
		appIcon = (icon.fullImage() ?? icon.thumbnail).resizeToSquare()
		dismiss()
	}

	private func _loadLibrary() {
		_isLoadingLibrary = true
		var seen: Set<String> = [app.identifier ?? ""]
		let apps = Storage.shared.getAllApps()
			.filter { !AppOffload.shared.contains($0) && seen.insert($0.identifier ?? $0.uuid ?? "").inserted }
			.sorted { ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending }
			.compactMap { app in Storage.shared.getAppDirectory(for: app).map { LibraryApp(name: app.name ?? .localized("Unknown"), directory: $0) } }

		Task {
			_library = await Task.detached(priority: .userInitiated) {
				apps.filter { AppIconVariant.hasIcons(in: $0.directory) }
			}.value
			_isLoadingLibrary = false
		}
	}
}

private struct LibraryApp: Identifiable {
	let name: String
	let directory: URL
	var id: String { directory.path }
}

// MARK: - Strip
private struct _AppIconStrip: View {
	let app: LibraryApp
	let onPick: (AppIconVariant) -> Void

	@State private var _icons: [AppIconVariant]?

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(app.name)
				.font(.subheadline.weight(.semibold))

			ScrollView(.horizontal, showsIndicators: false) {
				HStack(alignment: .top, spacing: 14) {
					if let icons = _icons {
						ForEach(icons) { icon in
							Button {
								onPick(icon)
							} label: {
								VStack(spacing: 4) {
									Image(uiImage: icon.thumbnail).appIconStyle(size: 52)
									Text(icon.name)
										.font(.caption2)
										.foregroundStyle(.secondary)
										.lineLimit(1)
								}
								.frame(width: 64)
							}
							.buttonStyle(.plain)
						}
					} else {
						RoundedRectangle(cornerRadius: Image.appIconCornerRadius(52), style: .continuous)
							.fill(Color(.tertiarySystemFill))
							.frame(width: 52, height: 52)
					}
				}
			}
		}
		.padding(.vertical, 4)
		.task {
			let directory = app.directory
			_icons = await Task.detached(priority: .utility) { AppIconVariant.load(from: directory) }.value
		}
	}
}

// MARK: - Loading
struct AppIconVariant: Identifiable {
	let name: String
	let thumbnail: UIImage
	private let _names: [String]
	private let _directory: URL
	private let _isDark: Bool

	var id: [String] { [name] + _names }

	func fullImage() -> UIImage? {
		Self._image(_names, in: IconCatalog(appURL: _directory), directory: _directory, isDark: _isDark)
	}

	static func hasIcons(in appDirectory: URL) -> Bool {
		!_entries(appDirectory).isEmpty
	}

	static func load(from appDirectory: URL) -> [AppIconVariant] {
		let catalog = IconCatalog(appURL: appDirectory)
		return _entries(appDirectory).flatMap { entry -> [AppIconVariant] in
			autoreleasepool {
				let light = _image(entry.names, in: catalog, directory: appDirectory, isDark: false).flatMap(_thumbnail)
				guard let light else { return [] }

				var variants = [AppIconVariant(name: entry.name, thumbnail: light, _names: entry.names, _directory: appDirectory, _isDark: false)]
				if
					let dark = _image(entry.names, in: catalog, directory: appDirectory, isDark: true).flatMap(_thumbnail),
					dark.pngData() != light.pngData()
				{
					let name = "\(entry.name) (\(String.localized("Dark")))"
					variants.append(AppIconVariant(name: name, thumbnail: dark, _names: entry.names, _directory: appDirectory, _isDark: true))
				}
				return variants
			}
		}
	}

	private static func _entries(_ appDirectory: URL) -> [(name: String, names: [String])] {
		guard let info = NSDictionary(contentsOf: appDirectory.appendingPathComponent("Info.plist")) as? [String: Any] else { return [] }

		let icons = (info["CFBundleIcons"] as? [String: Any]) ?? (info["CFBundleIcons~ipad"] as? [String: Any]) ?? [:]
		var entries: [(String, [String: Any])] = []
		if let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] {
			entries.append((.localized("Default"), primary))
		}
		let alternates = (icons["CFBundleAlternateIcons"] as? [String: [String: Any]]) ?? [:]
		entries += alternates.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { ($0.key, $0.value) }

		return entries.compactMap { name, details in
			let files = (details["CFBundleIconFiles"] as? [String]) ?? []
			let names = [details["CFBundleIconName"] as? String].compactMap { $0 } + files.reversed()
			return names.isEmpty ? nil : (name, names)
		}
	}

	private static func _thumbnail(_ image: UIImage) -> UIImage? {
		image.preparingThumbnail(of: CGSize(width: 120, height: 120))
	}

	private static func _image(_ names: [String], in catalog: IconCatalog?, directory: URL, isDark: Bool) -> UIImage? {
		for name in names {
			if let image = catalog?.iconNamed(name, dark: isDark) { return image }
		}
		guard !isDark else { return nil }

		for name in names {
			for suffix in ["", "@3x.png", "@2x.png", ".png", "60x60@3x.png", "60x60@2x.png"] {
				if let image = UIImage(contentsOfFile: directory.appendingPathComponent(name + suffix).path) { return image }
			}
		}
		return nil
	}
}
