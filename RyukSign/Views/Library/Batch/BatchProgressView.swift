//
//  BatchProgressView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import IDeviceSwift

// MARK: - View
struct BatchProgressView: View {
	@Environment(\.dismiss) var dismiss
	@ObservedObject var runner: BatchJobRunner
	@State private var _expanded: Set<BatchItem.ID> = []
	@State private var _reviewing: BatchItem?

	// MARK: Body
	var body: some View {
		NBNavigationView(_title, displayMode: .inline) {
			List {
				Section {
					_summary
						.listRowBackground(Color.clear)
						.listRowSeparator(.hidden)
				}

				Section {
					ForEach(runner.items) { item in
						_row(for: item)
					}
				} footer: {
					if runner.held > 0 {
						Text(verbatim: runner.isFinished
							? String.localized("Held apps contain code that can be used for sandbox escapes. Tap one to review it.")
							: String.localized("Held apps contain code that can be used for sandbox escapes. Review them when the batch is done."))
					}
				}
			}
			.toolbar {
				if runner.isFinished || runner.isCancelled {
					NBToolbarButton(String.localized("Done"), style: .text, placement: .topBarTrailing) {
						dismiss()
					}
				} else {
					NBToolbarButton(String.localized("Cancel"), style: .text, placement: .topBarLeading) {
						runner.cancel()
					}
				}
			}
		}
		.task { await runner.run() }
		.sheet(item: $_reviewing) { item in
			if let report = item.escapeReport {
				NavigationStack {
					EscapeScanView(model: EscapeScanModel(report: report), title: item.app.name ?? "") { sign in
						if sign { runner.signAnyway(item.id) }
					}
				}
			}
		}
	}

	private var _title: String {
		switch runner.phase {
		case .signing: .localized("Signing")
		case .installing: .localized("Installing")
		case .finished: .localized("Finished")
		}
	}

	// MARK: Summary

	@ViewBuilder
	private var _summary: some View {
		VStack(spacing: 12) {
			ProgressIcon(progress: _fraction, isWaiting: !runner.isFinished, tint: _accent) {
				if !runner.isFinished, runner.items.indices.contains(runner.currentIndex) {
					FRAppIconView(app: runner.items[runner.currentIndex].installable, size: 84)
						.id(runner.currentIndex)
						.transition(.opacity)
				} else {
					Image(systemName: _summaryIcon)
						.font(.wasm(size: 34, weight: .semibold))
						.foregroundStyle(_accent)
						.transition(.scale(scale: 0.6).combined(with: .opacity))
				}
			}
			.animation(.smooth, value: runner.currentIndex)
			.animation(.smooth, value: runner.isFinished)
			.padding(.top, 8)

			Text(_headline)
				.font(.wasm(.headline))

			Text(_detail)
				.font(.wasm(.subheadline))
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
				.lineLimit(1)
				.minimumScaleFactor(0.8)
				.frame(maxWidth: .infinity)
		}
		.frame(maxWidth: .infinity)
		.padding(.bottom, 8)
	}

	/// Signed apps only count as done while signing, installing moves them again
	private var _fraction: Double {
		guard !runner.items.isEmpty else { return 0 }
		guard !runner.isFinished else { return 1 }

		let settled = runner.items.filter { item in
			switch item.state {
			case .queued, .working: false
			case .signed, .alreadySigned: runner.phase == .signing
			default: true
			}
		}.count

		return Double(settled) / Double(runner.items.count)
	}

	private var _accent: Color {
		guard runner.isFinished else { return .accentColor }
		return runner.failed > 0 || runner.held > 0 ? .orange : .green
	}

	private var _summaryIcon: String {
		runner.failed > 0 || runner.held > 0 ? "exclamationmark.triangle.fill" : "checkmark"
	}

	private var _headline: String {
		runner.isFinished
			? _title
			: String.localized("%lld of %lld", arguments: runner.currentIndex + 1, runner.items.count)
	}

	private var _detail: String {
		guard runner.isFinished else {
			return runner.items.indices.contains(runner.currentIndex)
				? (runner.items[runner.currentIndex].installable.name ?? String.localized("Unknown"))
				: ""
		}

		guard runner.failed > 0 || runner.held > 0 else {
			return .localized("%lld of %lld", arguments: runner.succeeded, runner.items.count)
		}
		var parts = [String.localized("%lld succeeded", arguments: runner.succeeded)]
		if runner.failed > 0 { parts.append(String.localized("%lld failed", arguments: runner.failed)) }
		if runner.held > 0 { parts.append(String.localized("%lld held for review", arguments: runner.held)) }
		return parts.joined(separator: ", ")
	}

