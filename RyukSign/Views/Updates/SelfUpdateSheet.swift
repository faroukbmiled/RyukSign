//
//  SelfUpdateSheet.swift
//  RyukSign
//
//  Created by Ryuk on 05.07.2026.
//

import SwiftUI
import NimbleViews

struct SelfUpdateSheet: View {
	let release: SelfUpdateRelease
	var offersReminders: Bool = true

	@ObservedObject private var _manager = SelfUpdateManager.shared
	@Environment(\.dismiss) private var dismiss

	private var _isWorking: Bool {
		switch _manager.phase {
		case .downloading, .importing, .signing, .installing, .done: true
		case .idle, .failed: false
		}
	}

	private var _isCancellable: Bool {
		switch _manager.phase {
		case .downloading, .importing, .signing: true
		default: false
		}
	}

	private var _title: String {
		switch release.change {
		case .update: .localized(_isWorking ? "Updating" : "Update Available")
		case .reinstall: .localized(_isWorking ? "Reinstalling" : "Reinstall")
		case .downgrade: .localized(_isWorking ? "Downgrading" : "Downgrade")
		}
	}

	private var _actionTitle: String {
		switch release.change {
		case .update: .localized("Update to %@", arguments: release.version)
		case .reinstall: .localized("Reinstall %@", arguments: release.version)
		case .downgrade: .localized("Downgrade to %@", arguments: release.version)
		}
	}

	var body: some View {
		NBNavigationView(_title) {
			ZStack {
				if _isWorking {
					SelfUpdateProgressView(release: release)
						.transition(.opacity)
				} else {
					_details
						.transition(.opacity)
				}
			}
			.animation(.smooth(duration: 0.3), value: _isWorking)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					if _isCancellable {
						Button(.localized("Cancel")) { _manager.endFlow() }
					} else {
						Button(.localized(_isWorking ? "Hide" : "Close")) { dismiss() }
					}
				}
			}
			.interactiveDismissDisabled(_isCancellable)
			.onAppear { _manager.setShown(true) }
			.onDisappear { _manager.setShown(false) }
		}
	}

	// MARK: Details

	private var _details: some View {
		// A bottom inset moves with the sheet's transitions, a plain stack keeps the buttons put
		VStack(spacing: 0) {
			ScrollView {
				VStack(alignment: .leading, spacing: 24) {
					_header
					if !release.notes.isEmpty { _notes }
				}
				.padding()
			}
			_footer
		}
	}

	private var _header: some View {
		HStack(spacing: NBSpacing.row) {
			Image.currentAppIcon.appIconStyle(size: 60)
			VStack(alignment: .leading, spacing: 3) {
				Text(release.title)
					.font(.title3.bold())
				HStack(spacing: 6) {
					if release.change != .reinstall {
						Text(Bundle.main.version)
						Image(systemName: "arrow.right")
							.font(.caption2)
					}
					Text(release.version)
						.foregroundStyle(.tint)
				}
				.font(.subheadline)
				.foregroundStyle(.secondary)
				if let date = release.publishedAt {
					Text(date.formatted(date: .abbreviated, time: .omitted))
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	private var _notes: some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(.localized(release.change == .update ? "What's New" : "Release Notes"))
				.font(.headline)
			MarkdownView(text: release.notes)
				.foregroundStyle(.secondary)
				.textSelection(.enabled)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	// MARK: Footer

	private var _failure: String? {
		if case .failed(let message) = _manager.phase { message } else { nil }
	}

	private var _footer: some View {
		VStack(spacing: 10) {
			Label(
				_failure ?? .localized("Sign with the certificate you first installed RyukSign with, or iOS won't update it in place."),
				systemImage: _failure == nil ? "info.circle" : "exclamationmark.triangle.fill"
			)
			.font(.footnote)
			.foregroundStyle(_failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
			.frame(maxWidth: .infinity, alignment: .leading)

			if _failure != nil, _manager.method == .idevice, InstallConnection.current == .localDevVPN {
				_button(.localized("Connect to LocalDevVPN"), action: LoopbackVPN.connect)
					.buttonStyle(.bordered)
			}

			_button(_failure == nil ? _actionTitle : .localized("Try Again")) {
				_manager.beginUpdate(to: release)
			}
			.buttonStyle(.borderedProminent)

			if offersReminders, _failure == nil {
				HStack(spacing: 10) {
					_button(.localized("Remind Me Later")) { dismiss() }
					_button(.localized("Ignore This Version"), role: .destructive) {
						_manager.ignore(release.version)
						dismiss()
					}
				}
				.buttonStyle(.bordered)
			}
		}
		.controlSize(.large)
		.padding()
		.background(.bar)
	}

	private func _button(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
		Button(role: role, action: action) {
			Text(title)
				.lineLimit(1)
				.minimumScaleFactor(0.8)
				.frame(maxWidth: .infinity)
		}
	}
}
