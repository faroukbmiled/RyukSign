//
//  TweakSharedViews.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import CoreData

// MARK: - Targeting picker

// `availableExtensions` is nil at library level, which defers the choice to sign time.
struct TweakTargetingPicker: View {
	@Binding var targeting: ExtensionTargeting
	let availableExtensions: [String]?

	private enum Mode: Int, CaseIterable { case mainOnly, all, selected }

	private var mode: Mode {
		switch targeting {
		case .mainOnly: return .mainOnly
		case .all: return .all
		case .selected: return .selected
		}
	}

	private var selectedNames: [String] {
		if case .selected(let names) = targeting { return names }
		return []
	}

	var body: some View {
		Picker(selection: Binding(
			get: { mode },
			set: { _setMode($0) }
		)) {
			Text(verbatim: .localized("Main Only")).tag(Mode.mainOnly)
			Text(verbatim: .localized("All Extensions")).tag(Mode.all)
			Text(verbatim: .localized("Selected")).tag(Mode.selected)
		} label: {
			Label(String.localized("Inject Into"), systemImage: "syringe")
		}
		.pickerStyle(.menu)

		if mode == .selected {
			if let available = availableExtensions {
				if available.isEmpty {
					Text(verbatim: .localized("This app has no extensions."))
						.font(.wasm(.footnote))
						.foregroundColor(.disabled())
				} else {
					ForEach(available, id: \.self) { name in
						_extensionToggle(name)
					}
				}
			} else {
				Text(verbatim: .localized("You'll choose the extensions when signing an app."))
					.font(.wasm(.footnote))
					.foregroundColor(.disabled())
			}
		}
	}

	@ViewBuilder
	private func _extensionToggle(_ name: String) -> some View {
		let isOn = selectedNames.contains(name)
		Button {
			var set = selectedNames
			if isOn { set.removeAll { $0 == name } } else { set.append(name) }
			targeting = .selected(set)
		} label: {
			HStack {
				Image(systemName: isOn ? "checkmark.square.fill" : "square")
					.foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
				Text(name).foregroundStyle(Color.primary)
				Spacer()
			}
		}
	}

	private func _setMode(_ newMode: Mode) {
		switch newMode {
		case .mainOnly: targeting = .mainOnly
		case .all: targeting = .all
		case .selected: targeting = .selected(selectedNames)
		}
	}
}

// MARK: - Injection config fields (shared by library + sign-time editors)

struct TweakConfigFields: View {
	@Binding var config: TweakInjectConfig
	let availableExtensions: [String]?
	var showTargeting: Bool = true

	var body: some View {
		Toggle(isOn: $config.useCustom) {
			Label(String.localized("Use Custom Settings"), systemImage: "slider.horizontal.3")
		}

		if config.useCustom {
			SigningOptionsView.picker(
				String.localized("Injection Path"),
				systemImage: "doc.badge.gearshape",
				selection: Binding(
					get: { config.customPath },
					set: { config.injectPath = $0 }
				),
				values: Options.InjectPath.allCases
			)
			SigningOptionsView.picker(
				String.localized("Injection Folder"),
				systemImage: "folder.badge.gearshape",
				selection: Binding(
					get: { config.customFolder },
					set: { config.injectFolder = $0 }
				),
				values: Options.InjectFolder.allCases
			)
		}

		if showTargeting {
			TweakTargetingPicker(targeting: $config.targeting, availableExtensions: availableExtensions)
		}
	}
}

// MARK: - List (shared by the tab + folder views)

struct TweakList<Content: View>: View {
	@Environment(\.horizontalSizeClass) private var _sizeClass
	@Environment(\.verticalSizeClass) private var _verticalSizeClass
	@ViewBuilder let content: () -> Content

	var body: some View {
		// Phone landscape joins regular width in the grid;
		// the portrait Form (swipe actions) is unchanged.
		if _sizeClass == .compact && _verticalSizeClass != .compact {
			Form(content: content)
		} else {
			NBListAdaptable(content: content)
		}
	}
}

// MARK: - Library tweak row (shared by the tab + folder views)

struct TweakLibraryRow: View {
	@AppStorage(MenuAction.hiddenKey) private var _hiddenActions = ""
	let tweak: ManagedTweak
	var onShare: () -> Void
	var onExport: () -> Void
	var onMove: () -> Void
	var onDelete: () -> Void

