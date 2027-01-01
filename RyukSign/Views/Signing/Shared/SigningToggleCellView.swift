//
//  DylibToggleView.swift
//  RyukSign
//
//  Created by samara on 20.04.2025.
//


import SwiftUI
import UIKit

struct SigningToggleCellView: View {
	let title: String
	@Binding var options: Options?
	let arrayKeyPath: WritableKeyPath<Options, [String]>
	/// When set and the file still exists, the row offers Send to Tweak Manager / Share.
	var fileURL: URL? = nil

	@ObservedObject private var _manager = OptionsManager.shared

	private var _fileName: String? {
		title.split(separator: "/").map(String.init).first { ["dylib", "framework", "appex"].contains(($0 as NSString).pathExtension) }
	}

	var body: some View {
		Toggle(title, isOn: Binding(
			get: {
				guard let options = options else { return false }
				return !options[keyPath: arrayKeyPath].contains(title) && !(_fileName.map(options.alwaysRemove.matches) ?? false)
			},
			set: { isOn in
				if isOn {
					_removeItem()
				} else {
					_addItem()
				}
			}
		))
		.contextMenu {
			if let name = _fileName {
				Toggle(.localized("Always Remove"), systemImage: "minus.circle", isOn: _alwaysRemoved(name))
			}
			if _exportableURL != nil { _exportActions }
		}
		.swipeActions(edge: .trailing) {
			if _exportableURL != nil { _exportActions }
		}
	}

	private var _exportableURL: URL? {
		guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
		return fileURL
	}

	@ViewBuilder
	private var _exportActions: some View {
		Button {
			guard let fileURL = _exportableURL else { return }
			TweakManager.shared.addTweak(name: fileURL.lastPathComponent, from: fileURL)
			Toast.info(.localized("Added to Tweak Manager"))
		} label: {
			Label(.localized("Send to Tweak Manager"), systemImage: TabEnum.tweaks.icon)
		}
		Button {
			guard let fileURL = _exportableURL, let shareURL = FileExporter.shareableURL(for: fileURL) else { return }
			UIActivityViewController.show(activityItems: [shareURL])
		} label: {
			Label(.localized("Share"), systemImage: "square.and.arrow.up")
		}
	}

	private func _alwaysRemoved(_ name: String) -> Binding<Bool> {
		Binding(
			get: { _manager.options.alwaysRemove.contains(name) },
			set: { isRemoved in
				_manager.options.alwaysRemove.removeAll { $0 == name }
				options?.alwaysRemove.removeAll { $0 == name }
				if isRemoved {
					_manager.options.alwaysRemove.append(name)
					options?.alwaysRemove.append(name)
				}
				_manager.saveOptions()
			}
		)
	}

	private func _removeItem() {
		guard var opts = options else { return }
		opts[keyPath: arrayKeyPath].removeAll { $0 == title }
		if let name = _fileName { opts.alwaysRemove.removeAll { [$0].matches(fileName: name) } }
		options = opts
	}
	
	private func _addItem() {
		guard var opts = options else { return }
		if !opts[keyPath: arrayKeyPath].contains(title) {
			opts[keyPath: arrayKeyPath].append(title)
		}
		options = opts
	}
}
