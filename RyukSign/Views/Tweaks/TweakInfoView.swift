//
//  TweakInfoView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

// MARK: - Loader

// A .task here gets cancelled on parent re-renders and leaves the box stuck on Analyzing.
@MainActor
final class TweakAnalysisLoader: ObservableObject {
	@Published var analysis: TweakAnalysis?
	@Published var loading = false
	private var _loadedKey: URL?

	func load(fileURL: URL, type: TweakFileType, appURL: URL?) {
		guard _loadedKey != fileURL else { return }
		_loadedKey = fileURL
		loading = true
		analysis = nil
		Task { [weak self] in
			let result = await Task.detached(priority: .userInitiated) {
				await TweakAnalyzer.analyze(fileURL: fileURL, type: type, appURL: appURL)
			}.value
			guard let self, self._loadedKey == fileURL else { return }
			self.analysis = result
			self.loading = false
		}
	}
}

// MARK: - Info screen

struct TweakInfoView: View {
	let title: String
	let fileURL: URL
	let type: TweakFileType
	var appURL: URL? = nil
	var onApplyRecommendation: ((Options.InjectPath, Options.InjectFolder) -> Void)? = nil
	var currentConfig: TweakInjectConfig? = nil

	@StateObject private var _loader = TweakAnalysisLoader()
	@State private var _applied = false
	@State private var _query = ""

	var body: some View {
		NBList(.localized("Tweak Info")) {
			if let analysis = _loader.analysis {
				_sections(analysis)
			} else {
				NBSection(title) {
					HStack(spacing: 10) {
						ProgressView()
						Text(verbatim: .localized("Analyzing…"))
							.foregroundStyle(.secondary)
					}
				}
			}
		}
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic))
		.onAppear { _loader.load(fileURL: fileURL, type: type, appURL: appURL) }
		.onChange(of: fileURL) { _ in _loader.load(fileURL: fileURL, type: type, appURL: appURL) }
	}

	// MARK: Sections

	@ViewBuilder
	private func _sections(_ a: TweakAnalysis) -> some View {
		if _query.isEmpty {
			NBSection(title) {
				_line(systemImage: a.fileType.systemImage, title: a.summary, tint: .accentColor)
				if !a.placement.isEmpty {
					_line(systemImage: "mappin.and.ellipse", title: a.placement, tint: .secondary, small: true)
				}
			}
		}

		let dependencies = a.dependencies.filter { $0.name.matches(search: _query) }
		if !dependencies.isEmpty {
			NBSection(.localized("Dependencies")) {
				ForEach(dependencies) { _dependencyRow($0) }
			} footer: {
				Text(.localized("Frameworks the tweak links against. Add a missing one as another file if the tweak needs it."))
			}
		}

		if _query.isEmpty, !a.warnings.isEmpty || !a.notes.isEmpty {
			NBSection(.localized("Notes")) {
				ForEach(a.warnings, id: \.self) { w in
					_line(systemImage: "exclamationmark.triangle.fill", title: w, tint: .orange, small: true)
				}
				ForEach(a.notes, id: \.self) { n in
					_line(systemImage: "info.circle", title: n, tint: .secondary, small: true)
				}
			}
		}

		let paths = a.debInstallPaths.filter { $0.matches(search: _query) }
		if !paths.isEmpty {
			NBSection(.localized("Package Contents"), secondary: "\(paths.count)") {
				ForEach(paths, id: \.self) { p in
					Text(verbatim: p)
						.font(.caption.monospaced())
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
			}
		}

		let libraries = a.linkedLibraries.filter { $0.matches(search: _query) }
		if !libraries.isEmpty {
			NBSection(.localized("Linked Libraries"), secondary: "\(libraries.count)") {
				ForEach(libraries, id: \.self) { lib in
					Text(verbatim: lib)
						.font(.caption.monospaced())
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
			}
		}

		if _query.isEmpty, let onApply = onApplyRecommendation, a.hasRecommendation,
		   let path = a.recommendedPath, let folder = a.recommendedFolder {
			let applied = _applied || (currentConfig?.useCustom == true
				&& currentConfig?.customPath == path
				&& currentConfig?.customFolder == folder)
			NBSection(.localized("Recommended")) {
				Button {
					onApply(path, folder)
					_applied = true
					Toast.success(.localized("Applied recommended settings"), systemImage: "wand.and.stars")
				} label: {
					Label(
						applied
							? .localized("Applied ✓")
							: String.localized("Use Recommended (%@ · %@)", arguments: path.rawValue, folder.rawValue == "/" ? "root" : "Frameworks"),
						systemImage: applied ? "checkmark.circle.fill" : "wand.and.stars"
					)
				}
				.disabled(applied)
			} footer: {
				Text(.localized("Sets this file's injection path and folder to the values that usually work for this kind of tweak."))
			}
		}
	}

	// MARK: Rows

	@ViewBuilder
	private func _dependencyRow(_ dep: TweakDependency) -> some View {
		let (icon, tint): (String, Color) = {
			switch dep.satisfiedByApp {
			case .some(true): return ("checkmark.circle.fill", .green)
			case .some(false): return (dep.critical ? "xmark.circle.fill" : "exclamationmark.circle", dep.critical ? .red : .orange)
			case .none: return ("link.circle", .secondary)
			}
		}()
		let suffix: String = {
			switch dep.satisfiedByApp {
			case .some(true): return .localized("in app")
			case .some(false): return .localized("not in app")
			case .none: return ""
			}
		}()
		_line(
			systemImage: icon,
			title: suffix.isEmpty ? dep.name : "\(dep.name) — \(suffix)",
			tint: tint,
			small: false
		)
	}

	@ViewBuilder
	private func _line(systemImage: String, title: String, tint: Color, small: Bool = false) -> some View {
		HStack(alignment: .top, spacing: 10) {
			Image(systemName: systemImage)
				.foregroundStyle(tint)
				.frame(width: 22)
			Text(title)
				.font(small ? .footnote : .body)
				.foregroundStyle(small ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
				.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: 0)
		}
	}
}
