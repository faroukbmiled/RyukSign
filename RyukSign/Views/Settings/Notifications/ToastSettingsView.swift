//
//  ToastSettingsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct ToastSettingsView: View {
	@ObservedObject private var _manager = ToastManager.shared
	@AppStorage(ToastPreferences.styleKey) private var _style: ToastStyle = .glass
	@AppStorage(ToastPreferences.positionKey) private var _position: ToastPosition = .top
	@AppStorage(ToastPreferences.paceKey) private var _pace: ToastPace = .normal
	@AppStorage(ToastPreferences.stackingKey) private var _stacking: ToastStacking = .queue
	@AppStorage(ToastPreferences.timerBarKey) private var _timerBar = false
	@AppStorage(ToastPreferences.hapticsKey) private var _haptics = true
	@State private var _sampleKind: ToastKind = .success

	private var _sample: ToastItem {
		ToastItem(
			kind: _sampleKind,
			message: _sampleKind.sampleMessage,
			systemImage: _sampleKind.systemImage,
			duration: ToastDuration.normal.seconds,
			action: _sampleKind == .undo ? ToastAction(title: .localized("Undo")) { _ in } : nil
		)
	}

	var body: some View {
		NBList(.localized("Notifications")) {
			Section {
				VStack(spacing: 14) {
					ToastBanner(item: _sample, style: _style, showsCountdown: _timerBar, isInteractive: false)
						.id("\(_sampleKind)\(_style)\(_timerBar)")
						.frame(maxWidth: .infinity, minHeight: 52)

					HStack(spacing: 10) {
						Picker(.localized("Preview"), selection: $_sampleKind) {
							ForEach(ToastKind.allCases, id: \.self) { kind in
								Image(systemName: kind.systemImage)
									.accessibilityLabel(kind.title)
									.tag(kind)
							}
						}
						.pickerStyle(.segmented)

						Button {
							_preview(_sampleKind)
						} label: {
							Image(systemName: "play.fill")
								.accessibilityLabel(String.localized("Preview"))
								.font(.footnote.weight(.bold))
								.frame(width: 28, height: 22)
						}
						.buttonStyle(.borderedProminent)
						.buttonBorderShape(.capsule)
					}
				}
				.padding(.vertical, 10)
			}

			NBSection(.localized("Show")) {
				ForEach(ToastKind.allCases, id: \.self) { kind in
					ToastKindToggle(kind: kind)
						.settingsAnchor(kind.title)
				}
			} footer: {
				Text(.localized("Hidden toasts still go to History. With Undo off, deletes are instant."))
			}

			NBSection(.localized("Look")) {
				_picker(.localized("Style"), systemImage: "paintbrush", selection: $_style, values: ToastStyle.allCases, title: \.title)
				_picker(.localized("Position"), systemImage: "arrow.up.and.down", selection: $_position, values: ToastPosition.allCases, title: \.title)
				Toggle(.localized("Countdown"), systemImage: "timer", isOn: $_timerBar)
					.settingsAnchor(.localized("Countdown"))
			}

			NBSection(.localized("Behavior")) {
				_picker(.localized("Duration"), systemImage: "clock", selection: $_pace, values: ToastPace.allCases, title: \.title)
				_picker(.localized("When Busy"), systemImage: "square.stack", selection: $_stacking, values: ToastStacking.allCases, title: \.title)
				Toggle(.localized("Haptics"), systemImage: "waveform", isOn: $_haptics)
					.settingsAnchor(.localized("Haptics"))
			} footer: {
				Text(.localized("Replace swaps the current toast for the newest one."))
			}

			Section {
				NavigationLink(destination: ToastHistoryView()) {
					Label(.localized("History"), systemImage: "clock.arrow.circlepath")
				}
				.badge(_manager.history.count)
				.settingsAnchor(.localized("History"))
			}
		}
	}

	private func _picker<T: Hashable>(
		_ title: String,
		systemImage: String,
		selection: Binding<T>,
		values: [T],
		title valueTitle: KeyPath<T, String>
	) -> some View {
		Picker(selection: selection) {
			ForEach(values, id: \.self) { Text($0[keyPath: valueTitle]).tag($0) }
		} label: {
			Label(title, systemImage: systemImage)
		}
		.settingsAnchor(title)
	}

	private func _preview(_ kind: ToastKind) {
		switch kind {
		case .success: Toast.success(kind.sampleMessage)
		case .info: Toast.info(kind.sampleMessage)
		case .error: Toast.error(kind.sampleMessage)
		case .undo: Toast.undo(kind.sampleMessage, restore: {}, commit: {})
		}
	}
}

private extension ToastKind {
	var sampleMessage: String {
		switch self {
		case .success: .localized("Signed successfully")
		case .info: .localized("Copied to clipboard")
		case .error: .localized("Download failed")
		case .undo: .localized("Deleted %@", arguments: "RyukSign")
		}
	}
}

private struct ToastKindToggle: View {
	let kind: ToastKind
	@AppStorage private var _isOn: Bool

	init(kind: ToastKind) {
		self.kind = kind
		__isOn = AppStorage(wrappedValue: true, kind.enabledKey)
	}

	var body: some View {
		Toggle(isOn: $_isOn) {
			Label {
				Text(kind.title)
			} icon: {
				Image(systemName: kind.systemImage).foregroundStyle(kind.tint)
			}
		}
	}
}

private struct ToastHistoryView: View {
	@ObservedObject private var _manager = ToastManager.shared

	var body: some View {
		NBList(.localized("History")) {
			ForEach(_manager.history) { record in
				HStack(spacing: 12) {
					Image(systemName: record.kind.systemImage)
						.foregroundStyle(record.kind.tint)
					VStack(alignment: .leading, spacing: 2) {
						Text(record.message)
							.font(.subheadline)
						Text(record.date.formatted(.relative(presentation: .named)))
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
				.copyableText(record.message)
			}
		}
		.overlay {
			if _manager.history.isEmpty {
				NBContentUnavailable(
					.localized("No History"),
					systemImage: "bell.slash",
					description: .localized("Toasts from this session show up here.")
				)
			}
		}
		.toolbar {
			if !_manager.history.isEmpty {
				NBToolbarButton(.localized("Clear"), style: .text, placement: .topBarTrailing) {
					_manager.clearHistory()
				}
			}
		}
	}
}
