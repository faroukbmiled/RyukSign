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

struct TweakTargetingPicker: View {
	@Binding var config: TweakInjectConfig

	private enum Mode { case mainOnly, all, selected }

	private var _mode: Binding<Mode> {
		Binding {
			switch config.targeting {
			case .mainOnly: .mainOnly
			case .all: .all
			case .selected: .selected
			}
		} set: { mode in
			switch mode {
			case .mainOnly: config.targeting = .mainOnly
			case .all: config.targeting = .all
			case .selected: config.targeting = .selected([])
			}
		}
	}

	var body: some View {
		Picker(selection: _mode) {
			Text(.localized("Main Only")).tag(Mode.mainOnly)
			Text(.localized("All Extensions")).tag(Mode.all)
			Text(.localized("Selected")).tag(Mode.selected)
		} label: {
			Label(.localized("Inject Into"), systemImage: "syringe")
		}
		.pickerStyle(.menu)

		if config.targeting != .mainOnly {
			Toggle(isOn: Binding(get: { !config.skipsMainApp }, set: { config.skipsMainApp = !$0 })) {
				Label(.localized("Main App"), systemImage: "app")
			}
		}

		if _mode.wrappedValue == .selected {
			Text(verbatim: .localized("You'll choose the extensions when signing an app."))
				.font(.footnote)
				.foregroundColor(.disabled())
		}
	}
}

// MARK: - Injection config fields (shared by library + sign-time editors)

struct TweakConfigFields: View {
	@Binding var config: TweakInjectConfig
	/// nil in the library
	var appURL: URL? = nil

	var body: some View {
		if let appURL {
			NavigationLink {
				TweakTargetsView(appURL: appURL, config: $config)
			} label: {
				LabeledContent {
					Text(config.targetSummary)
				} label: {
					Label(.localized("Inject Into"), systemImage: "syringe")
				}
			}
		} else {
			TweakTargetingPicker(config: $config)
		}

		Toggle(isOn: $config.useCustom) {
			Label(.localized("Use Custom Settings"), systemImage: "slider.horizontal.3")
		}

		if config.useCustom {
			SigningOptionsView.picker(
				.localized("Injection Path"),
				systemImage: "doc.badge.gearshape",
				selection: Binding(
					get: { config.customPath },
					set: { config.injectPath = $0 }
				),
				values: Options.InjectPath.allCases
			)
			SigningOptionsView.picker(
				.localized("Injection Folder"),
				systemImage: "folder.badge.gearshape",
				selection: Binding(
					get: { config.customFolder },
					set: { config.injectFolder = $0 }
				),
				values: Options.InjectFolder.allCases
			)
		}
	}
}

// MARK: - List (shared by the tab + folder views)

struct TweakList<Content: View>: View {
	@Environment(\.horizontalSizeClass) private var _sizeClass
	@ViewBuilder let content: () -> Content

	var body: some View {
		if _sizeClass == .compact {
			Form(content: content)
		} else {
			NBListAdaptable(content: content)
		}
	}
}

// MARK: - Library tweak row (shared by the tab + folder views)

struct TweakLibraryRow: View {
	@AppStorage(MenuAction.changedKey) private var _changedActions = ""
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
				Label(.localized("Delete"), systemImage: "trash")
			}
			.tint(.red)
			Button(action: onShare) {
				Label(.localized("Share"), systemImage: "square.and.arrow.up")
			}
			.tint(.blue)
		}
		.contextMenu {
			Button(action: onShare) {
				Label(.localized("Share"), systemImage: "square.and.arrow.up")
			}
			Button(action: onExport) {
				Label(.localized("Save to Files"), systemImage: "folder")
			}
			Button(action: onMove) {
				Label(.localized("Move to Folder"), systemImage: "folder")
			}
			if MenuAction.scanTweak.isShown(in: _changedActions) {
				Button {
					Presentation.afterDismiss { EscapeScanPresenter.scan(tweak) }
				} label: {
					Label(MenuAction.scanTweak.title, systemImage: MenuAction.scanTweak.systemImage)
				}
			}
			Divider()
			Button(role: .destructive, action: onDelete) {
				Label(.localized("Delete"), systemImage: "trash")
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
		NBNavigationView(.localized("Move to Folder")) {
			NBList(.localized("Move to Folder")) {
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
						Label(.localized("New Folder"), systemImage: "folder.badge.plus")
					}
				}
			}
			.toolbar { NBToolbarButton(role: .close) }
			.alert(.localized("New Folder"), isPresented: $_showNewFolder) {
				TextField(.localized("Folder Name"), text: $_newFolderName)
				Button(.localized("Cancel"), role: .cancel) {}
				Button(.localized("Create")) {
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

