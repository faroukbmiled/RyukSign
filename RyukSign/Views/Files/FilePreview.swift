//
//  FilePreview.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import QuickLook
import QuickLookThumbnailing
import UniformTypeIdentifiers
import NimbleExtensions

final class FileQuickLook: QLPreviewController, QLPreviewControllerDataSource {
	private let _url: URL

	init(url: URL) {
		_url = url
		super.init(nibName: nil, bundle: nil)
		dataSource = self
	}

	required init?(coder: NSCoder) { nil }

	func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

	func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
		_url as NSURL
	}

	static func canPreview(_ url: URL) -> Bool {
		guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
		return [.image, .movie, .audio, .pdf, .text, .html, .spreadsheet, .presentation].contains { type.conforms(to: $0) }
	}

	static func present(_ url: URL) {
		UIApplication.topViewController()?.present(FileQuickLook(url: url), animated: true)
	}
}

struct FileThumbnail: View {
	let entry: StorageEntry
	var size: CGFloat = 30

	@State private var _image: UIImage?
	@State private var _app: AppInfoPresentable?

	private var _isVisual: Bool {
		guard !entry.isDirectory, let type = UTType(filenameExtension: entry.fileExtension) else { return false }
		return type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .pdf)
	}

	var body: some View {
		Group {
			if let _app {
				FRAppIconView(app: _app, size: size)
			} else if let _image {
				Image(uiImage: _image)
					.resizable()
					.scaledToFill()
					.frame(width: size, height: size)
					.clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
			} else {
				Image(systemName: entry.symbolName)
					.font(.system(size: size * 0.66))
					.foregroundStyle(.tint)
			}
		}
		.frame(width: size, height: size)
		.task(id: entry.id) {
			if let uuid = entry.appUuid {
				_app = Storage.shared.app(withUuid: uuid)
				return
			}
			guard _isVisual else { return }
			let request = QLThumbnailGenerator.Request(
				fileAt: entry.url,
				size: CGSize(width: size * 2, height: size * 2),
				scale: UIScreen.main.scale,
				representationTypes: .thumbnail
			)
			_image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).uiImage
		}
	}
}
