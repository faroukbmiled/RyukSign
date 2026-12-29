//
//  ProgressIcon.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct ProgressIcon<Icon: View>: View {
	var size: CGFloat = 84
	let progress: Double
	var isWaiting = false
	var tint = Color.accentColor
	@ViewBuilder let icon: () -> Icon

	@Environment(\.accessibilityReduceMotion) private var _reducesMotion

	private var _lineWidth: CGFloat { size / 18 }
	private var _outline: IconOutline {
		IconOutline(cornerRadius: Image.appIconCornerRadius(size) + _lineWidth * 1.5)
	}
	private var _stroke: StrokeStyle { StrokeStyle(lineWidth: _lineWidth, lineCap: .round) }

	var body: some View {
		icon()
			.frame(width: size, height: size)
			.padding(_lineWidth * 2)
			.overlay {
				ZStack {
					_outline.stroke(Color(.tertiarySystemFill), style: _stroke)
					if isWaiting, !_reducesMotion { _sweep.transition(.opacity) }
					_outline
						.trim(from: 0, to: progress)
						.stroke(tint, style: _stroke)
				}
				.padding(_lineWidth / 2)
			}
			.animation(.smooth, value: progress)
			.animation(.smooth, value: isWaiting)
			.accessibilityElement()
			.accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
	}

	private var _sweep: some View {
		TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
			let start = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
			let end = start + 0.22
			ZStack {
				_outline.trim(from: start, to: min(end, 1)).stroke(tint.opacity(0.45), style: _stroke)
				_outline.trim(from: 0, to: max(end - 1, 0)).stroke(tint.opacity(0.45), style: _stroke)
			}
		}
	}
}

/// Starts at the top center, unlike RoundedRectangle
private struct IconOutline: Shape {
	let cornerRadius: CGFloat

	func path(in rect: CGRect) -> Path {
		let corners = [
			CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
			CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY)
		]
		let top = CGPoint(x: rect.midX, y: rect.minY)
		var path = Path()
		path.move(to: top)
		for (corner, next) in zip(corners, corners.dropFirst() + [top]) {
			path.addArc(tangent1End: corner, tangent2End: next, radius: cornerRadius)
		}
		path.closeSubpath()
		return path
	}
}
