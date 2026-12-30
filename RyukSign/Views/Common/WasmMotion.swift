//
//  WasmMotion.swift
//  RyukSign
//
//  Shared motion, deliberately switched OFF (post-v6.8).
//  The v6.7 animation pass (press springs, staggered row
//  entrances, scroll-linked entrances, state springs on
//  every pill/row/tab) weighed the whole app down for
//  nothing, so every modifier here is now a plain no-op:
//  all ~60 call sites keep compiling and simply render
//  instantly, with no per-row/per-press animation work.
//  Only essential native transitions remain, and those
//  live at their own call sites (hero paging, sheets,
//  navigation) — not here.
//
//  The API surface (names, parameters, defaults) is kept
//  exactly as the call sites expect; do not delete a
//  modifier without removing every call site first.
//

import SwiftUI

enum WasmMotion {
	/// Near-zero duration: `withAnimation(WasmMotion.state)`
	/// and `.animation(WasmMotion.press, value:)` call sites
	/// outside this file become effectively instant instead
	/// of springing, without editing each one.
	static let press = Animation.linear(duration: 0.01)
	static let appear = Animation.linear(duration: 0.01)
	static let state = Animation.linear(duration: 0.01)
	static let tab = Animation.linear(duration: 0.01)

	/// Everything resolves to the same instant animation,
	/// Reduce Motion or not — there is no movement left
	/// for Reduce Motion to reduce.
	static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {
		.linear(duration: 0.01)
	}
}

// MARK: - Button press

/// Plain button style: the label exactly as built, no
/// scale dip, no opacity dip, no spring. `scale`/`haptic`
/// are accepted only so existing call sites
/// (`.wasmPress(scale:)`, `PressableStyle(scale:)`) keep
/// compiling unchanged; neither does anything now.
struct WasmPressStyle: ButtonStyle {
	var scale: CGFloat = 0.96
	var haptic: Bool = true

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
	}
}

extension ButtonStyle where Self == WasmPressStyle {
	static var wasmPress: WasmPressStyle { WasmPressStyle() }

	static func wasmPress(scale: CGFloat = 0.96, haptic: Bool = true) -> WasmPressStyle {
		WasmPressStyle(scale: scale, haptic: haptic)
	}
}

// MARK: - Row appear

/// No-op: rows render at full opacity immediately.
/// Parameters kept for call-site compatibility.
struct WasmRowAppear: ViewModifier {
	var index: Int? = nil
	var limit: Int = 20
	func body(content: Content) -> some View { content }
}

/// No-op: no scroll-linked entrance. Rows/tiles render
/// normally while scrolling.
struct WasmScrollAppear: ViewModifier {
	func body(content: Content) -> some View { content }
}

// MARK: - State change

/// No-op: state flips (GET/OPEN, scope, selection)
/// apply instantly.
struct WasmStateAnimation<Value: Equatable>: ViewModifier {
	let value: Value
	var animation: Animation = WasmMotion.state

	func body(content: Content) -> some View { content }
}

extension View {
	/// Former staggered row entrance — now plain.
	func wasmRowAppear(index: Int? = nil) -> some View {
		modifier(WasmRowAppear(index: index))
	}

	/// Former scroll-linked entrance — now plain.
	func wasmScrollAppear() -> some View {
		modifier(WasmScrollAppear())
	}

	/// Former state-flip spring — now plain.
	func wasmAnimated<Value: Equatable>(_ value: Value,
										animation: Animation = WasmMotion.state) -> some View {
		modifier(WasmStateAnimation(value: value, animation: animation))
	}

	/// Former floating card/bar entrance — identity, so
	/// insertion/removal is instant.
	func wasmCardTransition() -> some View {
		transition(.identity)
	}
}
