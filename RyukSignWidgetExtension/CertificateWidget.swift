//
//  CertificateWidget.swift
//  RyukSignWidgetExtension
//
//  Created by Ryuk
//

import SwiftUI
import WidgetKit

struct CertificateWidget: Widget {
	private var _families: [WidgetFamily] {
		[.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline]
	}

	var body: some WidgetConfiguration {
		StaticConfiguration(kind: "certificate", provider: SnapshotProvider()) { entry in
			CertificateWidgetView(status: CertificateStatus(entry))
				.widgetSurface()
				.widgetURL(WidgetLink.certificates)
		}
		.configurationDisplayName("Certificate")
		.description("How long your certificate lasts.")
		.supportedFamilies(_families)
	}
}

struct CertificateStatus {
	let certificate: WidgetSnapshot.Certificate?
	let days: Int
	let isDead: Bool

	init(_ entry: SnapshotEntry) {
		certificate = entry.snapshot.certificate
		days = certificate?.daysLeft(at: entry.date) ?? 0
		isDead = certificate.map { $0.isRevoked || $0.expiration <= entry.date } ?? false
	}

	var tint: Color {
		switch days {
		case _ where certificate == nil: .secondary
		case _ where isDead: .red
		case ..<14: .red
		case ..<30: .orange
		case ..<60: .yellow
		default: .green
		}
	}

	var title: LocalizedStringKey {
		guard let certificate else { return "No Certificate" }
		return certificate.isRevoked ? "Revoked" : isDead ? "Expired" : "Days Left"
	}

	/// Certificates last a year
	var fraction: Double { isDead ? 1 : min(1, Double(days) / 365) }
}

struct CertificateRing: View {
	let status: CertificateStatus

	var body: some View {
		ZStack {
			Circle().stroke(status.tint.opacity(0.2), lineWidth: 9)
			Circle()
				.trim(from: 0, to: status.fraction)
				.stroke(status.tint, style: StrokeStyle(lineWidth: 9, lineCap: .round))
				.rotationEffect(.degrees(-90))
				.widgetAccentable()
			if status.isDead {
				Image(systemName: "xmark").font(.system(size: 24, weight: .bold)).foregroundStyle(status.tint)
			} else {
				Text(verbatim: status.certificate == nil ? "–" : "\(status.days)")
					.font(.system(size: 30, weight: .bold, design: .rounded))
					.minimumScaleFactor(0.5)
					.lineLimit(1)
					.padding(.horizontal, 8)
			}
		}
		.padding(4.5)
	}
}

private struct CertificateWidgetView: View {
	let status: CertificateStatus
	@Environment(\.widgetFamily) private var _family

	var body: some View {
		switch _family {
		case .accessoryCircular: _circular
		case .accessoryRectangular: _rectangular
		case .accessoryInline: _inline
		case .systemMedium: _medium
		default: _small
		}
	}

	private var _title: some View {
		Text(status.title)
			.font(.footnote.weight(.semibold))
			.foregroundStyle(status.isDead ? AnyShapeStyle(status.tint) : AnyShapeStyle(.secondary))
			.lineLimit(1)
			.minimumScaleFactor(0.8)
	}

	private var _small: some View {
		VStack(spacing: 10) {
			CertificateRing(status: status)
			_title
		}
	}

	private var _medium: some View {
		HStack(spacing: 20) {
			CertificateRing(status: status).aspectRatio(1, contentMode: .fit)
			VStack(alignment: .leading, spacing: 4) {
				if let certificate = status.certificate {
					_title
					Text(certificate.name)
						.font(.headline)
						.lineLimit(2)
					Text(certificate.expiration, format: .dateTime.day().month().year())
						.font(.subheadline)
						.foregroundStyle(.secondary)
				} else {
					Text("No Certificate").font(.headline)
					Text("Open RyukSign to update this widget.")
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
	}

	private var _circular: some View {
		Gauge(value: status.fraction) {
			Image(systemName: "checkmark.seal")
		} currentValueLabel: {
			if status.isDead {
				Image(systemName: "xmark")
			} else {
				Text(verbatim: status.certificate == nil ? "–" : "\(status.days)")
			}
		}
		.gaugeStyle(.accessoryCircularCapacity)
	}

	private var _rectangular: some View {
		VStack(alignment: .leading, spacing: 1) {
			Label("Certificate", systemImage: "checkmark.seal.fill").font(.headline).widgetAccentable()
			if let certificate = status.certificate {
				Text(certificate.name).lineLimit(1)
				HStack(spacing: 4) {
					Text(status.title)
					if !status.isDead { Text(verbatim: "\(status.days)").monospacedDigit().fontWeight(.semibold) }
				}
				.foregroundStyle(.secondary)
			} else {
				Text("No Certificate")
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	private var _inline: some View {
		Label {
			if status.isDead || status.certificate == nil {
				Text(status.title)
			} else {
				Text(status.title) + Text(verbatim: ": \(status.days)")
			}
		} icon: {
			Image(systemName: "checkmark.seal")
		}
	}
}
