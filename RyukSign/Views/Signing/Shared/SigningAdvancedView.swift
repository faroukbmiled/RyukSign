//
//  SigningAdvancedView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct SigningAdvancedView: View {
	let app: AppInfoPresentable
	@Binding var options: Options
	/// Used only to flag entitlement entries the selected certificate's provisioning profile doesn't grant.
	var certificate: CertificatePair? = nil
	/// Off where properties are owned higher up, such as a batch sharing one set across every app.
	var showsProperties: Bool = true
	var scrollProxy: ScrollViewProxy? = nil

	@State private var _isModifyExpanded = false

	private var _activeInjectionCount: Int {
		options.injectionFiles.count
		+ (options.tweakInjections?.filter { $0.enabled }.count ?? 0)
	}

	/// Entries in the selected entitlements file that don't cleanly match the selected certificate's profile.
	private var _entitlementsFlagCount: Int {
		guard let fileURL = options.appEntitlementsFile else { return 0 }
		let dict = (NSDictionary(contentsOf: fileURL) as? [String: Any]) ?? [:]
		return PlistDiff.flaggedCount(in: dict, against: PlistDiff.grantedEntitlements(for: certificate))
	}

	/// How many things under Modify are customized, visible before the group is even expanded.
	private var _modifyActivityCount: Int {
		options.disInjectionFiles.count
		+ options.removeFiles.count
		+ (options.appEntitlementsFile != nil ? 1 : 0)
		+ options.infoPlistChangeCount
	}

	private static let _modifyID = "signing.advanced.modify"

	// MARK: Body
	var body: some View {
		NBSection(String.localized("Advanced")) {
			NavigationLink {
				SigningTweaksView(app: app, options: $options)
			} label: {
				Label(String.localized("Tweaks"), systemImage: "syringe")
			}
			.badge(_activeInjectionCount)

			DisclosureGroup(isExpanded: $_isModifyExpanded) {
				NavigationLink {
					SigningDylibView(app: app, options: $options.optional())
				} label: {
					Label(String.localized("Existing Dylibs"), systemImage: "doc.text.magnifyingglass")
				}

				NavigationLink {
					SigningFrameworksView(app: app, options: $options.optional())
				} label: {
					Label(String.localized("Frameworks & PlugIns"), systemImage: "shippingbox")
				}
				NavigationLink {
					SigningEntitlementsView(bindingValue: $options.appEntitlementsFile, app: app, certificate: certificate)
				} label: {
					Label(String.localized("Entitlements (Experimental)"), systemImage: options.appEntitlementsFile == nil ? "checkmark.seal" : "checkmark.seal.fill")
				}
				.badge(_entitlementsFlagCount)

				NavigationLink {
					SigningInfoPlistView(app: app, options: $options)
				} label: {
					Label(String.localized("Info.plist (Experimental)"), systemImage: options.infoPlistChangeCount == 0 ? "doc.text" : "doc.text.fill")
				}
				.badge(options.infoPlistChangeCount)
			} label: {
				HStack {
					Label(String.localized("Modify"), systemImage: "wrench.adjustable")
					if _modifyActivityCount > 0 {
						Spacer()
						Text("\(_modifyActivityCount)")
							.font(.wasm(.footnote))
							.foregroundStyle(.secondary)
					}
				}
			}
			.id(Self._modifyID)
			.onChange(of: _isModifyExpanded) { expanded in
				guard expanded else { return }
				DispatchQueue.main.async {
					withAnimation(.smooth) {
						scrollProxy?.scrollTo(Self._modifyID, anchor: .top)
					}
				}
			}

			if showsProperties {
				NavigationLink {
					Form { SigningOptionsView(
						options: $options,
						temporaryOptions: OptionsManager.shared.options
					)}
					.navigationTitle(String.localized("Properties"))
				} label: {
					Label(String.localized("Properties"), systemImage: "slider.horizontal.3")
				}

				NavigationLink {
					EscapeScanPresenter.view(for: app, options: options, isPushed: true)
				} label: {
					Label(String.localized("Scan for Escapes"), systemImage: "checkmark.shield")
				}
			}
		}
	}
}
