//
//  FloatingButton.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

/// Moved by UIKit, so SwiftUI doesn't lay anything out while it's dragged
struct FloatingButton<Face: View>: UIViewRepresentable {
	let isShown: Bool
	let size: CGFloat
	/// Kept free above the tab bar on the trailing side
	let trailingClearance: CGFloat
	let title: String
	let onOpen: () -> Void
	let onDismiss: () -> Void
	@ViewBuilder let face: () -> Face

	func makeCoordinator() -> UIHostingController<AnyView> {
		let controller = UIHostingController(rootView: AnyView(EmptyView()))
		controller.view.backgroundColor = .clear
		return controller
	}

	func makeUIView(context: Context) -> FloatingButtonAnchor {
		FloatingButtonAnchor(stage: FloatingButtonStage(face: context.coordinator.view, size: size))
	}

	static func dismantleUIView(_ anchor: FloatingButtonAnchor, coordinator: UIHostingController<AnyView>) {
		anchor.stage.removeFromSuperview()
	}

	func updateUIView(_ anchor: FloatingButtonAnchor, context: Context) {
		let stage = anchor.stage
		// Fades out with its last look
		if isShown { context.coordinator.rootView = AnyView(face().wasmRootEnvironment().ignoresSafeArea()) }
		stage.onOpen = onOpen
		stage.onDismiss = onDismiss
		stage.button.accessibilityLabel = title
		stage.size = size
		stage.trailingClearance = trailingClearance
		stage.setShown(isShown)
	}
}

/// Over the app but under sheets. Inside SwiftUI, iOS 16 gives every touch on the screen to it
final class FloatingButtonAnchor: UIView {
	let stage: FloatingButtonStage

	init(stage: FloatingButtonStage) {
		self.stage = stage
		super.init(frame: .zero)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	override func didMoveToWindow() {
		super.didMoveToWindow()
		guard let window, let app = window.subviews.first(where: isDescendant) else { return }
		stage.frame = window.bounds
		stage.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		window.insertSubview(stage, aboveSubview: app)
	}
}

final class FloatingButtonStage: UIView {
	static let margin: CGFloat = 8
	private static let _tabBarHeight: CGFloat = 62

	var onOpen: () -> Void = {}
	var onDismiss: () -> Void = {}
	var size: CGFloat {
		didSet {
			guard size != oldValue else { return }
			button.bounds.size = CGSize(width: size, height: size)
			_settle(animated: false)
		}
	}
	var trailingClearance: CGFloat = 0 {
		didSet { if trailingClearance != oldValue { _settle(animated: true) } }
	}

	let button = FloatingButtonSurface()
	private let _target = FloatingButtonTarget()
	private let _haptics = UIImpactFeedbackGenerator(style: .light)

	private var _isShown = false
	private var _isDragging = false
	private var _isOverTarget = false
	private var _animator: UIViewPropertyAnimator?

	private var _isLeading: Bool {
		get { UserDefaults.standard.bool(forKey: "Feather.downloadBubbleIsLeading") }
		set { UserDefaults.standard.set(newValue, forKey: "Feather.downloadBubbleIsLeading") }
	}
	/// Share of the free height, so it survives rotation
	private var _height: CGFloat {
		get { UserDefaults.standard.object(forKey: "Feather.downloadBubbleHeight") as? CGFloat ?? 1 }
		set { UserDefaults.standard.set(newValue, forKey: "Feather.downloadBubbleHeight") }
	}

