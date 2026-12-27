//
//  TabBarSettingsView.swift
//  RyukSign
//

import SwiftUI
import NimbleViews

// MARK: - View
struct TabBarSettingsView: View {
	@ObservedObject private var _prefs = TabBarPreferences.shared
	@AppStorage("Feather.showSourcesUpdateBadge") private var _showsUpdateBadge = true

	var body: some View {
		NBList(.localized("Tab Bar"), type: .list) {
			AppPreview(prefs: _prefs)

			Section {
				Picker(selection: Binding(get: { _prefs.resolvedLaunchTab }, set: { _prefs.defaultLaunch = $0 })) {
					ForEach(_prefs.barTabs, id: \.self) { tab in
						Text(tab.title).tag(tab)
					}
				} label: {
					Label(.localized("Open On Launch"), systemImage: "house")
				}
				.settingsAnchor(.localized("Open On Launch"))
				.pickerStyle(.menu)
				.tint(.secondary)

				if TabBarPreferences.hasExtra {
					Picker(selection: Binding(get: { _prefs.extra }, set: _prefs.setExtra)) {
						Text(.localized("None")).tag(TabEnum?.none)
						ForEach(_prefs.visibleTabs) { tab in
							Text(tab.title).tag(Optional(tab))
						}
					} label: {
						_label(.localized("Floating Tab"), "rectangle.inset.bottomright.filled", "tab.extra")
					}
					.pickerStyle(.menu)
					.tint(.secondary)
					.settingsAnchor(.localized("Floating Tab"))
				}

				Toggle(isOn: Binding(
					get: { !_prefs.isHidden(.search) },
					set: { _prefs.setHidden(.search, !$0) }
				)) {
					_label(.localized("Search Tab"), "magnifyingglass", "tab.search")
				}
				.disabled(!_prefs.canShow(.search))
				.settingsAnchor(.localized("Search Tab"))

				Toggle(isOn: $_showsUpdateBadge) {
					_label(.localized("Update Count Badge"), "app.badge.checkmark", "tab.badge")
				}
				.settingsAnchor(.localized("Update Count Badge"))

				Toggle(isOn: $_prefs.showsNames) {
					_label(.localized("Show Names"), "textformat", "tab.names")
				}
				.settingsAnchor(.localized("Show Names"))
				if #available(iOS 26.0, *), TabBarPreferences.hasExtra {
					Toggle(isOn: $_prefs.collapses) {
						_label(.localized("Shrink While Scrolling"), "arrow.down.right.and.arrow.up.left", "tab.collapses")
					}
					.settingsAnchor(.localized("Shrink While Scrolling"))
				}
			} footer: {
				if let _note { Text(_note) }
			}

			NBSection(.localized("Tabs")) {
				ForEach(_prefs.listedTabs, id: \.self) { tab in
					_row(for: tab, isExtra: tab == _prefs.extra)
						.moveDisabled(tab == _prefs.extra)
						.settingsAnchor(tab.title)
				}
				.onMove { source, destination in
					_prefs.move(from: source, to: destination)
				}
			} footer: {
				Text(.localized("Hold a tab and drag to reorder. Settings can't be hidden. Six tabs maximum: five in the bar plus the floating tab. Hide one before showing another."))
			}

			Section {
				Button(.localized("Reset to Default"), systemImage: "arrow.counterclockwise") {
					withAnimation(.smooth, _prefs.reset)
				}
				.disabled(_prefs.isDefault)
				.settingsAnchor(.localized("Reset to Default"))
			}
		}
	}

	private var _note: String? {
		let limit: String? = TabBarPreferences.hasExtra ? .localized("The floating tab sits above the bar. Pick None to keep every tab in the bar.") : nil
		let notes = [limit, _prefs.delayNote].compactMap { $0 }
		return notes.isEmpty ? nil : notes.joined(separator: " ")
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

	private func _row(for tab: TabEnum, isExtra: Bool) -> some View {
		HStack(spacing: 12) {
			if _prefs.isHideable(tab) {
				Toggle(isOn: Binding(
					get: { !_prefs.isHidden(tab) },
					set: { _prefs.setHidden(tab, !$0) }
				)) {
					Label {
						HStack(spacing: 8) {
							Text(tab.title)
							if isExtra { _extraMark }
							NewTag(setting: "tab.\(tab.rawValue)")
						}
					} icon: {
						Image(systemName: tab.icon)
					}
					.opacity(isExtra ? 0.5 : 1)
				}
				.disabled(!_prefs.canShow(tab))
			} else {
				Label {
					HStack(spacing: 8) {
						Text(tab.title)
						if isExtra { _extraMark }
					}
				} icon: {
					Image(systemName: tab.icon)
				}
				.opacity(isExtra ? 0.5 : 1)
				Spacer()
				Image(systemName: "lock")
					.font(.caption)
					.foregroundStyle(.secondary)
			}

			Image(systemName: "line.3.horizontal")
				.foregroundStyle(.tertiary)
				.opacity(isExtra ? 0 : 1)
				.accessibilityHidden(true)
		}
	}

	private var _extraMark: some View {
		Text(.localized("Floating")).font(.footnote).foregroundStyle(.secondary)
	}
}
