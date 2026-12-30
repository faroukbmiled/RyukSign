//
//  FileActions.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct FileActions: View {
	let entry: StorageEntry
	let model: FilesModel

	private var _shareButton: some View {
		Button(.localized("Share"), systemImage: "square.and.arrow.up") { model.share([entry]) }
	}

	var body: some View {
		let canDuplicate = StorageManager.canHoldFiles(entry.url.deletingLastPathComponent())

		Text(entry.name)
		if entry.isProtected, !canDuplicate {
			_shareButton
		} else {
			ControlGroup {
				_shareButton
				if !entry.isProtected {
					Button(.localized("Rename"), systemImage: "pencil") { model.rename(entry) }
				}
				if canDuplicate {
					Button(.localized("Duplicate"), systemImage: "plus.square.on.square") { model.duplicate(entry) }
				}
			}
		}

		if !entry.folders.isEmpty {
			Button(.localized("Show in Folder"), systemImage: "folder") { model.reveal(entry) }
		}

		Section {
			if entry.isPackage {
				Button(.localized("Import to Library"), systemImage: "square.and.arrow.down") { model.importToLibrary(entry) }
			}
			if entry.isExtractable {
				Button(.localized("Extract"), systemImage: "arrow.up.bin") { model.extract(entry) }
			}
			if entry.isAppBundle {
				Button(.localized("Package as IPA"), systemImage: "shippingbox") { model.package(entry) }
			}
			if entry.isTweak {
				Button(.localized("Add to Tweaks"), systemImage: TabEnum.tweaks.icon) { model.addToTweaks(entry) }
				Button(.localized("File Info & Dependencies"), systemImage: "info.circle") { model.open(.info, entry) }
			}
			if entry.isAssetCatalog {
				Button(.localized("Show Images"), systemImage: "photo.on.rectangle") { model.open(.assets, entry) }
			}
			if entry.isCertificatePart {
				Button(.localized("Import Certificate"), systemImage: "checkmark.seal") { model.importCertificate(entry) }
			}
		}

		if !entry.isDirectory, !entry.isProtected || FileQuickLook.canPreview(entry.url) {
			Menu {
				if FileQuickLook.canPreview(entry.url) {
					Button(.localized("Quick Look"), systemImage: "eye") {
						Presentation.afterDismiss { FileQuickLook.present(entry.url) }
					}
				}
				if entry.isPropertyList, !entry.isProtected {
					Button(.localized("Property List Editor"), systemImage: "list.bullet.rectangle") { model.open(.plist, entry) }
				}
				if entry.isEditableText, !entry.isProtected {
					Button(.localized("Text Editor"), systemImage: "doc.text") { model.open(.text, entry) }
				}
				if !entry.isProtected {
					Button(.localized("Hex Editor"), systemImage: "number") { model.open(.hex, entry) }
				}
			} label: {
				Label(.localized("Open With"), systemImage: "arrow.up.forward.app")
			}
		}

		Section {
			if !entry.isProtected {
				Button(.localized("Move"), systemImage: "folder") { model.startTransfer([entry], copying: false) }
			}
			Button(.localized("Copy To"), systemImage: "doc.on.doc") { model.startTransfer([entry], copying: true) }
			if !entry.isExtractable {
				Button(.localized("Compress"), systemImage: "archivebox") { model.compress([entry]) }
			}
		}

		if !entry.isProtected {
			Button(.localized("Delete"), systemImage: "trash", role: .destructive) { model.delete([entry]) }
		}
	}
}
