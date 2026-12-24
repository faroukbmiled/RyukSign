//
//  StatusPill.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct StatusPill: View {
	let app: AppInfoPresentable
	let title: String
	let subtitle: String
	var tint = Color.secondary
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: 10) {
				FRAppIconView(app: app, size: 26)

				VStack(alignment: .leading, spacing: 1) {
					Text(title)
						.font(.footnote.weight(.semibold))
						.foregroundStyle(.primary)
						.lineLimit(1)

					Text(subtitle)
						.font(.caption2)
						.foregroundStyle(tint)
				}

				Image(systemName: "chevron.up")
					.font(.caption.weight(.bold))
					.foregroundStyle(.secondary)
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 10)
			.background(
				Capsule(style: .continuous)
					.fill(.ultraThinMaterial)
					.overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
			)
			.shadow(color: .black.opacity(0.22), radius: 16, y: 6)
		}
		.buttonStyle(.plain)
		.transition(.move(edge: .bottom).combined(with: .opacity))
	}
}

struct StatusPills: View {
	@ObservedObject private var _bottomBar = BottomBarMetrics.shared

	var body: some View {
		VStack(spacing: 10) {
			HeldAppsPill()
			InstallQueuePill()
		}
		.padding(.bottom, 60 + _bottomBar.height)
		.animation(.spring(response: 0.35, dampingFraction: 0.9), value: _bottomBar.height)
	}
}
