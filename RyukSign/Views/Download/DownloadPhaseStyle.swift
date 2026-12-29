//
//  DownloadPhaseStyle.swift
//  RyukSign
//
//  Created by Ryuk on 24.08.2026.
//

import SwiftUI
import NimbleExtensions

extension DownloadPhase {
	var tint: Color {
		switch self {
		case .queued: return .secondary
		case .downloading: return .accentColor
		case .paused: return .orange
		case .importing, .signing, .installing: return .userTintDeep
		case .completed: return .green
		}
	}

	var gradient: LinearGradient {
		LinearGradient(colors: [tint.opacity(0.8), tint], startPoint: .leading, endPoint: .trailing)
	}

	var title: String {
		switch self {
		case .queued: return .localized("Queued")
		case .downloading: return .localized("Downloading")
		case .paused: return .localized("Paused")
		case .importing: return .localized("Importing")
		case .signing: return .localized("Signing")
		case .installing: return .localized("Installing")
		case .completed: return .localized("Completed")
		}
	}
}

extension DownloadPhase {
	var processingDetail: String? {
		switch self {
		case .importing: return .localized("Unpacking...")
		case .signing: return .localized("Signing...")
		default: return nil
		}
	}
}

extension Download {
	var canCancel: Bool {
		switch phase {
		case .queued, .downloading, .paused: return true
		case .importing, .signing, .installing, .completed: return false
		}
	}
}

extension DownloadProgressSummary {
	var title: String { phase.title }

	var detail: String {
		var parts: [String] = []
		if downloadingCount > 0 { parts.append(String.localized("%lld downloading", arguments: downloadingCount)) }
		if pausedCount > 0 { parts.append(String.localized("%lld paused", arguments: pausedCount)) }
		if importingCount > 0 { parts.append(String.localized("%lld importing", arguments: importingCount)) }
		if signingCount > 0 { parts.append(String.localized("%lld signing", arguments: signingCount)) }
		return parts.isEmpty ? String.localized("Preparing...") : parts.joined(separator: ", ")
	}
}

struct DownloadPhaseBar: View {
	let phase: DownloadPhase
	let progress: Double
	var height: CGFloat = 6

	var body: some View {
		GeometryReader { geometry in
			ZStack(alignment: .leading) {
				RoundedRectangle(cornerRadius: height / 2)
					.frame(height: height)
					.foregroundColor(Color(uiColor: .quaternarySystemFill))

				RoundedRectangle(cornerRadius: height / 2)
					.frame(width: geometry.size.width * min(max(progress, 0), 1), height: height)
					.foregroundStyle(phase.gradient)
					.animation(.easeOut(duration: 0.3), value: progress)
					.animation(.easeInOut(duration: 0.25), value: phase)
			}
		}
		.frame(height: height)
	}
}

struct DownloadPhaseRing: View {
	let tint: Color
	let progress: Double
	var isWaiting = false
	var size: CGFloat = 28
	var lineWidth: CGFloat = 3

	@Environment(\.accessibilityReduceMotion) private var _reducesMotion

	private var _stroke: StrokeStyle { StrokeStyle(lineWidth: lineWidth, lineCap: .round) }

	var body: some View {
		ZStack {
			Circle().stroke(tint.opacity(0.18), lineWidth: lineWidth)
			if isWaiting, !_reducesMotion {
				TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
					Circle()
						.trim(from: 0, to: 0.28)
						.stroke(tint, style: _stroke)
						.rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360))
				}
				.transition(.opacity)
			} else {
				Circle()
					.trim(from: 0, to: min(max(progress, 0), 1))
					.stroke(tint, style: _stroke)
					.rotationEffect(.degrees(-90))
					.animation(.smooth, value: progress)
			}
		}
		.padding(lineWidth / 2)
		.frame(width: size, height: size)
	}
}

extension DownloadPhaseRing {
	init(phase: DownloadPhase, progress: Double, size: CGFloat = 28, lineWidth: CGFloat = 3) {
		self.init(tint: phase.tint, progress: progress, isWaiting: phase == .signing, size: size, lineWidth: lineWidth)
	}
}
