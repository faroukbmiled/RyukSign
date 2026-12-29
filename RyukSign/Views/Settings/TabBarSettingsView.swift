//
//  TabBarSettingsView.swift
//  RyukSign
//

import SwiftUI
import NimbleViews

// MARK: - View
struct TabBarSettingsView: View {
	@ObservedObject private var _prefs = TabBarPreferences.shared
	@AppStorage(TabBarPreferences.profileButtonKey) private var _profileButtonEnabled = true
	@AppStorage(TabBarPreferences.longPressHomeSettingsKey) private var _longPressHomeSettings = true

	var body: some View {
		NBList(String.localized("Tab Bar"), type: .list) {
			AppPreview(prefs: _prefs, profileButton: _profileButtonEnabled)

			Section {
				Picker(selection: Binding(get: { _prefs.resolvedLaunchTab }, set: { _prefs.defaultLaunch = $0 })) {
					ForEach(_prefs.barTabs, id: \.self) { tab in
						Text(tab.title).tag(tab)
					}
				} label: {
					Label(String.localized("Open On Launch"), systemImage: "house")
				}
				.settingsAnchor(String.localized("Open On Launch"))
				.pickerStyle(.menu)
				.tint(.secondary)


				if TabBarPreferences.isPhone {
					Toggle(isOn: $_prefs.separateTabEnabled) {
						_label(String.localized("Separate Tab"), "circle.dashed", "tab.separate")
					}
					.settingsAnchor(String.localized("Separate Tab"))

					if _prefs.separateTabEnabled {
						Picker(selection: $_prefs.separateTabChoice) {
							ForEach(TabBarPreferences.hideableTabs.filter { _prefs.orderedTabs.contains($0) }) { tab in
								Text(tab.title).tag(tab)
							}
						} label: {
							_label(String.localized("Separate Circular Tab"), "circle", "tab.separateChoice")
						}
						.pickerStyle(.menu)
						.tint(.secondary)
						.settingsAnchor(String.localized("Separate Circular Tab"))
					}
				}



				Toggle(isOn: $_prefs.showsNames) {
					_label(String.localized("Show Names"), "textformat", "tab.names")
				}
				.settingsAnchor(String.localized("Show Names"))
				if #available(iOS 26.0, *), TabBarPreferences.isPhone {
					Toggle(isOn: $_prefs.collapses) {
						_label(String.localized("Shrink While Scrolling"), "arrow.down.right.and.arrow.up.left", "tab.collapses")
					}
					.settingsAnchor(String.localized("Shrink While Scrolling"))
				}
			} footer: {
				if let _note { Text(_note) }
			}

			NBSection(String.localized("Home")) {
				Toggle(isOn: Binding(
					get: { !_prefs.isHidden(.home) },
					set: { _prefs.setHidden(.home, !$0) }
				)) {
					_label(String.localized("Home Tab"), "house.fill", "tab.home")
				}
				.disabled(true)
				.settingsAnchor(String.localized("Home Tab"))

				Toggle(isOn: Binding(get: { _profileButtonEnabled }, set: { _setShortcut(profile: true, $0) })) {
					_label(String.localized("Profile Button"), "person.crop.circle", "tab.profileButton")
				}
				.settingsAnchor(String.localized("Profile Button"))

				Toggle(isOn: Binding(get: { _longPressHomeSettings }, set: { _setShortcut(profile: false, $0) })) {
					_label(String.localized("Long-Press Home for Settings"), "hand.tap", "tab.longPressHome")
				}
				.settingsAnchor(String.localized("Long-Press Home for Settings"))
			} footer: {
				Text(verbatim: .localized("Settings opens only from the profile button or by long-pressing the Home tab. There is no Settings tab, so the Home tab always stays and at least one shortcut stays on."))
			}

			NBSection(String.localized("Tabs")) {
				ForEach(_prefs.listedTabs, id: \.self) { tab in
					_row(for: tab)
						.settingsAnchor(tab.title)
				}
				.onMove { source, destination in
					_prefs.move(from: source, to: destination)
				}
			} footer: {
				Text(verbatim: .localized("Hold a tab and drag to reorder. Five tabs sit in the native bar; with Separate Tab on, a sixth sits in its own round button beside the bar. Hide one before showing another."))
			}

			if !_offBarTabs.isEmpty {
				NBSection(String.localized("Off-Bar Tabs")) {
					ForEach(_offBarTabs, id: \.self) { tab in
						Button {
							TabSelectionObserver.shared.open(tab)
						} label: {
							HStack {
								Label(tab.title, systemImage: tab.icon)
								Spacer()
								Text(verbatim: .localized("Open")).foregroundStyle(.secondary)
							}
						}
						.settingsAnchor(tab.title)
					}
				} footer: {
					Text(verbatim: .localized("Tabs that are off stay here: turn one on above to swap it into the bar, or open it directly."))
				}
			}

			Section {
				Button(String.localized("Reset to Default"), systemImage: "arrow.counterclockwise") {
					_profileButtonEnabled = true
					_longPressHomeSettings = true
					withAnimation(.smooth, _prefs.reset)
				}
				.disabled(_prefs.isDefault && _profileButtonEnabled && _longPressHomeSettings)
				.settingsAnchor(String.localized("Reset to Default"))
			}
		}
	}

	/// Tabs not on show right now (off, or waiting while the
	/// separate design keeps five in the bar plus one beside it).
	private var _offBarTabs: [TabEnum] {
		_prefs.orderedTabs.filter { !_prefs.barTabs.contains($0) }
	}

	private var _note: String? {
		let separate: String? = _prefs.separateTabEnabled ? String.localized("Separate Tab keeps five tabs in the original iOS bar and puts the tab you pick in its own round button beside the bar, on the other side, aligned with it. On iOS 26 the bar also minimizes while you scroll. On older iOS the picked tab stays in the bar.") : nil
		let notes = [separate, _prefs.delayNote].compactMap { $0 }
		return notes.isEmpty ? nil : notes.joined(separator: " ")
	}

	/// The last Home shortcut stays on: with no Settings tab, it is
	/// the only route to Settings.
	private func _setShortcut(profile: Bool, _ value: Bool) {
		let other = profile ? _longPressHomeSettings : _profileButtonEnabled
		if !value, !other { return }
		if profile { _profileButtonEnabled = value } else { _longPressHomeSettings = value }
	}

	private func _label(_ title: String, _ systemImage: String, _ setting: String) -> some View {
		Label {
			HStack(spacing: 8) {
				Text(title)
				NewTag(setting: setting)
			}
		} icon: {
			Image(systemName: systemImage)
		}
	}

	private func _row(for tab: TabEnum) -> some View {
		HStack(spacing: 12) {
			if _prefs.isHideable(tab) {
				Toggle(isOn: Binding(
					get: { !_prefs.isHidden(tab) },
					set: { _prefs.setHidden(tab, !$0) }
				)) {
					Label {
						HStack(spacing: 8) {
							Text(tab.title)
							NewTag(setting: "tab.\(tab.rawValue)")
						}
					} icon: {
						Image(systemName: tab.icon)
					}
				}
				.disabled(!_prefs.canShow(tab))
			} else {
				Label {
					HStack(spacing: 8) {
						Text(tab.title)
					}
				} icon: {
					Image(systemName: tab.icon)
				}
				Spacer()
				Image(systemName: "lock")
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
			}

			Image(systemName: "line.3.horizontal")
				.foregroundStyle(.tertiary)
				.accessibilityHidden(true)
		}
	}

}
