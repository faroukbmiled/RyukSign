//
//  DownloadLiveActivity.swift
//  RyukSignWidgetExtension
//

import ActivityKit
import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Intents
@available(iOS 17.0, *)
struct PauseDownloadsIntent: LiveActivityIntent {
	static var title: LocalizedStringResource = "Pause Downloads"

	func perform() async throws -> some IntentResult {
		NotificationCenter.default.post(name: NSNotification.Name("PauseDownloads"), object: nil)
		return .result()
	}
}

@available(iOS 17.0, *)
struct ResumeDownloadsIntent: LiveActivityIntent {
	static var title: LocalizedStringResource = "Resume Downloads"

	func perform() async throws -> some IntentResult {
		NotificationCenter.default.post(name: NSNotification.Name("ResumeDownloads"), object: nil)
		return .result()
	}
}

// MARK: - Activity
struct DownloadLiveActivity: Widget {
	/// The title sits below the camera, this lines the sides up with it
	private static let _drop: CGFloat = 17

	var body: some WidgetConfiguration {
		ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
			DownloadBanner(state: context.state, isStale: context.isStale)
				.environment(\.colorScheme, .dark)
				.activityBackgroundTint(.black.opacity(0.3))
				.activitySystemActionForegroundColor(.white)
				.widgetURL(context.attributes.link)
		} dynamicIsland: { context in
			let state = context.state
			let tint = state.accent
			return DynamicIsland {
				DynamicIslandExpandedRegion(.leading) {
					DownloadTile(state: state, tint: tint).padding(.leading, 4).padding(.top, Self._drop)
				}
				DynamicIslandExpandedRegion(.center) {
					DownloadTitle(state: state, tint: tint).frame(maxWidth: .infinity, alignment: .leading)
				}
				DynamicIslandExpandedRegion(.trailing) {
					DownloadControl(state: state, tint: tint).padding(.trailing, 4).padding(.top, Self._drop)
				}
				DynamicIslandExpandedRegion(.bottom) {
					DownloadProgress(state: state, tint: tint, isStale: context.isStale)
						// Without the text below it the bar sits where the corners start
						.padding(.horizontal, state.bytes == nil ? 14 : 4)
						.padding(.bottom, state.showsProgress && state.bytes == nil ? 8 : 0)
						.padding(.top, 6)
				}
			} compactLeading: {
				DownloadRing(state: state, tint: tint, size: 23, lineWidth: 2.5)
			} compactTrailing: {
				DownloadShortStatus(state: state, tint: tint)
			} minimal: {
				DownloadRing(state: state, tint: tint, size: 23, lineWidth: 2.5)
			}
			.widgetURL(context.attributes.link)
			.keylineTint(tint)
		}
	}
}

// MARK: - Lock Screen
private struct DownloadBanner: View {
	let state: DownloadActivityAttributes.ContentState
	let isStale: Bool

	var body: some View {
		let tint = state.accent
		VStack(spacing: 14) {
			HStack(spacing: 12) {
				DownloadTile(state: state, tint: tint)
				DownloadTitle(state: state, tint: tint)
				Spacer(minLength: 0)
				DownloadControl(state: state, tint: tint)
			}
			DownloadProgress(state: state, tint: tint, isStale: isStale)
		}
		.padding(16)
	}
}

// MARK: - Parts
private struct DownloadTile: View {
	let state: DownloadActivityAttributes.ContentState
	let tint: Color

	var body: some View {
		if let icon = state.appIcon {
			WidgetAppIcon(name: "", data: icon, size: 44)
		} else {
			Image(systemName: state.icon)
				.font(.system(size: 19, weight: .bold))
				.foregroundStyle(tint)
				.frame(width: 44, height: 44)
				.background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
		}
	}
}

private struct DownloadTitle: View {
	let state: DownloadActivityAttributes.ContentState
	let tint: Color

