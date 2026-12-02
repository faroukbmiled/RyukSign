//
//  FilesCompressionView.swift
//  RyukSign
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import Zip
import NimbleViews

// MARK: - View
struct FilesCompressionView: View {
	@AppStorage(ArchiveHandler.compressionKey) private var _compressionLevel: Int = ZipCompression.DefaultCompression.rawValue
	@AppStorage("Feather.useShareSheetForArchiving") private var _useShareSheet: Bool = false
	@AppStorage(ArchiveBackend.storageKey) private var _backend: Int = ArchiveBackend.zip.rawValue
	@AppStorage("RyukSign.useLastExportLocation") private var _useLastExportLocation: Bool = false

	// MARK: Body
    var body: some View {
		NBList(.localized("Files & Compression")) {
			Section {
				Picker(.localized("Compression Level"), systemImage: "archivebox", selection: $_compressionLevel) {
					ForEach(ZipCompression.allCases, id: \.rawValue) { level in
						Text(level.label).tag(level.rawValue)
					}
				}
				.settingsAnchor(.localized("Compression Level"))
				Picker(.localized("Compression Engine"), systemImage: "shippingbox", selection: $_backend) {
					ForEach(ArchiveBackend.allCases, id: \.rawValue) { backend in
						Text(backend.label).tag(backend.rawValue)
					}
				}
				.settingsAnchor(.localized("Compression Engine"))
			} footer: {
				Text(.localized("The engine used to pack signed apps into IPAs. ZIPFoundation can be a more reliable fallback if Zip fails."))
			}

			Section {
				Toggle(.localized("Show Sheet when Exporting"), systemImage: "square.and.arrow.up", isOn: $_useShareSheet)
					.settingsAnchor(.localized("Show Sheet when Exporting"))
			} footer: {
				Text(.localized("Toggling show sheet will present a share sheet after exporting to your files."))
			}

			Section {
				Toggle(.localized("Remember Last Export Location"), systemImage: "clock.arrow.circlepath", isOn: $_useLastExportLocation)
					.settingsAnchor(.localized("Remember Last Export Location"))
			} footer: {
				Text(.localized("Reopen the Save to Files picker at the last folder you used instead of always starting at the RyukSign documents folder."))
			}

			Section {
				NavigationLink(destination: ImportFoldersView()) {
					Label(.localized("Import Folders"), systemImage: "folder")
				}
				.settingsAnchor(.localized("Import Folders"))
			} footer: {
				Text(.localized("Choose which folder each kind of import opens in."))
			}
		}
    }
}
