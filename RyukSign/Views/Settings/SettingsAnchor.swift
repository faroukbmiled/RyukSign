//
//  SettingsAnchor.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

private struct SettingsFocusKey: EnvironmentKey {
	static let defaultValue: String? = nil
}

extension EnvironmentValues {
	var settingsFocus: String? {
		get { self[SettingsFocusKey.self] }
		set { self[SettingsFocusKey.self] = newValue }
	}
}

extension View {
	func settingsAnchor(_ title: String) -> some View {
		modifier(SettingsAnchor(title: title))
	}
}

private struct SettingsAnchor: ViewModifier {
	let title: String
	@Environment(\.settingsFocus) private var _focus
	@State private var _isHighlighted = false

	@ViewBuilder
	func body(content: Content) -> some View {
		if _focus == title {
			content
				.id(title)
				.background {
					RoundedRectangle(cornerRadius: 12, style: .continuous)
						.fill(Color.accentColor.opacity(_isHighlighted ? 0.22 : 0))
						.padding(.horizontal, -12)
						.padding(.vertical, -8)
				}
				.task { await _flash() }
		} else {
			content.id(title)
		}
	}

	private func _flash() async {
		try? await Task.sleep(for: .milliseconds(450))
		withAnimation(.easeOut(duration: 0.25)) { _isHighlighted = true }
		try? await Task.sleep(for: .seconds(1.4))
		withAnimation(.easeInOut(duration: 0.6)) { _isHighlighted = false }
	}
}

struct SettingsFocusedPage: View {
	let page: SettingsPage
	let focus: String

	var body: some View {
		ScrollViewReader { proxy in
			page.destination
				.environment(\.settingsFocus, focus)
				.task {
					try? await Task.sleep(for: .milliseconds(350))
					withAnimation { proxy.scrollTo(focus, anchor: .center) }
				}
		}
	}
}
