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
	@AppStorage(ToastPreferences.colorKey) private var _color: ToastColor = .system
	@AppStorage(ToastPreferences.customColorKey) private var _customColor = ToastColor.defaultCustomHex
	@AppStorage(ToastPreferences.sizeKey) private var _size: ToastSize = .regular
	@AppStorage(ToastPreferences.shapeKey) private var _shape: ToastShape = .pill
	@AppStorage(ToastPreferences.iconKey) private var _showsIcon = true
	@AppStorage(ToastPreferences.positionKey) private var _position: ToastPosition = .top
	@AppStorage(ToastPreferences.paceKey) private var _pace: ToastPace = .normal
	@AppStorage(ToastPreferences.stackingKey) private var _stacking: ToastStacking = .queue
	@AppStorage(ToastPreferences.timerBarKey) private var _timerBar = false
	@AppStorage(ToastPreferences.hapticsKey) private var _haptics = true
	@State private var _sampleKind: ToastKind = .success
	@ObservedObject private var _keepAlive = BackgroundKeepAlive.shared
	@AppStorage(BackgroundKeepAlive.enabledKey) private var _keepAliveEnabled = false
	@AppStorage(BackgroundKeepAlive.methodKey) private var _keepAliveMethod: BackgroundKeepAlive.Method = .audio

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
		NBList(String.localized("Notifications")) {
			NBSection(String.localized("In the Background")) {
				ForEach(DownloadAlert.allCases, id: \.self) { alert in
					DownloadAlertToggle(alert: alert)
						.settingsAnchor(alert.title)
				}
			} footer: {
				Text(verbatim: .localized("Notifications about downloads, imports and signing while WasmSign isn't open. Live Activities stay on."))
			}

			NBSection(String.localized("Stay Running in Background")) {
				Toggle(isOn: $_keepAliveEnabled) {
					_label(String.localized("Keep WasmSign Running"), systemImage: "waveform", newTag: "keepAlive")
				}
				.settingsAnchor(String.localized("Keep WasmSign Running"))
				.onChange(of: _keepAliveEnabled) { BackgroundKeepAlive.shared.setEnabled($0) }
				if _keepAliveEnabled {
					Picker(selection: $_keepAliveMethod) {
						ForEach(BackgroundKeepAlive.Method.allCases, id: \.self) { method in
							Label(method.title, systemImage: method.systemImage).tag(method)
						}
					} label: {
						_label(String.localized("Method"), systemImage: _keepAliveMethod.systemImage, newTag: "keepAliveMethod")
					}
					.pickerStyle(.segmented)
					.settingsAnchor(String.localized("Method"))
					.onChange(of: _keepAliveMethod) { BackgroundKeepAlive.shared.setMethod($0) }
					if _keepAlive.needsSettings {
						Button {
							if let url = URL(string: UIApplication.openSettingsURLString) {
								UIApplication.shared.open(url)
							}
						} label: {
							_label(String.localized("Open Settings"), systemImage: "gear", newTag: "keepAliveSettings")
						}
					}
				}
			} footer: {
				Text(verbatim: String.localized("Keeps WasmSign alive in the background with silent audio or low-accuracy location (your location is never stored or sent), checking for a WasmSign update about every minute and for everything else every 15 minutes, and notifying you without reopening the app. Location needs location access and shows the location indicator while it runs. This uses extra battery the whole time it is on, and force-quitting WasmSign from the app switcher stops it until you open the app again.") + (_keepAliveEnabled && _keepAlive.isVerified ? " " + String.localized("Running now — verified.") : (_keepAliveEnabled && _keepAlive.isRunning ? " " + String.localized("Starting… not verified yet.") : "")) + (_keepAliveEnabled ? (_keepAlive.lastError.map { " " + $0 } ?? "") : ""))
			}

			NBSection(String.localized("In the App")) {
				VStack(spacing: 14) {
					ToastBanner(
						item: _sample,
						size: _size,
						color: _color,
						customColor: _customColor,
						shape: _shape,
						showsIcon: _showsIcon,
						showsCountdown: _timerBar,
						isInteractive: false
					)
						.id("\(_sampleKind)\(_timerBar)")
						.animation(.smooth, value: _color)
						.animation(.smooth, value: _size)
						.animation(.smooth, value: _shape)
						.animation(.smooth, value: _showsIcon)
						.frame(maxWidth: .infinity, minHeight: 52)

					HStack(spacing: 10) {
						Picker(String.localized("Preview"), selection: $_sampleKind) {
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
								.font(.wasm(.footnote).weight(.bold))
								.frame(width: 28, height: 22)
						}
						.buttonStyle(.wasmGlass(corner: 11, padded: false))
					}
				}
				.padding(.vertical, 10)
			}

			NBSection(String.localized("Show")) {
				ForEach(ToastKind.allCases, id: \.self) { kind in
					ToastKindToggle(kind: kind)
						.settingsAnchor(kind.title)
				}
			} footer: {
				Text(verbatim: .localized("Hidden toasts still go to History. With Undo off, deletes are instant."))
			}

			NBSection(String.localized("Look")) {
				_picker(String.localized("Color"), systemImage: "paintbrush", selection: $_color, values: ToastColor.allCases, title: \.title, newTag: "toastColor")
				if _color == .custom {
					ColorPicker(
						selection: Binding(get: { Color(hex: _customColor) }, set: { _customColor = $0.toHex() }),
						supportsOpacity: false
					) {
						Label(String.localized("Custom Color"), systemImage: "eyedropper")
					}
				}
				_picker(String.localized("Shape"), systemImage: "capsule", selection: $_shape, values: ToastShape.allCases, title: \.title, newTag: "toastShape")
				_picker(String.localized("Size"), systemImage: "textformat.size", selection: $_size, values: ToastSize.allCases, title: \.title)
				_picker(String.localized("Position"), systemImage: "arrow.up.and.down", selection: $_position, values: ToastPosition.allCases, title: \.title)
				Toggle(isOn: $_showsIcon) {
					_label(String.localized("Icon"), systemImage: "checkmark.circle", newTag: "toastIcon")
				}
					.settingsAnchor(String.localized("Icon"))
				Toggle(String.localized("Countdown"), systemImage: "timer", isOn: $_timerBar)
					.settingsAnchor(String.localized("Countdown"))
			}

			NBSection(String.localized("Behavior")) {
				_picker(String.localized("Duration"), systemImage: "clock", selection: $_pace, values: ToastPace.allCases, title: \.title)
				_picker(String.localized("When Busy"), systemImage: "square.stack", selection: $_stacking, values: ToastStacking.allCases, title: \.title)
				Toggle(String.localized("Haptics"), systemImage: "waveform", isOn: $_haptics)
					.settingsAnchor(String.localized("Haptics"))
			} footer: {
				Text(verbatim: .localized("Replace swaps the current toast for the newest one."))
			}

			Section {
				NavigationLink(destination: ToastHistoryView()) {
					Label(String.localized("History"), systemImage: "clock.arrow.circlepath")
				}
				.badge(_manager.history.count)
				.settingsAnchor(String.localized("History"))
				Button(String.localized("Reset to Default"), systemImage: "arrow.counterclockwise") {
					withAnimation(.smooth) { ToastPreferences.reset() }
				}
			}
		}
	}

	private func _picker<T: Hashable>(
		_ title: String,
		systemImage: String,
		selection: Binding<T>,
		values: [T],
		title valueTitle: KeyPath<T, String>,
		newTag: String? = nil
	) -> some View {
		Picker(selection: selection) {
			ForEach(values, id: \.self) { Text($0[keyPath: valueTitle]).tag($0) }
		} label: {
			_label(title, systemImage: systemImage, newTag: newTag)
		}
		.settingsAnchor(title)
	}

	private func _label(_ title: String, systemImage: String, newTag: String?) -> some View {
		Label {
			HStack(spacing: 8) {
				Text(title)
				if let newTag { NewTag(setting: newTag) }
			}
		} icon: {
			Image(systemName: systemImage)
		}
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
		case .undo: .localized("Deleted %@", arguments: "WasmSign")
		}
	}
}

