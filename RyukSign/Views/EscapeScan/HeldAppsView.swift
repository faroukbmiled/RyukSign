//
//  HeldAppsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct HeldAppsView: View {
	@Environment(\.dismiss) private var _dismiss
	@ObservedObject private var _held = HeldApps.shared
	@State private var _reviewing: HeldApps.Item?

	var body: some View {
		NBNavigationView(String.localized("Needs Review"), displayMode: .inline) {
			List {
				Section {
					ForEach(_held.items) { item in
						if let app = Storage.shared.app(withUuid: item.id) { _row(item, app: app) }
					}
				} footer: {
					VStack(alignment: .leading, spacing: 4) {
						Text(verbatim: .localized("Held apps contain code that can be used for sandbox escapes. Tap one to review it."))
						Text(verbatim: .localized("Skipped apps stay in your Library unsigned."))
					}
				}
			}
			.animation(.smooth, value: _held.items)
			.toolbar {
				NBToolbarButton(String.localized("Done"), style: .text, placement: .topBarTrailing) { _dismiss() }
			}
		}
		.sheet(item: $_reviewing) { item in
			if let app = Storage.shared.app(withUuid: item.id) {
				NavigationStack {
					EscapeScanView(model: _held.scanModel(for: item, app: app), title: app.name ?? "", trustName: app.name, trustBundleIdentifier: app.originalIdentifier ?? app.identifier) { sign in
						if sign { _held.sign(item) }
					}
				}
			}
		}
		.onChange(of: _held.items.isEmpty) { if $0 { _dismiss() } }
	}

	private func _row(_ item: HeldApps.Item, app: AppInfoPresentable) -> some View {
		let isSigning = _held.signing.contains(item.id)

		return HStack(spacing: NBSpacing.row) {
			FRAppIconView(app: app, size: 44)

			VStack(alignment: .leading, spacing: 4) {
				Text(verbatim: app.name ?? String.localized("Unknown"))
					.font(.wasm(.headline))
					.lineLimit(1)
				Text(verbatim: isSigning ? String.localized("Signing") : String.localized("Needs review"))
					.font(.wasm(.subheadline))
					.foregroundStyle(isSigning ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			if isSigning {
				ProgressView()
			} else {
				Button(String.localized("Skip")) { _held.remove(item.id) }
					.font(.wasm(.subheadline).weight(.medium))
					.buttonStyle(.wasmGlass(corner: 12))
			}
		}
		.padding(.vertical, 4)
		.contentShape(Rectangle())
		.onTapGesture { if !isSigning { _reviewing = item } }
		.accessibilityElement(children: .contain)
	}
}

struct HeldAppsPill: View {
	@ObservedObject private var _held = HeldApps.shared

	var body: some View {
		let pending = _held.pending

		ZStack {
			if !_held.isPresented, let first = pending.first, let app = Storage.shared.app(withUuid: first.id) {
				StatusPill(
					app: app,
					title: pending.count == 1 ? app.name ?? String.localized("App") : String.localized("%lld Apps", arguments: pending.count),
					subtitle: .localized("Needs review"),
					tint: .orange
				) { _held.isPresented = true }
			}
		}
		.animation(.spring(response: 0.4, dampingFraction: 0.85), value: _held.isPresented || pending.isEmpty)
		.sheet(isPresented: $_held.isPresented) { HeldAppsView() }
	}
}
