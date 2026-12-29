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

	var body: some View {
		Text(entry.name)
		ControlGroup {
			Button(String.localized("Share"), systemImage: "square.and.arrow.up") { model.share([entry]) }
			if !entry.isProtected {
				Button(String.localized("Rename"), systemImage: "pencil") { model.rename(entry) }
			}
			if model.canAddFiles {
				Button(String.localized("Duplicate"), systemImage: "plus.square.on.square") { model.duplicate(entry) }
			}
		}

		Section {
			if entry.isPackage {
				Button(String.localized("Import to Library"), systemImage: "square.and.arrow.down") { model.importToLibrary(entry) }
			}
			if entry.isExtractable {
				Button(String.localized("Extract"), systemImage: "arrow.up.bin") { model.extract(entry) }
			}
			if entry.isAppBundle {
				Button(String.localized("Package as IPA"), systemImage: "shippingbox") { model.package(entry) }
			}
			if entry.isTweak {
				Button(String.localized("Add to Tweaks"), systemImage: TabEnum.tweaks.icon) { model.addToTweaks(entry) }
			}
			if entry.isCertificatePart {
				Button(String.localized("Import Certificate"), systemImage: "checkmark.seal") { model.importCertificate(entry) }
			}
		}

		if !entry.isDirectory, !entry.isProtected || FileQuickLook.canPreview(entry.url) {
			Menu {
				if FileQuickLook.canPreview(entry.url) {
					Button(String.localized("Quick Look"), systemImage: "eye") {
						Presentation.afterDismiss { FileQuickLook.present(entry.url) }
					}
				}
				if entry.isPropertyList, !entry.isProtected {
					Button(String.localized("Property List Editor"), systemImage: "list.bullet.rectangle") { model.open(.plist, entry) }
				}
				if entry.isEditableText, !entry.isProtected {
					Button(String.localized("Text Editor"), systemImage: "doc.text") { model.open(.text, entry) }
				}
				if !entry.isProtected {
					Button(String.localized("Hex Editor"), systemImage: "number") { model.open(.hex, entry) }
				}
			} label: {
				Label(String.localized("Open With"), systemImage: "arrow.up.forward.app")
			}
		}

		Section {
			if !entry.isProtected {
				Button(String.localized("Move"), systemImage: "folder") { model.startTransfer([entry], copying: false) }
			}
			Button(String.localized("Copy To"), systemImage: "doc.on.doc") { model.startTransfer([entry], copying: true) }
			if !entry.isExtractable {
				Button(String.localized("Compress"), systemImage: "archivebox") { model.compress([entry]) }
			}
		}

		if !entry.isProtected {
			Button(String.localized("Delete"), systemImage: "trash", role: .destructive) { model.delete([entry]) }
		}
	}
}
