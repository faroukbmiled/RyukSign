//
//  ToastBanner.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct ToastBanner: View {
	let item: ToastItem
	var style: ToastStyle = ToastPreferences.style
	var showsTimerBar: Bool = ToastPreferences.showsTimerBar
	var position: ToastPosition = ToastPreferences.position
	var isInteractive = true
	var onDismiss: () -> Void = {}
	var onAction: () -> Void = {}

	@State private var _dragY: CGFloat = 0
	@State private var _iconPop = false
	@State private var _textIn = false
	@State private var _remaining: CGFloat = 1

	private var _edgeSign: CGFloat { position == .top ? -1 : 1 }

	private var _isMinimal: Bool { style == .minimal }

	var body: some View {
		HStack(spacing: _isMinimal ? 8 : 11) {
			_icon()

			Text(item.message)
				.font(_isMinimal ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
				.foregroundStyle(.primary)
				.lineLimit(_isMinimal ? 1 : 2)
				.fixedSize(horizontal: false, vertical: true)
				.opacity(_textIn ? 1 : 0)
				.offset(x: _textIn ? 0 : -8)

			_trailing()
		}
		.padding(.leading, _isMinimal ? 12 : 10)
		.padding(.trailing, item.duration == nil || item.action != nil ? 10 : 18)
		.padding(.vertical, _isMinimal ? 7 : 9)
		.overlay(alignment: .bottom) { _timerBar() }
		.clipShape(Capsule(style: .continuous))
		.background {
			_background()
				.shadow(color: .black.opacity(_isMinimal ? 0.12 : 0.22), radius: _isMinimal ? 8 : 16, y: _isMinimal ? 3 : 6)
		}
		.padding(.horizontal, 20)
		.contentShape(Capsule())
		.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
			if isInteractive { ToastManager.shared.bannerFrame = $0 }
		}
		.allowsHitTesting(isInteractive)
		.offset(y: _dragY)
		.onTapGesture { onDismiss() }
		.gesture(
			DragGesture(minimumDistance: 6, coordinateSpace: .global)
				.onChanged { value in
					let dy = value.translation.height
					_dragY = dy * _edgeSign > 0 ? dy : dy / 5
				}
				.onEnded { value in
					let flick = value.predictedEndTranslation.height * _edgeSign
					if value.translation.height * _edgeSign > 24 || flick > 80 {
						onDismiss()
					} else {
						withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { _dragY = 0 }
					}
				}
		)
		.onAppear {
			withAnimation(.spring(response: 0.4, dampingFraction: 0.62).delay(0.05)) { _iconPop = true }
			withAnimation(.easeOut(duration: 0.22).delay(0.06)) { _textIn = true }
			if !isInteractive {
				_remaining = 0.6
			} else if let duration = item.duration {
				withAnimation(.linear(duration: duration)) { _remaining = 0 }
			}
		}
	}

	@ViewBuilder
	private func _icon() -> some View {
		Group {
			if _isMinimal {
				Image(systemName: item.systemImage)
					.font(.system(size: 14, weight: .semibold))
					.foregroundStyle(item.kind.tint)
			} else {
				Image(systemName: item.systemImage)
					.font(.system(size: 16, weight: .semibold))
					.foregroundStyle(.white)
					.frame(width: 30, height: 30)
					.background(item.kind.tint.gradient, in: Circle())
					.shadow(color: item.kind.tint.opacity(0.45), radius: 5, y: 2)
			}
		}
		.scaleEffect(_iconPop ? 1 : 0.3)
		.rotationEffect(.degrees(_iconPop ? 0 : -35))
		.opacity(_iconPop ? 1 : 0)
	}

	@ViewBuilder
	private func _trailing() -> some View {
		if let action = item.action {
			Button(action: onAction) {
				Text(action.title)
					.font(.subheadline.weight(.bold))
					.foregroundStyle(.tint)
					.padding(.horizontal, 12)
					.padding(.vertical, _isMinimal ? 4 : 6)
					.background(.quaternary, in: Capsule())
			}
			.buttonStyle(.plain)
			.opacity(_textIn ? 1 : 0)
		} else if item.duration == nil {
			Button(action: onDismiss) {
				Image(systemName: "xmark")
					.accessibilityLabel(String.localized("Close"))
					.font(.system(size: 11, weight: .bold))
					.foregroundStyle(.secondary)
					.frame(width: 22, height: 22)
					.background(.quaternary, in: Circle())
			}
			.buttonStyle(.plain)
			.opacity(_textIn ? 1 : 0)
		}
	}

	@ViewBuilder
	private func _background() -> some View {
		switch style {
		case .glass:
			Capsule(style: .continuous)
				.fill(.ultraThinMaterial)
				.overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
		case .solid:
			Capsule(style: .continuous)
				.fill(Color(.secondarySystemGroupedBackground))
				.overlay(Capsule(style: .continuous).strokeBorder(item.kind.tint.opacity(0.35), lineWidth: 1))
		case .minimal:
			Capsule(style: .continuous)
				.fill(.regularMaterial)
		}
	}

	@ViewBuilder
	private func _timerBar() -> some View {
		if showsTimerBar, item.duration != nil {
			GeometryReader { geo in
				Capsule()
					.fill(item.kind.tint.opacity(0.8))
					.frame(width: geo.size.width * _remaining, height: 2.5)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.frame(height: 2.5)
			.padding(.horizontal, 14)
		}
	}
}

private struct ToastHostView: View {
	@ObservedObject private var manager = ToastManager.shared

	var body: some View {
		let position = ToastPreferences.position
		let anchor: UnitPoint = position == .top ? .top : .bottom
		let travel: CGFloat = position == .top ? -1 : 1

		VStack(spacing: 0) {
			if position == .bottom { Spacer(minLength: 0) }
			if let item = manager.current {
				ToastBanner(item: item, onDismiss: { manager.dismiss() }, onAction: { manager.performAction() })
					.padding(position == .top ? .top : .bottom, position == .top ? 8 : 72)
					.transition(.asymmetric(
						insertion: .scale(scale: 0.82, anchor: anchor)
							.combined(with: .offset(y: 34 * travel))
							.combined(with: .opacity),
						removal: .scale(scale: 0.92, anchor: anchor)
							.combined(with: .offset(y: 40 * travel))
							.combined(with: .opacity)
					))
					.id(item.id)
			}
			if position == .top { Spacer(minLength: 0) }
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

/// Floats above sheets and covers; touches pass through except over the banner.
private final class ToastPassthroughWindow: UIWindow {
	override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
		let manager = ToastManager.shared
		guard manager.current != nil, manager.bannerFrame.contains(point) else { return nil }
		return super.hitTest(point, with: event)
	}
}

final class ToastWindowManager {
	static let shared = ToastWindowManager()
	private var _window: UIWindow?
	private var _retries = 0

	private init() {}

	// Cold launches from a shared file have no active scene yet, so fall back and retry.
	func ensure() {
		guard _window == nil else { return }

		let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
		guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
			?? scenes.first(where: { $0.activationState == .foregroundInactive })
			?? scenes.first
		else {
			guard _retries < 20 else { return }
			_retries += 1
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.ensure() }
			return
		}

		_retries = 0

		let host = UIHostingController(rootView: ToastHostView())
		host.view.backgroundColor = .clear
		host.view.isOpaque = false

		let window = ToastPassthroughWindow(windowScene: scene)
		window.windowLevel = .alert + 1
		window.backgroundColor = .clear
		window.isOpaque = false
		window.tintColor = UIColor(Color.userTint)
		window.rootViewController = host
		window.isHidden = false

		_window = window
	}
}