	var body: some View {
		NavigationLink {
			TweakDetailView(tweakId: tweak.id)
		} label: {
			TweakRowLabel(tweak: tweak)
				.adaptiveCard()
		}
		.buttonStyle(.plain)
		.swipeActions(edge: .trailing, allowsFullSwipe: true) {
			Button(role: Confirmation.deleteTweaks.swipeRole(forOne: true), action: onDelete) {
				Label(String.localized("Delete"), systemImage: "trash")
			}
			.tint(.red)
			Button(action: onShare) {
				Label(String.localized("Share"), systemImage: "square.and.arrow.up")
			}
			.tint(.blue)
		}
		.contextMenu {
			Button(action: onShare) {
				Label(String.localized("Share"), systemImage: "square.and.arrow.up")
			}
			Button(action: onExport) {
				Label(String.localized("Save to Files"), systemImage: "folder")
			}
			Button(action: onMove) {
				Label(String.localized("Move to Folder"), systemImage: "folder")
			}
			if let convertible = _convertible {
				Button {
					_convert(convertible)
				} label: {
					Label(
						convertible.component.fileType == .deb
							? String.localized("Convert to Dylib")
							: String.localized("Convert to Deb"),
						systemImage: "arrow.triangle.2.circlepath"
					)
				}
			}
			if MenuAction.scanTweak.isShown(in: _hiddenActions) {
				Button {
					Presentation.afterDismiss { EscapeScanPresenter.scan(tweak) }
				} label: {
					Label(MenuAction.scanTweak.title, systemImage: MenuAction.scanTweak.systemImage)
				}
			}
			Divider()
			Button(role: .destructive, action: onDelete) {
				Label(String.localized("Delete"), systemImage: "trash")
			}
		}
	}
}

extension TweakLibraryRow {
	/// First .deb/.dylib component of the active version, if convertible.
	private var _convertible: (version: TweakVersion, component: TweakComponent)? {
		guard let version = tweak.activeVersion,
		      let component = version.components.first(where: { $0.fileType == .deb || $0.fileType == .dylib })
		else { return nil }
		return (version, component)
	}

	/// Converts deb <-> dylib and saves the result as a new tweak in Saved.
	private func _convert(_ target: (version: TweakVersion, component: TweakComponent)) {
		let tweak = tweak
		let (version, component) = target
		Task.detached(priority: .userInitiated) {
			let manager = TweakManager.shared
			let source = manager.fileURL(forTweak: tweak.id, version: version, component: component)
			let outDir = FileManager.default.uniqueTemporaryDirectory("TweakConvert")
			do {
				try FileManager.default.createDirectoryIfNeeded(at: outDir)
				let files: [URL]
				let label: String
				if component.fileType == .deb {
					let result = try await TweakConverter.dylibs(fromDeb: source, into: outDir)
					files = result.files
					label = result.metadata?.version ?? version.label
				} else {
					let plistComponent = version.components.first {
						$0.fileName.lowercased()
							== component.fileName.replacingOccurrences(of: ".dylib", with: ".plist", options: .caseInsensitive).lowercased()
					}
					let plist = plistComponent.map {
						manager.fileURL(forTweak: tweak.id, version: version, component: $0)
					}
					files = [try TweakConverter.deb(
						fromDylib: source,
						companionPlist: plist,
						name: tweak.name,
						version: version.label,
						into: outDir
					)]
					label = version.label
				}
				await MainActor.run {
					if manager.addTweak(name: tweak.name, fromFiles: files, versionLabel: label) != nil {
						Toast.success(
							String.localized("Converted %@", arguments: tweak.name),
							systemImage: "arrow.triangle.2.circlepath"
						)
					} else {
						Toast.error(String.localized("Couldn't save the converted tweak"), duration: .long)
					}
				}
			} catch {
				await MainActor.run {
					Toast.error(error.localizedDescription, duration: .long)
				}
			}
		}
	}
}

// MARK: - Folder picker (move target)

// `onPick` gets nil for no folder.
struct TweakFolderPickerView: View {
	@Environment(\.dismiss) private var dismiss
	@ObservedObject private var manager = TweakManager.shared

	let currentFolderId: UUID?
	let onPick: (UUID?) -> Void

	@State private var _showNewFolder = false
	@State private var _newFolderName = ""

	var body: some View {
		NBNavigationView(String.localized("Move to Folder")) {
			NBList(String.localized("Move to Folder")) {
				Section {
					_pickRow(title: .localized("Uncategorized"), systemImage: "tray", folderId: nil)
					ForEach(manager.folders) { folder in
						_pickRow(title: folder.name, systemImage: "folder", folderId: folder.id)
					}
				}
				Section {
					Button {
						_newFolderName = ""
						_showNewFolder = true
					} label: {
						Label(String.localized("New Folder"), systemImage: "folder.badge.plus")
					}
				}
			}
			.toolbar { NBToolbarButton(role: .close) }
			.alert(String.localized("New Folder"), isPresented: $_showNewFolder) {
				TextField(String.localized("Folder Name"), text: $_newFolderName)
				Button(String.localized("Cancel"), role: .cancel) {}
				Button(String.localized("Create")) {
					let folder = manager.addFolder(name: _newFolderName)
					onPick(folder.id)
					dismiss()
				}
			}
		}
	}

	@ViewBuilder
	private func _pickRow(title: String, systemImage: String, folderId: UUID?) -> some View {
		Button {
			onPick(folderId)
			dismiss()
		} label: {
			HStack(spacing: 12) {
				Image(systemName: systemImage)
					.foregroundStyle(.tint)
					.frame(width: 26)
				Text(title)
					.foregroundStyle(Color.primary)
				Spacer()
				if folderId == currentFolderId {
					Image(systemName: "checkmark")
						.foregroundStyle(.tint)
				}
			}
		}
	}
}