	init(face: UIView, size: CGFloat) {
		self.size = size
		super.init(frame: .zero)
		button.bounds = CGRect(x: 0, y: 0, width: size, height: size)
		face.frame = button.bounds
		face.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		face.isUserInteractionEnabled = false
		button.addSubview(face)
		button.alpha = 0
		_target.alpha = 0
		addSubview(_target)
		addSubview(button)

		button.isAccessibilityElement = true
		button.accessibilityTraits = .button
		button.accessibilityCustomActions = [
			UIAccessibilityCustomAction(name: .localized("Hide")) { [weak self] _ in self?.onDismiss(); return true }
		]
		button.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(_tapped)))
		button.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(_panned)))
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
		_isShown && button.frame.insetBy(dx: -6, dy: -6).contains(point) ? button : nil
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		if !_isDragging { _settle(animated: false) }
	}

	override func safeAreaInsetsDidChange() {
		super.safeAreaInsetsDidChange()
		setNeedsLayout()
	}

	func setShown(_ isShown: Bool) {
		guard isShown != _isShown else { return }
		_isShown = isShown
		if isShown, button.alpha == 0 { button.transform = CGAffineTransform(scaleX: 0.5, y: 0.5) }
		UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
			self.button.alpha = isShown ? 1 : 0
			self.button.transform = isShown ? .identity : CGAffineTransform(scaleX: 0.5, y: 0.5)
		}
	}

	// MARK: Position

	private func _bounds(isLeading: Bool) -> CGRect {
		let inset = size / 2 + Self.margin
		let isPhone = UIDevice.current.userInterfaceIdiom == .phone
		let bottom = max(safeAreaInsets.bottom, 12) + (isPhone ? Self._tabBarHeight : 0) + (isLeading ? 0 : trailingClearance)
		let area = bounds.inset(by: UIEdgeInsets(
			top: safeAreaInsets.top + inset, left: safeAreaInsets.left + inset,
			bottom: bottom + inset - Self.margin, right: safeAreaInsets.right + inset
		))
		return area.isNull ? .zero : area
	}

	private var _home: CGPoint {
		let area = _bounds(isLeading: _isLeading)
		return CGPoint(x: _isLeading ? area.minX : area.maxX, y: area.minY + area.height * min(max(_height, 0), 1))
	}

	private func _settle(animated: Bool, velocity: CGPoint = .zero) {
		guard bounds.width > 0 else { return }
		let area = _bounds(isLeading: true)
		_target.center = CGPoint(x: bounds.midX, y: area.maxY)
		let home = _home
		guard animated else { return button.center = home }

		_animator?.stopAnimation(true)
		let distance = CGPoint(x: home.x - button.center.x, y: home.y - button.center.y)
		let timing = UISpringTimingParameters(dampingRatio: 0.8, initialVelocity: CGVector(
			dx: distance.x == 0 ? 0 : velocity.x / distance.x,
			dy: distance.y == 0 ? 0 : velocity.y / distance.y
		))
		let animator = UIViewPropertyAnimator(duration: 0.45, timingParameters: timing)
		animator.addAnimations { self.button.center = home }
		animator.startAnimation()
		_animator = animator
	}

	// MARK: Gestures

	@objc private func _tapped() { onOpen() }

	@objc private func _panned(_ pan: UIPanGestureRecognizer) {
		switch pan.state {
		case .began:
			_isDragging = true
			if let position = button.layer.presentation()?.position {
				_animator?.stopAnimation(true)
				button.center = position
			}
			_haptics.prepare()
			_setTarget(visible: true)
		case .changed:
			let step = pan.translation(in: self)
			pan.setTranslation(.zero, in: self)
			_moved(by: step, finger: pan.location(in: self))
		case .ended, .cancelled:
			_isDragging = false
			_setTarget(visible: false)
			guard !_isOverTarget else { return _dropped() }

			let velocity = pan.velocity(in: self)
			let end = CGPoint(x: button.center.x + velocity.x * 0.15, y: button.center.y + velocity.y * 0.15)
			_isLeading = end.x < bounds.midX
			let area = _bounds(isLeading: _isLeading)
			_height = area.height > 0 ? min(max((end.y - area.minY) / area.height, 0), 1) : 1
			_settle(animated: true, velocity: velocity)
			_haptics.impactOccurred()
		default: break
		}
	}

	private func _moved(by step: CGPoint, finger: CGPoint) {
		let isOverTarget = hypot(finger.x - _target.center.x, finger.y - _target.center.y) < 60
		if isOverTarget != _isOverTarget {
			_isOverTarget = isOverTarget
			_haptics.impactOccurred()
			UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.75, initialSpringVelocity: 0, options: .beginFromCurrentState) {
				self.button.center = isOverTarget ? self._target.center : finger
				self.button.transform = isOverTarget ? CGAffineTransform(scaleX: 0.75, y: 0.75) : .identity
				self._target.isActive = isOverTarget
			}
		} else if !isOverTarget {
			button.center.x += step.x
			button.center.y += step.y
		}
	}

	private func _dropped() {
		_isOverTarget = false
		onDismiss()
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in
			_target.isActive = false
			if !_isDragging { _settle(animated: false) }
		}
	}

	private func _setTarget(visible: Bool) {
		if visible, _target.alpha == 0 { _target.transform = CGAffineTransform(translationX: 0, y: 40) }
		UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0, options: .beginFromCurrentState) {
			self._target.alpha = visible ? 1 : 0
			self._target.transform = visible ? .identity : CGAffineTransform(translationX: 0, y: 40)
		}
	}
}

/// Transparent host: the SwiftUI face carries the real
/// clear Liquid Glass (inverted white/black like every
/// button), this layer only casts the soft shadow that
/// lifts it off the page while it floats and drags.
class FloatingButtonSurface: UIView {
	override init(frame: CGRect) {
		super.init(frame: frame)
		backgroundColor = .clear
		layer.shadowColor = UIColor.black.cgColor
		layer.shadowOpacity = 0.18
		layer.shadowRadius = 14
		layer.shadowOffset = CGSize(width: 0, height: 6)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	override func layoutSubviews() {
		super.layoutSubviews()
		layer.cornerRadius = bounds.height / 2
		layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
	}

}

private final class FloatingButtonTarget: FloatingButtonSurface {
	private let _icon = UIImageView(image: UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)))
	private let _blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
	private let _tint = UIView()

	var isActive = false {
		didSet {
			guard isActive != oldValue else { return }
			_tint.backgroundColor = isActive ? .systemRed : Self._idleTint
			_icon.tintColor = isActive ? .white : UIColor { $0.userInterfaceStyle == .dark ? .black : .white }
		}
	}

	/// Same inverted glass ground as the button face:
	/// white over the blur in dark mode, black in light.
	private static var _idleTint: UIColor {
		UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.55) : UIColor(white: 0.04, alpha: 0.55) }
	}

	init() {
		super.init(frame: CGRect(x: 0, y: 0, width: 56, height: 56))
		_blur.frame = bounds
		_blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		_blur.clipsToBounds = true
		_tint.frame = bounds
		_tint.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		_tint.backgroundColor = Self._idleTint
		layer.borderWidth = 0.7
		layer.borderColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0, alpha: 0.14) : UIColor(white: 1, alpha: 0.14) }.cgColor
		_icon.tintColor = UIColor { $0.userInterfaceStyle == .dark ? .black : .white }
		_icon.center = CGPoint(x: bounds.midX, y: bounds.midY)
		addSubview(_blur)
		addSubview(_tint)
		addSubview(_icon)
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		_blur.layer.cornerRadius = bounds.height / 2
		_tint.layer.cornerRadius = bounds.height / 2
	}
}
