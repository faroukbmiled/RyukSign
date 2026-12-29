//
//  EscapeScanPresenter.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleExtensions

@MainActor
enum EscapeScanPresenter {
	static func scan(_ app: AppInfoPresentable) {
		_present(view(for: app))
	}

	/// With `options`, also scans the tweaks that sign injects
	static func view(for app: AppInfoPresentable, options: Options? = nil, isPushed: Bool = false) -> EscapeScanView {
		EscapeScanView(model: model(for: app, options: options), title: app.name ?? "", isPushed: isPushed, trustName: app.name, trustBundleIdentifier: app.originalIdentifier ?? app.identifier)
	}

	static func model(for app: AppInfoPresentable, options: Options? = nil) -> EscapeScanModel {
		let bundle = Storage.shared.getAppDirectory(for: app)
		return _model(scope: EscapeScanSettings.scope, tweaks: options.map(_tweakFiles) ?? []) {
			guard let bundle else { throw SigningFileHandlerError.appNotFound }
			return bundle
		}
	}

	static func scan(_ tweak: ManagedTweak, version: TweakVersion? = nil) {
		guard let version = version ?? tweak.activeVersion else { return }
		let files = TweakManager.shared.fileURLs(forTweak: tweak.id, version: version)
		_present(EscapeScanView(model: _model(scope: .all, tweaks: files), title: tweak.name))
	}

	static func confirm(_ report: EscapeReport, title: String, bundleIdentifier: String? = nil) async -> Bool {
		JobActivity.shared.finish(.signing, .needsReview([title]))
		DownloadAlert.reportSigning(held: [title])
		let signs = await withCheckedContinuation { continuation in
			var resumed = false
			let decide: (Bool) -> Void = { sign in
				guard !resumed else { return }
				resumed = true
				continuation.resume(returning: sign)
			}
			// Nowhere to ask, so don't sign
			if !_present(EscapeScanView(model: EscapeScanModel(report: report), title: title, trustName: title, trustBundleIdentifier: bundleIdentifier, decide: decide), modal: true) {
				decide(false)
			}
		}
		if signs { JobActivity.shared.begin(.signing, title) }
		return signs
	}

	private static func _tweakFiles(_ options: Options) -> [URL] {
		options.injectionFiles + (options.tweakInjections ?? []).filter(\.enabled).flatMap(\.enabledFiles).map(\.fileURL)
	}

	private static func _model(
		scope: EscapeScanner.Scope,
		tweaks: [URL],
		app: (@Sendable () throws -> URL)? = nil
	) -> EscapeScanModel {
		let workDir = FileManager.default.uniqueTemporaryDirectory("EscapeScan")
		return EscapeScanModel(scope: scope, workDir: workDir) {
			var targets: [EscapeScanner.Target] = []
			if let app {
				targets.append(.init(url: try app(), label: ""))
			}
			for (index, file) in tweaks.enumerated() {
				guard file.pathExtension.lowercased() == "deb" else {
					targets.append(.init(url: file, label: file.lastPathComponent))
					continue
				}
				for root in try await DebArchive.extractData(from: file, into: workDir.appendingPathComponent("\(index)")) {
					targets.append(.init(url: root, label: file.lastPathComponent))
				}
			}
			return targets
		}
	}

	@discardableResult
	private static func _present(_ view: EscapeScanView, modal: Bool = false) -> Bool {
		guard let presenter = UIApplication.topViewController() else { return false }
		let host = UIHostingController(rootView: NavigationStack { view }.wasmRootEnvironment())
		host.isModalInPresentation = modal
		Presentation.afterDismiss {
			(UIApplication.topViewController() ?? presenter).present(host, animated: true)
		}
		return true
	}
}
