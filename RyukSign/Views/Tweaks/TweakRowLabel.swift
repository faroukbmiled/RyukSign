//
//  TweakRowLabel.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews
import NimbleExtensions

struct TweakRowLabel: View {
	let tweak: ManagedTweak

	private var _subtitle: String {
		guard let version = tweak.activeVersion else { return "" }
		return [
			version.label,
			version.components.count > 1 ? String.localized("%lld files", arguments: version.components.count) : nil,
			version.fileSize.formattedFileSize,
			tweak.versions.count > 1 ? String.localized("%lld versions", arguments: tweak.versions.count) : nil
		]
		.compactMap { $0 }
		.joined(separator: " • ")
	}

	private var _status: (title: String, systemImage: String)? {
		guard tweak.isEnabled else { return (String.localized("Disabled"), "pause.circle.fill") }
		let count = tweak.autoInjectBundleIds.count
		if tweak.injectByDefault {
			return (count == 0 ? String.localized("Every app") : String.localized("Every app except %lld", arguments: count), "bolt.circle.fill")
		}
		return count == 0 ? nil : (String.localized("%lld Apps", arguments: count), "bolt.circle.fill")
	}

	var body: some View {
		HStack(spacing: NBSpacing.row) {
			Image(systemName: tweak.activeVersion?.fileType.systemImage ?? TabEnum.tweaks.icon)
				.font(.wasm(size: 20, weight: .medium))
				.foregroundStyle(.tint)
				.frame(width: 46, height: 46)
				.background(Color.accentColor.opacity(0.2), in: RoundedRectangle(cornerRadius: Image.appIconCornerRadius(46), style: .continuous))

			VStack(alignment: .leading, spacing: 3) {
				Text(tweak.name)
					.font(.wasm(.headline))
				Text(_subtitle)
					.font(.wasm(.subheadline))
					.foregroundStyle(.secondary)
				if let status = _status {
					Label(status.title, systemImage: status.systemImage)
						.labelStyle(_StatusLabelStyle())
						.foregroundStyle(tweak.isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
				}
			}
			.lineLimit(1)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.foregroundStyle(Color.primary)
		.opacity(tweak.isEnabled ? 1 : 0.55)
	}
}

private struct _StatusLabelStyle: LabelStyle {
	func makeBody(configuration: Configuration) -> some View {
		HStack(spacing: 4) {
			configuration.icon
			configuration.title
		}
		.font(.wasm(.caption).weight(.semibold))
	}
}