	private var _status: String {
		let label = state.label
		return state.totalDownloads > 1 && state.resolvedPhase != .completed ? "\(label) · \(state.currentDownload)/\(state.totalDownloads)" : label
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(state.appNames.isEmpty ? String(localized: "Downloads") : state.appNames.joined(separator: ", "))
				.font(.headline)
			Text(_status)
				.font(.subheadline.weight(.medium))
				.foregroundStyle(tint)
				.monospacedDigit()
		}
		.lineLimit(1)
	}
}

/// Pauses and resumes where buttons work, shows the percentage where they don't
private struct DownloadControl: View {
	let state: DownloadActivityAttributes.ContentState
	let tint: Color

	var body: some View {
		if #available(iOS 17.0, *), state.resolvedPhase == .paused {
			Button(intent: ResumeDownloadsIntent()) { _face("play.fill") }.buttonStyle(.plain)
		} else if #available(iOS 17.0, *), state.resolvedPhase == .downloading {
			Button(intent: PauseDownloadsIntent()) { _face("pause.fill") }.buttonStyle(.plain)
		} else if state.showsProgress {
			Text(state.percent)
				.font(.system(.title3, design: .rounded).bold())
				.foregroundStyle(tint)
				.monospacedDigit()
				.fixedSize()
				.frame(height: 44)
		} else if state.appIcon != nil {
			_face(state.icon)
		}
	}

	private func _face(_ symbol: String) -> some View {
		Image(systemName: symbol)
			.font(.system(size: 17, weight: .bold))
			.foregroundStyle(tint)
			.frame(width: 44, height: 44)
			.background(tint.opacity(0.18), in: Circle())
	}
}

private struct DownloadProgress: View {
	let state: DownloadActivityAttributes.ContentState
	let tint: Color
	let isStale: Bool

	var body: some View {
		if state.showsProgress {
			VStack(spacing: 7) {
				_bar
				if let bytes = state.bytes {
					HStack(spacing: 8) {
						Text(bytes)
						Spacer(minLength: 0)
						if let details = _details { Text(details) }
					}
					.font(.footnote)
					.foregroundStyle(.secondary)
					.monospacedDigit()
					.lineLimit(1)
					.minimumScaleFactor(0.8)
				}
			}
		}
	}

	/// Without a button the percentage takes its place
	private var _details: String? {
		if #available(iOS 17.0, *) { state.remaining ?? state.percent } else { state.remaining }
	}

	@ViewBuilder
	private var _bar: some View {
		if let range = state.range, !isStale {
			// Keeps moving between updates
			ProgressView(timerInterval: range, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
				.tint(tint)
		} else {
			ProgressView(value: state.progress).tint(tint)
		}
	}
}

private struct DownloadRing: View {
	let state: DownloadActivityAttributes.ContentState
	let tint: Color
	let size: CGFloat
	let lineWidth: CGFloat

	var body: some View {
		if state.showsProgress || state.resolvedPhase == .completed {
			ZStack {
				Circle().stroke(tint.opacity(0.25), lineWidth: lineWidth)
				Circle()
					.trim(from: 0, to: state.progress)
					.stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
					.rotationEffect(.degrees(-90))
				// The signature is too wide to fit
				Image(systemName: state.resolvedPhase == .signing ? "pencil" : state.icon)
					.font(.system(size: size * 0.46, weight: .bold))
					.foregroundStyle(tint)
			}
			.padding(lineWidth / 2)
			.frame(width: size, height: size)
		} else {
			Image(systemName: state.icon)
				.font(.system(size: size * 0.7, weight: .semibold))
				.foregroundStyle(tint)
				.frame(height: size)
		}
	}
}

private struct DownloadShortStatus: View {
	let state: DownloadActivityAttributes.ContentState
	let tint: Color

	private var _text: String {
		if state.showsProgress { return state.percent }
		return state.needsReview == true ? String(localized: "Review") : state.label
	}

