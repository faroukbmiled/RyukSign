//
//  DownloadBubbleView.swift
//  RyukSign
//
//  Created by Ryuk on 13.10.2025.
//

import SwiftUI

enum DownloadBubble {
	static let sizeKey = "RyukSign.downloadBubbleSize"
	static let defaultSize = 51.0
	static let sizes = 40.0...72.0
}

struct DownloadBubbleOverlay: View {
	@ObservedObject private var _manager = DownloadManager.shared
	@ObservedObject private var _navigator = DownloadsNavigator.shared
	@StateObject private var _model = DownloadsSummaryModel()
	@AppStorage(DownloadBubble.sizeKey) private var _size = DownloadBubble.defaultSize

	@State private var _isOpen = false
	@State private var _isSelfUpdateCardShown = false
	@State private var _afterClose: (() -> Void)?
	@State private var _isDone = false
	@State private var _last: [Download] = []
	/// What was running when the button was put away, it's back with anything new
	@State private var _dismissed: Set<String> = []

	private var _ids: Set<String> {
		Set(_manager.downloads.map(\.id) + _manager.failedDownloads.map(\.id))
	}

	private var _isShown: Bool {
		// While the download card or a self-update card is
		// open the bubble must be gone: it floats in the
		// window above the app, so over the update card it
		// read as a second stacked card (ring clipped at
		// the trailing edge, over the progress rows). The
		// update card reports through SelfUpdateManager, so
		// every presentation surface is covered, and closing
		// or hiding it restores the bubble as it was.
		!_isOpen && !_isSelfUpdateCardShown && !_navigator.isPageVisible && (_isDone || !_ids.isSubset(of: _dismissed))
	}

	private var _face: DownloadBubbleFace.State {
		if !_manager.downloads.isEmpty { return .running(_model.summary, count: _manager.downloads.count) }
		return _isDone || _manager.failedDownloads.isEmpty ? .done : .failed(_manager.failedDownloads.count)
	}

	var body: some View {
		FloatingButton(
			isShown: _isShown,
			size: _size,
			trailingClearance: 0,
			title: .localized("Downloads"),
			onOpen: { _isOpen = true },
			onDismiss: { _dismissed = _ids; _isDone = false }
		) {
			DownloadBubbleFace(state: _face, size: _size)
		}
		.ignoresSafeArea()
		.onReceive(_manager.$downloads, perform: _update)
		// Only this one flag, not the whole manager: update
		// progress ticks must not re-render the bubble.
		.onReceive(SelfUpdateManager.shared.$isCardShown) {
			_isSelfUpdateCardShown = $0
		}
		.bottomCard(isPresented: $_isOpen, onDismiss: _closed) {
			DownloadMenu(isPresented: $_isOpen, afterClose: $_afterClose)
		}
		.allowsHitTesting(false)
	}

	private func _update(_ downloads: [Download]) {
		// Cancelled ones never finished unpacking
		let hasFinished = downloads.isEmpty && !_last.isEmpty && _last.allSatisfy { $0.unpackageProgress >= 1 }
		_last = downloads
		_model.bind(to: downloads)
		_dismissed.formIntersection(downloads.map(\.id) + _manager.failedDownloads.map(\.id))

		guard hasFinished, _manager.failedDownloads.isEmpty else { return _isDone = false }
		_isDone = true
		DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { _isDone = false }
	}

	private func _closed() {
		_afterClose?()
		_afterClose = nil
	}
}

struct DownloadBubbleFace: View {
	enum State: Equatable {
		case running(DownloadProgressSummary, count: Int)
		case failed(Int)
		case done
	}

	let state: State
	let size: CGFloat
	/// Follows the state with a delay, quick downloads would flash through every symbol otherwise
	@SwiftUI.State private var _look: Look?

	private struct Look: Equatable {
		var symbol: String
		var tint: Color
	}

	private var _target: Look {
		switch state {
		case .running(let summary, _):
			// Monochrome like every button — white glass +
			// black ink in dark mode, black glass + white
			// ink in light. Colour is status only.
			Look(symbol: summary.phase == .queued ? "arrow.down" : summary.phase.icon, tint: summary.phase == .paused ? .orange : .wasmAction)
		case .failed: Look(symbol: "exclamationmark", tint: .red)
		case .done: Look(symbol: "checkmark", tint: .green)
		}
	}