private struct DownloadAlertToggle: View {
	let alert: DownloadAlert
	@AppStorage private var _isOn: Bool

	init(alert: DownloadAlert) {
		self.alert = alert
		__isOn = AppStorage(wrappedValue: true, alert.key)
	}

	var body: some View {
		Toggle(isOn: $_isOn) {
			Label {
				HStack(spacing: 8) {
					Text(alert.title)
					NewTag(setting: alert.key)
				}
			} icon: {
				Image(systemName: alert.systemImage)
			}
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
		NBList(String.localized("History")) {
			ForEach(_manager.history) { record in
				HStack(spacing: 12) {
					Image(systemName: record.kind.systemImage)
						.foregroundStyle(record.kind.tint)
					VStack(alignment: .leading, spacing: 2) {
						Text(record.message)
							.font(.wasm(.subheadline))
						Text(record.date.formatted(.relative(presentation: .named)))
							.font(.wasm(.caption))
							.foregroundStyle(.secondary)
					}
				}
				.copyableText(record.message)
			}
		}
		.overlay {
			if _manager.history.isEmpty {
				NBContentUnavailable(
					String.localized("No History"),
					systemImage: "bell.slash",
					description: .localized("Toasts from this session show up here.")
				)
			}
		}
		.toolbar {
			if !_manager.history.isEmpty {
				NBToolbarButton(String.localized("Clear"), style: .text, placement: .topBarTrailing) {
					Confirmation.clearHistory.ask(String.localized("Clear History"), button: .localized("Clear"), then: _manager.clearHistory)
				}
			}
		}
	}
}
