//
//  SelfUpdateProgressView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct SelfUpdateProgressView: View {
	let release: SelfUpdateRelease
	@ObservedObject private var _manager = SelfUpdateManager.shared

	private enum Step {
		case download, prepare, sign, install

		var title: String {
			switch self {
			case .download: .localized("Download")
			case .prepare: .localized("Prepare")
			case .sign: .localized("Sign")
			case .install: .localized("Install")
			}
		}
	}

	private var _steps: [Step] {
		[.download, .prepare, .sign, .install]
	}

	private var _current: Int {
		let step: Step? = switch _manager.phase {
		case .downloading: .download
		case .importing: .prepare
		case .signing: .sign
		case .installing: .install
		default: nil
		}
		return step.flatMap(_steps.firstIndex) ?? _steps.count
	}

	private var _fraction: Double? {
		switch _manager.phase {
		case .downloading(let value): value
		case .installing where _manager.installProgress > 0: _manager.installProgress
		default: nil
		}
	}

	var body: some View {
		VStack(spacing: 24) {
			ProgressIcon(
				size: 92,
				progress: (Double(_current) + (_fraction ?? 0)) / Double(_steps.count),
				isWaiting: _fraction == nil && _current < _steps.count
			) {
				Image.currentAppIcon.appIconStyle(size: 92)
			}

			VStack(spacing: 4) {
				Text(verbatim: "WasmSign \(release.version)")
					.font(.wasm(.title3).bold())
				Text(_hint ?? " ")
					.font(.wasm(.subheadline))
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
					.contentTransition(.opacity)
			}

			VStack(spacing: 8) {
				ProgressView(value: min(1, (Double(_current) + (_fraction ?? 0)) / Double(_steps.count)))
					.progressViewStyle(.linear)
					.tint(Color.accentColor)
					.animation(.easeInOut(duration: 0.35), value: _fraction)
				HStack {
					Text(_steps[min(_current, _steps.count - 1)].title)
						.font(.wasm(.caption).weight(.semibold))
						.foregroundStyle(.secondary)
					Spacer()
					Text(min(1, (Double(_current) + (_fraction ?? 0)) / Double(_steps.count)), format: .percent.precision(.fractionLength(0)))
						.font(.wasm(.caption).weight(.bold))
						.monospacedDigit()
						.foregroundStyle(Color.accentColor)
				}
			}
			.frame(maxWidth: 420)

			VStack(spacing: 0) {
				ForEach(Array(_steps.enumerated()), id: \.offset) { index, step in
					_row(step, index: index)
					if index < _steps.count - 1 { Divider().padding(.leading, 36) }
				}
			}
			.padding(.horizontal, 16)
			.background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
			.frame(maxWidth: 420)
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 8)
		.animation(.easeInOut(duration: 0.3), value: _current)
	}

	private var _hint: String? {
		guard _manager.phase == .installing || _manager.phase == .signedReady else { return nil }
		return _manager.phase == .signedReady ? String.localized("Signed. Update files are deleted after use.")
			: _manager.method == .server && _manager.installProgress == 0
			? String.localized("Tap Install when iOS asks.")
			: String.localized("WasmSign closes when it's done.")
	}

	private func _row(_ step: Step, index: Int) -> some View {
		HStack(spacing: 14) {
			ZStack {
				if index < _current {
					Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
				} else if index == _current {
					ProgressView()
				} else {
					Image(systemName: "circle").foregroundStyle(.tertiary)
				}
			}
			.frame(width: 22, height: 22)
			.transition(.opacity)

			Text(step.title)
				.fontWeight(index == _current ? .semibold : .regular)
				.foregroundStyle(index > _current ? .secondary : .primary)

			Spacer(minLength: 8)

			if index == _current, let _fraction {
				Text(_fraction, format: .percent.precision(.fractionLength(0)))
					.monospacedDigit()
					.foregroundStyle(.secondary)
			}
		}
		.frame(minHeight: 48)
		.accessibilityElement(children: .combine)
	}
}
