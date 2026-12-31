//
//  InstallCardView.swift
//  RyukSign
//
//  Created by samara on 22.04.2025.
//

import SwiftUI
import NimbleViews
import IDeviceSwift

// MARK: - View: Card
/// Chic clear-glass install card: one floating glass surface
/// (no opaque grey card inside a sheet), app icon wrapped in
/// its progress ring, name + live status + slim progress bar,
/// queued apps and the Open/Details action along the bottom.
struct InstallCardView: View {
	@ObservedObject var installer: AppInstaller
	var upcoming: [AnyApp] = []
	var onCancel: () -> Void
	var onRetry: (() -> Void)? = nil

	var body: some View {
		InstallCardContent(
			app: installer.app,
			viewModel: installer.viewModel,
			isAwaitingVPN: installer.isAwaitingVPN,
			upcoming: upcoming,
			onCancel: onCancel,
			onRetry: onRetry
		)
		.padding(.horizontal, 12)
		.padding(.top, 10)
		.padding(.bottom, 14)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
		.installFallbackSheet(installer)
	}
}

private struct InstallCardContent: View {
	var app: AppInfoPresentable
	@ObservedObject var viewModel: InstallerStatusViewModel
	var isAwaitingVPN: Bool
	var upcoming: [AnyApp]
	var onCancel: () -> Void
	var onRetry: (() -> Void)? = nil

	@State private var _isShowingError = false

	var body: some View {
		VStack(spacing: 14) {
			Capsule()
				.fill(Color.primary.opacity(0.22))
				.frame(width: 38, height: 5)

			HStack(spacing: 14) {
				InstallProgressView(app: app, viewModel: viewModel)

				VStack(alignment: .leading, spacing: 3) {
					Text(verbatim: app.name ?? String.localized("App"))
						.font(.wasm(.headline).weight(.semibold))
						.lineLimit(1)
					Text(verbatim: _subtitle)
						.font(.wasm(.subheadline))
						.foregroundStyle(viewModel.isFailed ? Color.red : .secondary)
						.lineLimit(1)
					_progressBar
						.padding(.top, 5)
				}
				.frame(maxWidth: .infinity, alignment: .leading)

				_trailing
			}

			if !upcoming.isEmpty || viewModel.failure != nil || viewModel.isCompleted {
				_bottomRow
			}
		}
		.padding(18)
		.wasmGlassSurface(corner: 32)
		.shadow(color: .black.opacity(0.22), radius: 24, y: 10)
		.animation(.smooth, value: viewModel.isCompleted)
		.animation(.smooth, value: viewModel.isFailed)
	}

	private var _subtitle: String {
		let status = isAwaitingVPN ? LoopbackVPN.connectingTitle : viewModel.statusLabel
		if let version = app.version, !version.isEmpty {
			return "v\(version) \u{00B7} \(status)"
		}
		return status
	}

	private var _progressBar: some View {
		GeometryReader { geo in
			ZStack(alignment: .leading) {
				Capsule().fill(Color.primary.opacity(0.14))
				Capsule()
					.fill(viewModel.isFailed ? Color.red : Color.primary)
					.frame(width: max(6, geo.size.width * min(max(viewModel.overallProgress, 0), 1)))
			}
		}
		.frame(height: 6)
		.animation(.smooth, value: viewModel.overallProgress)
	}

	@ViewBuilder
	private var _trailing: some View {
		VStack(alignment: .trailing, spacing: 8) {
			if !viewModel.isCompleted {
				Button(action: onCancel) {
					Image(systemName: "xmark")
						.font(.wasm(.caption).weight(.bold))
						.frame(width: 30, height: 30)
						.accessibilityLabel(String.localized("Cancel"))
				}
				.buttonStyle(.plain)
				.modifier(ClearGlassCircle())
				.compatTransition()
			}
			Text(verbatim: "\(Int((min(max(viewModel.overallProgress, 0), 1)) * 100))%")
				.font(.wasm(.subheadline).weight(.semibold).monospacedDigit())
				.foregroundStyle(.secondary)
		}
	}

	private var _bottomRow: some View {
		HStack(spacing: 10) {
			if !upcoming.isEmpty {
				HStack(spacing: 8) {
					HStack(spacing: -8) {
						ForEach(upcoming.prefix(4)) { entry in
							FRAppIconView(app: entry.base, size: 22)
						}
					}
					Text(verbatim: String.localized("%lld queued", arguments: upcoming.count))
						.font(.wasm(.caption).weight(.medium))
						.foregroundStyle(.secondary)
				}
			}

			Spacer(minLength: 0)

			if let failure = viewModel.failure {
				if let onRetry {
					Button(String.localized("Retry"), action: onRetry)
						.buttonStyle(.wasmGlass(corner: 16, emphasized: true))
						.font(.wasm(.subheadline).weight(.semibold))
				}
				Button(String.localized("Details")) { _isShowingError = true }
					.buttonStyle(.wasmGlass(corner: 16))
					.font(.wasm(.subheadline).weight(.semibold))
					.alert(String.localized("Install Failed"), isPresented: $_isShowingError) {
						Button(String.localized("Copy")) { UIPasteboard.general.string = failure.message }
						Button(String.localized("OK"), role: .cancel) {}
					} message: {
						Text(failure.message)
					}
			} else if viewModel.isCompleted {
				Button {
					AppOpener.open(entries: [app]) { failure in if let failure { AppOpener.presentFailure(failure) } }
				} label: {
					Label(String.localized("Open"), systemImage: "arrow.up.forward.app")
						.font(.wasm(.subheadline).weight(.semibold))
				}
				.buttonStyle(.wasmGlass(corner: 16, emphasized: true))
			}
		}
	}
}
