//
//  AssetCatalogView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import NimbleExtensions

struct AssetCatalogView: View {
	let url: URL

	@State private var _loader: AssetLoader?
	@State private var _names: [String]?
	@State private var _query = ""

	private var _shown: [String] {
		(_names ?? []).filter { $0.matches(search: _query) }
	}

	// MARK: Body
	var body: some View {
		NavigationStack {
			ScrollView {
				LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12, alignment: .top)], spacing: 16) {
					ForEach(_shown, id: \.self) { name in
						if let _loader { AssetCell(name: name, loader: _loader) }
					}
				}
				.padding()
			}
			.overlay {
				if _names == nil {
					ProgressView()
				} else if _names?.isEmpty == true {
					NBContentUnavailable(.localized("No Images"), systemImage: "photo.on.rectangle", description: "")
				}
			}
			.noResults(_names?.isEmpty == false && _shown.isEmpty)
			.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .always))
			.navigationTitle(url.lastPathComponent)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
		.task {
			let loader = AssetLoader(url)
			_loader = loader
			_names = await loader.names()
		}
	}
}

private actor AssetLoader {
	private let _catalog: IconCatalog?

	init(_ url: URL) { _catalog = IconCatalog(catalogURL: url) }

	func names() -> [String] { _catalog?.imageNames ?? [] }
	func image(_ name: String) -> UIImage? { _catalog?.imageNamed(name) }
}

private struct AssetCell: View {
	let name: String
	let loader: AssetLoader

	@State private var _image: UIImage?

	var body: some View {
		Button(action: _open) {
			VStack(spacing: 6) {
				Group {
					if let _image {
						Image(uiImage: _image).resizable().scaledToFit()
					} else {
						Image(systemName: "photo").foregroundStyle(.tertiary)
					}
				}
				.frame(maxWidth: .infinity)
				.frame(height: 72)
				.padding(12)
				.background(Color(.systemGray3), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

				Text(name)
					.font(.caption)
					.foregroundStyle(.secondary)
					.lineLimit(2)
					.multilineTextAlignment(.center)
			}
		}
		.buttonStyle(.plain)
		.disabled(_image == nil)
		.task { _image = await loader.image(name) }
	}

	private func _open() {
		let directory = FileManager.default.uniqueTemporaryDirectory("Asset")
		let file = directory.appendingPathComponent((name as NSString).lastPathComponent).appendingPathExtension("png")
		do {
			try FileManager.default.createDirectoryIfNeeded(at: directory)
			try _image?.pngData()?.write(to: file)
			FileQuickLook.present(file)
		} catch {
			Toast.error(error.localizedDescription)
		}
	}
}
