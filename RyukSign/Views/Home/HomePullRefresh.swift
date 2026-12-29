//
//  HomePullRefresh.swift
//  WasmSign
//
//  Custom pull-to-refresh for Home. The native .refreshable
//  spinner inserts itself above the content and shoves the
//  hero (and the bell/profile row inside it) down while it
//  runs. Here the hero/header is counter-offset by exactly
//  the overscroll amount, so it stays pinned in place with
//  its shape untouched and the bell/profile never move; the
//  sections below slide down with the pull, and a clear-glass
//  circle drops in at the top centre — between the bell and
//  the profile, aligned with their row — filling a progress
//  ring as you pull, flipping its arrow when armed, spinning
//  while sources refresh, then ticking done.
//
//  Overscroll is measured without re-rendering Home: the model
//  is a reference box the parent never observes; only the
//  pinned wrapper and the indicator observe it, so a pull
//  invalidates two tiny views, not the whole catalog page.
//  iOS 18+ reads exact scroll geometry; older systems track
//  a zero-height marker at the top of the content.
//

import SwiftUI

@MainActor
final class HomePullRefreshModel: ObservableObject {
	enum Phase: Equatable {
		case idle, pulling, armed, refreshing, done
	}

	/// Pull distance (pt of overscroll) that arms the refresh.
	static let threshold: CGFloat = 76

	@Published private(set) var pull: CGFloat = 0
	@Published private(set) var phase: Phase = .idle

	var progress: CGFloat { min(1, pull / Self.threshold) }

	/// Resting marker position per Home mode (hero/header),
	/// learned from the marker itself on pre-iOS 18 systems.
	private var _markerBaselines: [String: CGFloat] = [:]

	func update(overscroll: CGFloat) {
		let clamped = min(max(overscroll, 0), 140)
		// Sub-half-point jitter must not invalidate anything.
		guard abs(clamped - pull) >= 0.5 || (clamped == 0 && pull != 0) else { return }
		pull = clamped
		// While refreshing/done the pull still drives the pin
		// (the content bounces back under a fixed hero), but
		// the phase belongs to the refresh, not the finger.
		guard phase != .refreshing, phase != .done else { return }
		let next: Phase = clamped <= 2 ? .idle
			: clamped >= Self.threshold ? .armed : .pulling
		if next == .armed, phase != .armed { TelegramHaptics.tap() }
		if next != phase { phase = next }
	}

	/// Pre-iOS 18 fallback: the marker's distance from the top
	/// of the viewport. Its resting value is the smallest
	/// non-negative reading for that mode (rest is the minimum;
	/// overscroll only ever reads larger).
	func update(markerMinY: CGFloat, mode: String) {
		if markerMinY >= 0 {
			let known = _markerBaselines[mode]
			_markerBaselines[mode] = known.map { min($0, markerMinY) } ?? markerMinY
		}
		guard let baseline = _markerBaselines[mode] else { return }
		update(overscroll: markerMinY - baseline)
	}

	/// Finger lifted. Refresh only if the pull was armed;
	/// a short pull just settles back with no work started.
	func release(perform: @escaping () async -> Void) {
		guard phase == .armed else { return }
		_start(perform)
	}

	/// Accessibility / programmatic refresh, no pull needed.
	func forceRefresh(perform: @escaping () async -> Void) {
		guard phase != .refreshing else { return }
		_start(perform)
	}

	private func _start(_ perform: @escaping () async -> Void) {
		phase = .refreshing
		TelegramHaptics.tap()
		Task { [weak self] in
			await perform()
			guard let self, self.phase == .refreshing else { return }
			self.phase = .done
			TelegramHaptics.success()
			try? await Task.sleep(nanoseconds: 900_000_000)
			if self.phase == .done { self.phase = .idle }
		}
	}
}

/// Pins its content against pull overscroll: the scroll view
/// translates everything down by the pull amount, this offsets
/// back up by the same amount, so the hero (shape, artwork,
/// bell, profile) does not move a single point while pulling
/// or while the content bounces back during the refresh.
struct HomePullPinned<Content: View>: View {
	@ObservedObject var model: HomePullRefreshModel
	@ViewBuilder var content: () -> Content

	var body: some View {
		content()
			.offset(y: -model.pull)
	}
}

/// The glass circle at the top centre, aligned with the
/// bell/profile row and never touching their positions.
struct HomePullRefreshIndicator: View {
	@ObservedObject var model: HomePullRefreshModel
	/// Distance from the screen top to the bell/profile row.
	let topPadding: CGFloat
	/// Black over hero artwork (light glass), inverted
	/// action colour over the plain header.
	let onHero: Bool
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion

	private var _tint: Color { onHero ? .black : .wasmAction }
	private var _visible: Bool {
		(model.phase != .idle && model.pull > 6)
			|| model.phase == .refreshing || model.phase == .done
	}