	var body: some View {
		Group {
			// Some languages need a whole sentence
			if _text.count <= 12 { Text(_text) } else { Image(systemName: "ellipsis") }
		}
		.font(.system(size: 14, weight: .semibold, design: .rounded))
		.foregroundStyle(tint)
		.monospacedDigit()
		.lineLimit(1)
		.minimumScaleFactor(0.7)
		.frame(maxWidth: 64)
		.fixedSize(horizontal: true, vertical: false)
	}
}

// MARK: - State
private extension DownloadActivityAttributes {
	/// Whatever is being signed or installed is already open in the app
	var link: URL? { isJob == true ? nil : WidgetLink.downloads }
}

private extension DownloadActivityAttributes.ContentState {
	var progress: Double { resolvedPhase == .completed ? 1 : min(max(overallProgress, 0), 1) }
	var percent: String { progress.formatted(.percent.precision(.fractionLength(0))) }

	var icon: String { needsReview == true ? "exclamationmark.shield.fill" : resolvedPhase.icon }
	var label: String { needsReview == true ? String(localized: "Needs review") : resolvedPhase.label }

	/// Only there when the certificate allows an app group
	var appIcon: Data? {
		guard totalDownloads == 1, let name = appNames.first else { return nil }
		return WidgetSnapshot.load()?.downloads.first { $0.name == name }?.icon
	}

	/// Signing only knows how many apps are done, and imports before it know nothing yet
	var showsProgress: Bool {
		switch resolvedPhase {
		case .importing, .installing: overallProgress > 0
		case .signing: totalDownloads > 1 && currentDownload < totalDownloads
		case .completed: false
		default: true
		}
	}

	/// When it would have started and will end at the current speed
	var range: ClosedRange<Date>? {
		guard
			resolvedPhase == .downloading, let end = estimatedCompletionDate, end > lastUpdateTime,
			progress > 0, progress < 1
		else { return nil }
		let left = end.timeIntervalSince(lastUpdateTime)
		return lastUpdateTime.addingTimeInterval(-left * progress / (1 - progress))...end
	}

	var bytes: String? {
		guard resolvedPhase == .downloading || resolvedPhase == .paused, totalBytesExpected > 1 else { return nil }
		let format = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .binary) }
		return "\(format(totalBytesDownloaded)) / \(format(totalBytesExpected))"
	}

	/// Speed and time left as plain text, a running timer takes the whole row
	var remaining: String? {
		guard resolvedPhase == .downloading, bytesPerSecond > 0 else { return nil }
		let speed = ByteCountFormatter.string(fromByteCount: bytesPerSecond, countStyle: .binary) + "/s"
		guard let end = estimatedCompletionDate, end > lastUpdateTime else { return speed }
		let formatter = DateComponentsFormatter()
		formatter.unitsStyle = .abbreviated
		formatter.maximumUnitCount = 2
		formatter.allowedUnits = [.hour, .minute, .second]
		guard let left = formatter.string(from: min(max(end.timeIntervalSince(lastUpdateTime), 1), 86_400)) else { return speed }
		return "\(speed) · \(String(localized: "\(left) left"))"
	}

	var accent: Color {
		switch resolvedPhase {
		case .queued: .secondary
		case .downloading, .importing, .signing, .installing: _appTint
		case .paused: .orange
		case .completed: needsReview == true ? .orange : .green
		}
	}

	/// Lifted when it's too dark to read, the background always is
	private var _appTint: Color {
		guard let tint, tint.count == 3 else { return .blue }
		let luminance = 0.299 * tint[0] + 0.587 * tint[1] + 0.114 * tint[2]
		let mixed = tint.map { $0 + (1 - $0) * max(0, 0.5 - luminance) }
		return Color(red: mixed[0], green: mixed[1], blue: mixed[2])
	}
}

private extension DownloadPhase {
	var label: String {
		switch self {
		case .queued: String(localized: "Queued")
		case .downloading: String(localized: "Downloading")
		case .paused: String(localized: "Paused")
		case .importing: String(localized: "Importing")
		case .signing: String(localized: "Signing")
		case .installing: String(localized: "Installing")
		case .completed: String(localized: "Done")
		}
	}
}