	/// How the last run ended never shows on a new one
	private var _shownLook: Look {
		guard let _look else { return _target }
		if case .running = state, ["checkmark", "exclamationmark"].contains(_look.symbol) { return _target }
		return _look
	}

	/// Stays full while a download is unpacked and signed, so it never starts over
	private var _progress: Double {
		guard case .running(let summary, _) = state else { return 1 }
		return summary.phase.isProcessing && !summary.isLocal ? 1 : summary.progress
	}

	private var _percent: Int? {
		guard case .running(let summary, _) = state, summary.phase == .queued || summary.phase == .downloading else { return nil }
		return Int(summary.progress * 100)
	}

	private var _scale: CGFloat { size / DownloadBubble.defaultSize }

	private var _badge: Int {
		switch state {
		case .running(_, let count), .failed(let count): count
		case .done: 0
		}
	}

	/// Radius of the progress ring's centreline.
	private var _ringRadius: CGFloat { size / 2 - 5.5 * _scale }

	var body: some View {
		ZStack {
			// A whisper of light across the top of the
			// glass — static gradient, no live blur of
			// our own, so dragging stays free.
			Circle()
				.fill(LinearGradient(
					colors: [.white.opacity(0.38), .white.opacity(0.05), .clear],
					startPoint: .top, endPoint: .center
				))
				.padding(1)
			Circle()
				.stroke(Color.wasmAction.opacity(0.13), lineWidth: 2.6 * _scale)
				.padding(5.5 * _scale)
			Circle()
				.trim(from: 0, to: max(_progress, 0.03))
				.stroke(
					AngularGradient(
						colors: [_shownLook.tint.opacity(0.45), _shownLook.tint, _shownLook.tint],
						center: .center
					),
					style: StrokeStyle(lineWidth: 2.6 * _scale, lineCap: .round)
				)
				.rotationEffect(.degrees(-90))
				.padding(5.5 * _scale)
			// Bright head on the arc, like a bead of light
			// travelling the ring.
			if case .running = state, _progress > 0.03, _progress < 0.97 {
				Circle()
					.fill(_shownLook.tint)
					.frame(width: 5 * _scale, height: 5 * _scale)
					.overlay(Circle().stroke(Color.wasmGlassSurface, lineWidth: 1.2 * _scale))
					.offset(
						x: _ringRadius * cos((_progress * 360 - 90) * .pi / 180),
						y: _ringRadius * sin((_progress * 360 - 90) * .pi / 180)
					)
			}
			if let _percent, _shownLook.symbol == "arrow.down" {
				VStack(spacing: -1 * _scale) {
					HStack(alignment: .firstTextBaseline, spacing: 0.5) {
						Text(verbatim: "\(_percent)")
							.font(.wasm(size: 14 * _scale, weight: .bold).monospacedDigit())
						Text(verbatim: "%")
							.font(.wasm(size: 8 * _scale, weight: .bold))
							.opacity(0.55)
					}
					.foregroundStyle(Color.wasmAction)
					Image(systemName: "arrow.down")
						.font(.wasm(size: 7 * _scale, weight: .heavy))
						.foregroundStyle(_shownLook.tint.opacity(0.6))
				}
				.transaction { $0.animation = nil }
			} else {
				Image(systemName: _shownLook.symbol)
					.font(.wasm(size: 15 * _scale, weight: .bold))
					.foregroundStyle(_shownLook.tint)
					.id(_shownLook.symbol)
			}
		}
		.frame(width: size, height: size)
		// Real clear Liquid Glass, inverted white/black
		// like every button. Non-interactive: UIKit owns
		// the tap and the drag, the glass just shines.
		.modifier(ClearGlassCircle(interactive: false))
		.overlay(alignment: .topTrailing) {
			if _badge > 1 {
				Text(verbatim: "\(_badge)")
					.font(.wasm(size: 10.5, weight: .bold).monospacedDigit())
					.foregroundStyle(Color.wasmGlassSurface)
					.padding(.horizontal, 5)
					.frame(minWidth: 18, minHeight: 18)
					.background(Color.wasmAction, in: Capsule())
					.overlay(Capsule().strokeBorder(Color.wasmGlassSurface.opacity(0.65), lineWidth: 1))
					.offset(x: 3, y: -3)
			}
		}
		.task(id: _target) {
			try? await Task.sleep(for: .milliseconds(250))
			if !Task.isCancelled { _look = _target }
		}
	}
}