	// MARK: Rows

	/// Same layout in every state, or each phase change lays out the whole list again
	@ViewBuilder
	private func _row(for item: BatchItem) -> some View {
		let isInstalling = runner.phase == .installing && item.state == .working

		HStack(spacing: NBSpacing.row) {
			FRAppIconView(app: item.installable, size: 44)

			VStack(alignment: .leading, spacing: 4) {
				Text(verbatim: item.installable.name ?? String.localized("Unknown"))
					.font(.wasm(.headline))
					.lineLimit(1)

				if isInstalling, let installer = runner.currentInstaller {
					BatchInstallStatusView(installer: installer)
				} else {
					Text(_subtitle(for: item))
						.font(.wasm(.subheadline))
						.foregroundStyle(_isFailed(item) ? Color.red : item.state == .held ? .orange : .secondary)
						.lineLimit(_expanded.contains(item.id) ? nil : 2)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			if isInstalling {
				Button(String.localized("Skip"), action: runner.skipCurrentInstall)
					.font(.wasm(.subheadline).weight(.medium))
					.buttonStyle(.wasmGlass(corner: 12))
			} else {
				_stateIcon(for: item)
			}
		}
		.padding(.vertical, 4)
		.contentShape(Rectangle())
		.onTapGesture {
			if item.state == .held, runner.isFinished {
				_reviewing = item
				return
			}
			guard _isFailed(item) else { return }
			withAnimation(.smooth) {
				if _expanded.remove(item.id) == nil { _expanded.insert(item.id) }
			}
		}
	}

	private func _isFailed(_ item: BatchItem) -> Bool {
		if case .failed = item.state { return true }
		return false
	}

	private func _subtitle(for item: BatchItem) -> String {
		switch item.state {
		case .queued: .localized("Queued")
		case .working: runner.phase == .signing ? String.localized("Signing") : String.localized("Installing")
		case .signed: .localized("Signed")
		case .alreadySigned: .localized("Already Signed")
		case .installed: .localized("Installed")
		case .failed(let message): message
		case .skipped: .localized("Skipped")
		case .held: .localized("Needs review")
		}
	}

	@ViewBuilder
	private func _stateIcon(for item: BatchItem) -> some View {
		switch item.state {
		case .queued:
			Image(systemName: "circle.dotted")
				.foregroundStyle(.secondary)
		case .working:
			ProgressView()
		case .signed:
			Image(systemName: runner.mode.installs ? "signature" : "checkmark.circle.fill")
				.foregroundStyle(runner.mode.installs ? Color.accentColor : .green)
		case .alreadySigned:
			Image(systemName: "checkmark.seal.fill")
				.foregroundStyle(.secondary)
		case .installed:
			Image(systemName: "checkmark.circle.fill")
				.foregroundStyle(.green)
		case .failed:
			Image(systemName: "exclamationmark.triangle.fill")
				.foregroundStyle(.red)
		case .skipped:
			Image(systemName: "minus.circle")
				.foregroundStyle(.secondary)
		case .held:
			Image(systemName: "exclamationmark.shield.fill")
				.foregroundStyle(.orange)
		}
	}
}

// MARK: - View: Active install status
/// Watches the installer here, so progress redraws this line alone
private struct BatchInstallStatusView: View {
	@ObservedObject var installer: AppInstaller
	@ObservedObject var viewModel: InstallerStatusViewModel

	init(installer: AppInstaller) {
		self.installer = installer
		self.viewModel = installer.viewModel
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			ProgressView(value: viewModel.overallProgress)
				.animation(.smooth, value: viewModel.overallProgress)

			Label(
				installer.isAwaitingVPN ? LoopbackVPN.connectingTitle : viewModel.statusLabel,
				systemImage: installer.isAwaitingVPN ? "network" : viewModel.statusImage
			)
				.font(.wasm(.subheadline))
				.foregroundStyle(.secondary)
				.labelStyle(.titleAndIcon)
				.lineLimit(1)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.installFallbackSheet(installer)
	}
}
