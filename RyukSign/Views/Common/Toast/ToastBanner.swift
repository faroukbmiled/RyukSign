//
//  ToastBanner.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct ToastBanner: View {
	let item: ToastItem
	var size: ToastSize = ToastPreferences.size
	var color: ToastColor = ToastPreferences.color
	var customColor: String = ToastPreferences.customColor
	var shape: ToastShape = ToastPreferences.shape
	var showsIcon: Bool = ToastPreferences.showsIcon
	var showsCountdown: Bool = ToastPreferences.showsCountdown
	var position: ToastPosition = ToastPreferences.position
	var isInteractive = true
	var onDismiss: () -> Void = {}
	var onAction: () -> Void = {}

	@Environment(\.colorScheme) private var _colorScheme
	@State private var _dragY: CGFloat = 0
	@State private var _isShown = false
	@State private var _remaining: CGFloat = 1

	private var _edgeSign: CGFloat { position == .top ? -1 : 1 }

	private var _surface: Color { color.surface(for: item.kind, custom: customColor) }

	private var _scheme: ColorScheme { color == .system ? _colorScheme : _surface.isDark ? .dark : .light }

	private var _isCompact: Bool { size == .compact }

	private var _shape: AnyShape {
		shape == .pill ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: _isCompact ? 10 : 14, style: .continuous))
	}

	var body: some View {
		HStack(spacing: _isCompact ? 7 : 9) {
			if showsIcon { _icon() }

			Text(item.message)
				.font(_isCompact ? Font.wasm(.footnote).weight(.semibold) : Font.wasm(.subheadline).weight(.semibold))
				.foregroundStyle(.primary)
				.lineLimit(item.action == nil ? 2 : 1)
				.fixedSize(horizontal: false, vertical: true)

			_trailing()
		}
		.padding(.leading, showsIcon ? (_isCompact ? 6 : 8) : (_isCompact ? 12 : 16))
		.padding(.trailing, _hasTrailing ? 5 : (_isCompact ? 12 : 16))
		.padding(.vertical, _isCompact ? 5 : 6)
		.frame(minHeight: _isCompact ? 32 : 42)
		.background { _background() }
		.environment(\.colorScheme, _scheme)
		.shadow(color: .black.opacity(0.22), radius: _isCompact ? 8 : 16, y: _isCompact ? 2 : 6)
		.frame(maxWidth: 520)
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
			withAnimation(.spring(response: 0.35, dampingFraction: 0.7).delay(0.04)) { _isShown = true }
			if !isInteractive {
				_remaining = 0.6
			} else if let duration = item.duration {
				withAnimation(.linear(duration: duration)) { _remaining = 0 }
			}
		}
	}

	private var _hasCountdown: Bool { showsCountdown && item.duration != nil }

	private var _hasTrailing: Bool { item.action != nil || item.duration == nil }

	private var _iconTint: Color { color.invertsIcon ? .primary : item.kind.tint }

	private func _icon() -> some View {
		let side: CGFloat = _isCompact ? 20 : 28
		let chip = side - (_hasCountdown ? 7 : 4)
		// The chip is the frame, so drop the symbol's own circle or triangle
		let symbol = item.systemImage
			.replacingOccurrences(of: ".circle.fill", with: "")
			.replacingOccurrences(of: ".triangle.fill", with: "")
		return Image(systemName: symbol)
			.font(.wasm(size: chip * 0.52, weight: .bold))
			.foregroundStyle(color.invertsIcon ? _surface : .white)
			.frame(width: chip, height: chip)
			.background(_iconTint, in: Circle())
			.frame(width: side, height: side)
			.overlay {
				if _hasCountdown {
					Circle()
						.inset(by: 1)
						.trim(from: 0, to: _remaining)
						.stroke(_iconTint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
						.rotationEffect(.degrees(-90))
				}
			}
			.scaleEffect(_isShown ? 1 : 0.5)
			.opacity(_isShown ? 1 : 0)
	}

	@ViewBuilder
	private func _trailing() -> some View {
		if let action = item.action {
			Button(action: onAction) {
				Text(action.title)
					.font(_isCompact ? Font.wasm(.footnote).weight(.bold) : Font.wasm(.subheadline).weight(.bold))
					.foregroundStyle(.primary)
					.padding(.horizontal, _isCompact ? 10 : 12)
					.frame(minHeight: _isCompact ? 24 : 30)
					.background(Color.primary.opacity(_scheme == .dark ? 0.16 : 0.08), in: shape == .pill ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: _isCompact ? 7 : 9, style: .continuous)))
					.fixedSize()
			}
			.buttonStyle(.plain)
			.padding(.leading, 2)
		} else if item.duration == nil {
			Button(action: onDismiss) {
				Image(systemName: "xmark")
					.accessibilityLabel(String.localized("Close"))
					.font(.wasm(size: 10, weight: .bold))
					.foregroundStyle(.secondary)
					.frame(width: 24, height: 24)
					.background(Color.primary.opacity(0.08), in: Circle())
			}
			.buttonStyle(.plain)
			.padding(.leading, 2)
		}
	}

	private func _background() -> some View {
		_shape
			.fill(_surface)
			.overlay(_shape.stroke(Color.primary.opacity(0.1), lineWidth: 0.5))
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
					.transition(
						.scale(scale: 0.9, anchor: anchor)
							.combined(with: .offset(y: 28 * travel))
							.combined(with: .opacity)
					)
					.id(item.id)
			}
			if position == .top { Spacer(minLength: 0) }
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

/// Floats above sheets and covers, touches pass through outside the banner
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

		let host = UIHostingController(rootView: ToastHostView().wasmRootEnvironment())
		host.view.backgroundColor = .clear
		host.view.isOpaque = false

		let window = ToastPassthroughWindow(windowScene: scene)
		window.windowLevel = .alert + 1
		window.backgroundColor = .clear
		window.isOpaque = false
		window.tintColor = UIColor(Color.userTint)
		window.overrideUserInterfaceStyle = .saved
		window.rootViewController = host
		window.isHidden = false

		_window = window
	}
}
