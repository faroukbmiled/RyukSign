//
//  InstallProgressView.swift
//  RyukSign
//
//  Created by samara on 23.04.2025.
//

import SwiftUI
import IDeviceSwift

/// App icon inside a slim monochrome progress ring — the
/// chic replacement for the old pie-mask icon. The ring
/// fills with overall progress, turns into a check seal
/// when done, and the icon greys out on failure.
struct InstallProgressView: View {
	var app: AppInfoPresentable
	@ObservedObject var viewModel: InstallerStatusViewModel

	var body: some View {
		ZStack {
			Circle()
				.stroke(Color.primary.opacity(0.14), lineWidth: 3.5)
			Circle()
				.trim(from: 0, to: min(max(viewModel.overallProgress, 0), 1))
				.stroke(
					viewModel.isFailed ? Color.red : Color.primary,
					style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
				)
				.rotationEffect(.degrees(-90))
				.animation(.smooth, value: viewModel.overallProgress)

			FRAppIconView(app: app)
				.frame(width: 56, height: 56)
				.grayscale(viewModel.isFailed ? 1 : 0)
				.scaleEffect(viewModel.isCompleted ? 0.92 : 1)
				.animation(.smooth, value: viewModel.isCompleted)

			if viewModel.isCompleted {
				Image(systemName: "checkmark.circle.fill")
					.font(.wasm(.title3))
					.symbolRenderingMode(.palette)
					.foregroundStyle(Color.primary, Color(uiColor: .systemBackground))
					.offset(x: 26, y: 26)
					.compatTransition()
			}
		}
		.frame(width: 72, height: 72)
	}
}
