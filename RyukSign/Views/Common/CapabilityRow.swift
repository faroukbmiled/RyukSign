//
//  CapabilityRow.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct CapabilityRow: View {
	let capability: Capability
	let status: CapabilityCheck.Status
	var caption: String?
	var detail: String?

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: _icon)
				.foregroundStyle(_tint)
				.imageScale(.large)

			VStack(alignment: .leading, spacing: 2) {
				Text(capability.name)
					.foregroundStyle(status == .unsupported ? .secondary : .primary)
				if case .limited(let values) = status {
					ForEach(values, id: \.self) { _caption($0).foregroundStyle(.orange) }
				}
				if let caption = caption ?? (capability.name == capability.id ? nil : capability.id) {
					_caption(caption)
				}
			}

			if let detail {
				Spacer(minLength: 8)
				Text(detail)
					.font(.footnote)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
		}
		.accessibilityElement(children: .combine)
		.accessibilityValue(status.title)
		.copyableText(capability.id)
	}

	private func _caption(_ text: String) -> some View {
		Text(text)
			.font(.caption)
			.foregroundStyle(.secondary)
			.lineLimit(1)
			.truncationMode(.middle)
	}

	private var _icon: String {
		switch status {
		case .supported: "checkmark.circle.fill"
		case .limited: "exclamationmark.circle.fill"
		case .unsupported: "xmark.circle"
		}
	}

	private var _tint: AnyShapeStyle {
		switch status {
		case .supported: AnyShapeStyle(.green)
		case .limited: AnyShapeStyle(.orange)
		case .unsupported: AnyShapeStyle(.tertiary)
		}
	}
}

extension CapabilityCheck.Status {
	var title: String {
		switch self {
		case .supported: .localized("Supported")
		case .limited: .localized("Limited")
		case .unsupported: .localized("Unsupported")
		}
	}
}
