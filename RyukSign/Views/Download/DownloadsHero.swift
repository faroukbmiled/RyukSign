//
//  DownloadsHero.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import Combine
import NimbleViews

/// Everything that's running, summed up
struct DownloadsHero: View {
	let downloads: [Download]

	@StateObject private var _model = DownloadsSummaryModel()
	@StateObject private var _speed = SpeedHistory()

	private var _summary: DownloadProgressSummary { _model.summary }
	private var _isPaused: Bool { _summary.phase == .paused }

	private var _details: String {
		var parts: [String] = []
		if _model.bytesExpected > 0 {
			parts.append("\(_model.bytesDownloaded.formattedByteCount) / \(_model.bytesExpected.formattedByteCount)")
		}
		let left = _model.bytesExpected - _model.bytesDownloaded
		if _summary.phase == .downloading, _speed.current > 0, left > 0 {
			parts.append(DownloadTime.left(Double(left) / Double(_speed.current)))
		}
		return parts.isEmpty ? _summary.detail : parts.joined(separator: " · ")
	}

	var body: some View {
		VStack(spacing: 16) {
			HStack(spacing: 16) {
				ZStack {
					DownloadPhaseRing(phase: _summary.phase, progress: _summary.progress, size: 74, lineWidth: 7)
					Text(_summary.progress, format: .percent.precision(.fractionLength(0)))
						.font(.wasm(size: 17, weight: .bold))
						.monospacedDigit()
						.contentTransition(.numericText())
				}
				VStack(alignment: .leading, spacing: 3) {
					Text(_summary.phase == .downloading && _speed.current > 0 ? "\(_speed.current.formattedByteCount)/s" : _summary.title)
						.font(.wasm(.title2).weight(.bold))
						.monospacedDigit()
						.contentTransition(.numericText())
					Text(_summary.detail)
						.font(.wasm(.subheadline))
						.foregroundStyle(.secondary)
					Text(_details)
						.font(.wasm(.footnote))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
				.lineLimit(1)
				.minimumScaleFactor(0.75)
				Spacer(minLength: 0)
			}

			HStack(spacing: 10) {
				_button(
					_isPaused ? String.localized("Resume All") : String.localized("Pause All"),
					systemImage: _isPaused ? "play.fill" : "pause.fill",
					tint: .accentColor,
					isEnabled: _summary.pausedCount + _summary.downloadingCount > 0
				) {
					_isPaused ? DownloadManager.shared.resumeAllDownloads() : DownloadManager.shared.pauseAllDownloads()
				}
				_button(String.localized("Cancel All"), systemImage: "xmark", tint: .red, isEnabled: downloads.contains(where: \.canCancel)) {
					Confirmation.cancelDownloads.ask(String.localized("Cancel All"), button: .localized("Proceed")) {
						downloads.filter(\.canCancel).forEach(DownloadManager.shared.cancelDownload)
					}
				}
			}
		}
		.padding(16)
		.background {
			ZStack(alignment: .bottom) {
				Color(.secondarySystemBackground)
				SpeedCurve(samples: _speed.samples)
					.fill(LinearGradient(colors: [_summary.phase.tint.opacity(0.28), _summary.phase.tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
					.frame(height: 90)
					.opacity(_summary.phase == .downloading ? 1 : 0)
					.animation(.linear(duration: 1), value: _speed.samples)
			}
			.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
		}
		.task(id: downloads.map(\.id)) { _model.bind(to: downloads) }
	}

	private func _button(_ title: String, systemImage: String, tint: Color, isEnabled: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			HStack(spacing: 7) {
				Image(systemName: systemImage).imageScale(.small)
				Text(title).lineLimit(1)
			}
			.font(.wasm(.subheadline).weight(.semibold))
			.minimumScaleFactor(0.8)
			.foregroundStyle(tint)
			.frame(maxWidth: .infinity)
			.frame(height: 38)
			.background(tint.opacity(0.14), in: Capsule())
			.contentShape(Capsule())
		}
		.buttonStyle(.plain)
		.disabled(!isEnabled)
		.opacity(isEnabled ? 1 : 0.4)
	}
}

@MainActor
private final class SpeedHistory: ObservableObject {
	private static let _capacity = 40

	@Published private(set) var samples = [Double](repeating: 0, count: _capacity)
	private(set) var current: Int64 = 0

	private var _timer: AnyCancellable?

	init() {
		_timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] _ in
			guard let self else { return }
			current = DownloadManager.shared.currentDownloadSpeed
			// Idle: publishing a fresh all-zero curve every
			// second re-rendered the hero forever.
			guard current != 0 || samples.contains(where: { $0 > 0.5 }) else { return }
			samples = samples.dropFirst() + [(samples.last ?? 0) * 0.6 + Double(current) * 0.4]
		}
	}
}

private struct SpeedCurve: Shape {
	var samples: [Double]

	func path(in rect: CGRect) -> Path {
		let peak = max(samples.max() ?? 0, 1)
		let points = samples.enumerated().map { index, value in
			CGPoint(x: rect.width * CGFloat(index) / CGFloat(max(samples.count - 1, 1)), y: rect.maxY - rect.height * 0.9 * CGFloat(value / peak))
		}
		var path = Path()
		path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
		guard let first = points.first else { return path }
		path.addLine(to: first)
		for (a, b) in zip(points, points.dropFirst()) {
			let middle = (a.x + b.x) / 2
			path.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
		}
		path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
		path.closeSubpath()
		return path
	}
}

enum DownloadTime {
	private static let _formatter: DateComponentsFormatter = {
		let formatter = DateComponentsFormatter()
		formatter.unitsStyle = .abbreviated
		formatter.maximumUnitCount = 2
		formatter.allowedUnits = [.hour, .minute, .second]
		return formatter
	}()

	static func left(_ seconds: TimeInterval) -> String {
		String.localized("%@ left", arguments: _formatter.string(from: min(max(seconds, 1), 86_400)) ?? "")
	}
}