	var body: some View {
		ZStack {
			if _visible {
				ZStack {
					Circle()
						.stroke(_tint.opacity(0.25), lineWidth: 3)
						.frame(width: 30, height: 30)
					if model.phase == .refreshing {
						ProgressView()
							.tint(_tint)
							.scaleEffect(0.85)
					} else {
						Circle()
							.trim(from: 0, to: model.phase == .done ? 1 : max(0.02, model.progress))
							.stroke(model.phase == .done ? Color.green : _tint,
									style: StrokeStyle(lineWidth: 3, lineCap: .round))
							.frame(width: 30, height: 30)
							.rotationEffect(.degrees(-90))
						Image(systemName: model.phase == .done ? "checkmark" : "arrow.down")
							.font(.wasm(size: 15, weight: .bold))
							.foregroundStyle(model.phase == .done ? Color.green : _tint)
							.rotationEffect(.degrees(model.phase == .armed && !_reduceMotion ? 180 : 0))
					}
				}
				.frame(width: 44, height: 44)
				.modifier(ClearGlassCircle(interactive: false, tone: onHero ? .onDark : .adaptive))
				.scaleEffect(_reduceMotion || model.phase == .refreshing || model.phase == .done
					? 1 : 0.65 + 0.35 * model.progress)
				.opacity(model.phase == .refreshing || model.phase == .done
					? 1 : min(1, model.progress * 1.6))
				.offset(y: _reduceMotion || model.phase == .refreshing || model.phase == .done
					? 0 : -8 * (1 - model.progress))
				.transition(.scale(scale: 0.6).combined(with: .opacity))
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.padding(.top, topPadding)
		.allowsHitTesting(false)
		.animation(_reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8),
				   value: model.phase)
		.accessibilityHidden(true)
	}
}

/// Zero-height top marker for pre-iOS 18 overscroll tracking.
/// Its own tiny view: geometry updates re-render only this.
struct HomePullMarker: View {
	let model: HomePullRefreshModel
	let mode: String
	var space: String = "wasmHomeScroll"

	var body: some View {
		GeometryReader { proxy in
			let minY = proxy.frame(in: .named(space)).minY
			Color.clear
				.onAppear { model.update(markerMinY: minY, mode: mode) }
				.onChange(of: minY) { model.update(markerMinY: $0, mode: mode) }
		}
		.frame(height: 0)
		.accessibilityHidden(true)
	}
}

private struct HomePullTracking: ViewModifier {
	let model: HomePullRefreshModel
	let onRelease: () -> Void

	func body(content: Content) -> some View {
		if #available(iOS 18.0, *) {
			content
				.onScrollGeometryChange(for: CGFloat.self) { geometry in
					max(0, -(geometry.contentOffset.y + geometry.contentInsets.top))
				} action: { _, overscroll in
					model.update(overscroll: overscroll)
				}
				.onScrollPhaseChange { oldPhase, newPhase in
					// Finger lifted after tracking/interacting:
					// the scroll view takes over (decelerating)
					// or settles (idle). That is the release.
					if (oldPhase == .tracking || oldPhase == .interacting),
					   newPhase == .decelerating || newPhase == .idle {
						onRelease()
					}
				}
		} else {
			content
				.simultaneousGesture(
					DragGesture(minimumDistance: 10)
						.onEnded { _ in onRelease() }
				)
		}
	}
}

extension View {
	func wasmHomePullTracking(model: HomePullRefreshModel,
							  onRelease: @escaping () -> Void) -> some View {
		modifier(HomePullTracking(model: model, onRelease: onRelease))
	}
}

/// Same glass pull-to-refresh as Home, for any page: no
/// native spinner, no layout push — a clear-glass ring drops
/// in at the top centre, fills as you pull, flips when armed,
/// spins while refreshing, then ticks done. Insert
/// `WasmPullMarker` as the first element of the scroll
/// content (pre-iOS 18 overscroll tracking; iOS 18+ reads
/// scroll geometry directly).
struct WasmPullMarker: View {
	let model: HomePullRefreshModel
	let space: String

	var body: some View {
		if #unavailable(iOS 18.0) {
			HomePullMarker(model: model, mode: space, space: space)
				.listRowInsets(EdgeInsets())
				.listRowSeparator(.hidden)
				.listRowBackground(Color.clear)
		}
	}
}

private struct WasmPullRefreshModifier: ViewModifier {
	@ObservedObject var model: HomePullRefreshModel
	let space: String
	let action: () async -> Void

	func body(content: Content) -> some View {
		content
			.coordinateSpace(name: space)
			.wasmHomePullTracking(model: model) {
				model.release { await action() }
			}
			.overlay {
				HomePullRefreshIndicator(model: model, topPadding: 0, onHero: false)
				.ignoresSafeArea(edges: .top)
			}
			.accessibilityAction(named: Text(verbatim: .localized("Refresh"))) {
				model.forceRefresh { await action() }
			}
	}
}

extension View {
	func wasmPullRefresh(model: HomePullRefreshModel, space: String,
						 action: @escaping () async -> Void) -> some View {
		modifier(WasmPullRefreshModifier(model: model, space: space, action: action))
	}

	/// Glass ring only, for UIKit scroll views that drive the
	/// model themselves (no SwiftUI scroll tracking).
	func wasmPullRefreshIndicator(model: HomePullRefreshModel) -> some View {
		overlay {
			HomePullRefreshIndicator(model: model, topPadding: 0, onHero: false)
			.ignoresSafeArea(edges: .top)
		}
	}
}
