//
//  SigningOptionsSharedView.swift
//  RyukSign
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningOptionsView: View {
	@Binding var options: Options
	var temporaryOptions: Options?

	@AppStorage(AutoSignManager.enabledKey) private var _autoSign: Bool = false
	
	// MARK: Body
	var body: some View {
		if (temporaryOptions == nil) {
			NBSection(.localized("Protection")) {
				Self.picker(
					.localized("PPQ Protection"),
					systemImage: "shield",
					selection: $options.ppqProtection,
					values: Options.PPQProtection.allCases
				)
			} footer: {
				Text(.localized("Feather appends a random string to the app's bundle identifier. Ryuk also rewrites the identifier (ryuk prefix, keyword replacement) before appending it. Both help prevent your Apple ID from being flagged by Apple, so only disable this when using a signing service."))
			}
		}

		NBSection(.localized("Entitlements")) {
			_toggle(
				.localized("Merge Entitlements"),
				systemImage: "doc.badge.plus",
				isOn: $options.mergeEntitlements,
				temporaryValue: temporaryOptions?.mergeEntitlements
			)
			.disabled(options.appEntitlementsFile != nil)

			_toggle(
				.localized("Keychain Isolation"),
				systemImage: "key",
				isOn: $options.keychainIsolation,
				temporaryValue: temporaryOptions?.keychainIsolation
			)
		} footer: {
			Text(verbatim: _entitlementsFooter)
		}

		NBSection(.localized("Sandbox Escape")) {
			_toggle(
				.localized("Block Sandbox Escape"),
				systemImage: "lock.shield",
				isOn: $options.blockSandboxEscape,
				temporaryValue: temporaryOptions?.blockSandboxEscape
			)

			_toggle(
				.localized("Remove App Groups"),
				systemImage: "square.stack.3d.up.slash",
				isOn: $options.removeAppGroups,
				temporaryValue: temporaryOptions?.removeAppGroups
			)

			_toggle(
				.localized("Scan Before Signing"),
				systemImage: "magnifyingglass",
				isOn: $options.escapeScan,
				temporaryValue: temporaryOptions?.escapeScan
			)

			if temporaryOptions == nil {
				NavigationLink(destination: EscapeScanSettingsView()) {
					Label(.localized("Escape Scan"), systemImage: "checkmark.shield")
				}
			}
		} footer: {
			VStack(alignment: .leading, spacing: 6) {
				Text(.localized("Protects against the bad_query, worse_query, hotd0g and Terminus exploits. The guard keeps App Groups working but turns off Add to Siri, and an app built to get around it still can. Removing App Groups fully blocks worse_query, but breaks widgets and extensions that share data."))
				Text(.localized("Scan Before Signing checks every binary for code these exploits use, including code built to get around the guard."))
			}
		}

		NBSection(.localized("General")) {
			Self.picker(
				.localized("Appearance"),
				systemImage: "paintpalette",
				selection: $options.appAppearance,
				values: Options.AppAppearance.allCases
			)
			
			Self.picker(
				.localized("Minimum Requirement"),
				systemImage: "ruler",
				selection: $options.minimumAppRequirement,
				values: Options.MinimumAppRequirement.allCases
			)
		}
		
		Section {
			Self.picker(
				.localized("Signing Type"),
				systemImage: "signature",
				selection: $options.signingOption,
				values: Options.SigningOption.allCases
			)
		}
		
		if (temporaryOptions == nil) {
			NBSection(.localized("Tweaks")) {
				Self.picker(
					.localized("Injection Path"),
					systemImage: "doc.badge.gearshape",
					selection: $options.injectPath,
					values: Options.InjectPath.allCases
				)

				Self.picker(
					.localized("Injection Folder"),
					systemImage: "folder.badge.gearshape",
					selection: $options.injectFolder,
					values: Options.InjectFolder.allCases
				)

				_toggle(
					.localized("Inject into Extensions"),
					systemImage: "syringe",
					isOn: $options.injectIntoExtensions,
					temporaryValue: temporaryOptions?.injectIntoExtensions
				)

				_toggle(
					.localized("Replace Existing Tweaks"),
					systemImage: "arrow.triangle.2.circlepath",
					isOn: $options.replaceExistingTweaks,
					temporaryValue: temporaryOptions?.replaceExistingTweaks
				)
			} footer: {
				Text(.localized("Replace Existing Tweaks swaps a dylib from an earlier sign for the new one with the same name, instead of adding a numbered copy. Leave it off if the app ships its own library with that name."))
			}
		}

		NBSection(.localized("App Features")) {
			_toggle(
				.localized("File Sharing"),
				systemImage: "folder.badge.person.crop",
				isOn: $options.fileSharing,
				temporaryValue: temporaryOptions?.fileSharing
			)
			
			_toggle(
				.localized("iTunes File Sharing"),
				systemImage: "music.note.list",
				isOn: $options.itunesFileSharing,
				temporaryValue: temporaryOptions?.itunesFileSharing
			)
			
			_toggle(
				.localized("Pro Motion"),
				systemImage: "speedometer",
				isOn: $options.proMotion,
				temporaryValue: temporaryOptions?.proMotion
			)
			
			_toggle(
				.localized("Game Mode"),
				systemImage: "gamecontroller",
				isOn: $options.gameMode,
				temporaryValue: temporaryOptions?.gameMode
			)
			
			_toggle(
				.localized("iPad Fullscreen"),
				systemImage: "ipad.landscape",
				isOn: $options.ipadFullscreen,
				temporaryValue: temporaryOptions?.ipadFullscreen
			)

			_toggle(
				.localized("Fix File Picker"),
				systemImage: "doc.viewfinder",
				isOn: $options.fixFilePicker,
				temporaryValue: temporaryOptions?.fixFilePicker
			)
		} footer: {
			Text(.localized("Injects a small fix for apps whose file picker does nothing when you choose a file. Picked files are copied into the app's own folder first, so it can read them without the sandbox permissions it's missing."))
		}
		
		NBSection(.localized("Removal")) {
			if temporaryOptions == nil {
				NavigationLink(destination: AlwaysRemoveView(names: $options.alwaysRemove)) {
					Label {
						HStack(spacing: 8) {
							Text(.localized("Always Remove"))
							NewTag(setting: "alwaysRemove")
						}
					} icon: {
						Image(systemName: "minus.circle")
					}
				}
				.badge(options.alwaysRemove.count)
				.settingsAnchor(.localized("Always Remove"))
			}

			_toggle(
				.localized("Remove URL Scheme"),
				systemImage: "ellipsis.curlybraces",
				isOn: $options.removeURLScheme,
				temporaryValue: temporaryOptions?.removeURLScheme
			)
			
			_toggle(
				.localized("Remove Extensions"),
				systemImage: "puzzlepiece.extension",
				isOn: $options.removeExtensions,
				temporaryValue: temporaryOptions?.removeExtensions,
				newTag: "removeExtensions"
			)

			_toggle(
				.localized("Remove Provisioning"),
				systemImage: "doc.badge.gearshape",
				isOn: $options.removeProvisioning,
				temporaryValue: temporaryOptions?.removeProvisioning
			)
		} footer: {
			Text(.localized("Extensions are widgets, share sheets, rich notifications and Watch apps.") + "\n\n" + .localized("Removing the provisioning file will exclude the mobileprovision file from being embedded inside of the application when signing, to help prevent any detection."))
		}
		
		Section {
			_toggle(
				.localized("Force Localize"),
				systemImage: "character.bubble",
				isOn: $options.changeLanguageFilesForCustomDisplayName,
				temporaryValue: temporaryOptions?.changeLanguageFilesForCustomDisplayName
			)
		} footer: {
			Text(.localized("By default, localized titles for the app won't be changed, however this option overrides it."))
		}
		
		if (temporaryOptions == nil) {
			NBSection(.localized("Pre Signing")) {
				_toggle(
					.localized("Auto Sign"),
					systemImage: "wand.and.rays",
					isOn: $_autoSign
				)
			} footer: {
				VStack(alignment: .leading, spacing: 6) {
					Text(.localized("Signs every downloaded or imported app the moment it lands, using these options and your selected certificate, then removes the unsigned copy. Install After Signing applies here too."))

					if _autoSign, !AutoSignManager.canSign {
						Text(.localized("No certificate is selected. Import one in Settings, otherwise auto sign will fail."))
							.foregroundStyle(.orange)
					}
				}
			}
		}

		NBSection(.localized("Post Signing")) {
			_toggle(
				.localized("Install After Signing"),
				systemImage: "arrow.down.circle",
				isOn: $options.post_installAppAfterSigned,
				temporaryValue: temporaryOptions?.post_installAppAfterSigned
			)

			if temporaryOptions == nil {
				NavigationLink(destination: AutoCleanupView()) {
					Label(.localized("Automatic Cleanup"), systemImage: "sparkles")
				}
			} else {
				_toggle(
					.localized("Delete After Signing"),
					systemImage: "trash",
					isOn: $options.post_deleteAppAfterSigned,
					temporaryValue: temporaryOptions?.post_deleteAppAfterSigned
				)
			}
		}
		
		NBSection(.localized("Experiments")) {
			_toggle(
				.localized("Replace Substrate with ElleKit"),
				systemImage: "pencil",
				isOn: $options.experiment_replaceSubstrateWithEllekit,
				temporaryValue: temporaryOptions?.experiment_replaceSubstrateWithEllekit
			)
			
			_toggle(
				.localized("Disable Liquid Glass"),
				systemImage: "18.circle",
				isOn: $options.experiment_disableLiquidGlass,
				temporaryValue: temporaryOptions?.experiment_disableLiquidGlass
			).disabled(options.experiment_supportLiquidGlass)
			
			_toggle(
				.localized("Enable Liquid Glass"),
				systemImage: "26.circle",
				isOn: $options.experiment_supportLiquidGlass,
				temporaryValue: temporaryOptions?.experiment_supportLiquidGlass
			).disabled(options.experiment_disableLiquidGlass)

			_toggle(
				.localized("Enable iPhone Duo Support"),
				systemImage: "rectangle.split.2x1",
				isOn: $options.experiment_supportIPhoneDuo,
				temporaryValue: temporaryOptions?.experiment_supportIPhoneDuo
			)
		} footer: {
			VStack(alignment: .leading, spacing: 6) {
				Text(.localized("This option force converts apps to try to use the new liquid glass redesign iOS 26 introduced, this may not work for all applications due to differing frameworks."))
				Text(.localized("iPhone Duo Support marks apps as built for iOS 27.1 so the unfolded iPhone Duo shows them full screen instead of in a phone-sized column. It also turns on Liquid Glass unless Disable Liquid Glass is on."))
			}
		}
	}
	
	@ViewBuilder
	static func picker<SelectionValue: Hashable, T: Hashable & LocalizedDescribable>(
		_ title: String,
		systemImage: String,
		selection: Binding<SelectionValue>,
		values: [T]
	) -> some View {
		Picker(selection: selection) {
			ForEach(values, id: \.self) { value in
				Text(value.localizedDescription)
			}
		} label: {
			Label(title, systemImage: systemImage)
		}
		.settingsAnchor(title)
	}
	
	@ViewBuilder
	private var _entitlementsFooter: String {
		var lines = [
			String.localized("Merge Entitlements keeps the app's own keychain groups and fills your profile's wildcards with its bundle identifier."),
			.localized("Keychain Isolation gives each app its own keychain group so sideloaded apps can't read each other's entries.")
		]
		if options.appEntitlementsFile != nil {
			lines.append(.localized("Merging is off while a custom entitlements file is selected."))
		} else if options.mergeEntitlements && options.keychainIsolation {
			lines.append(.localized("With both on, the app keeps its own groups and saves new items to a private one."))
		}
		return lines.joined(separator: " ")
	}

	private func _toggle(
		_ title: String,
		systemImage: String,
		isOn: Binding<Bool>,
		temporaryValue: Bool? = nil,
		newTag: String? = nil
	) -> some View {
		Toggle(isOn: isOn) {
			Label {
				HStack(spacing: 8) {
					if let tempValue = temporaryValue, tempValue != isOn.wrappedValue {
						Text(title).bold()
					} else {
						Text(title)
					}
					if let newTag { NewTag(setting: newTag) }
				}
			} icon: {
				Image(systemName: systemImage)
			}
		}
		.settingsAnchor(title)
	}
}
