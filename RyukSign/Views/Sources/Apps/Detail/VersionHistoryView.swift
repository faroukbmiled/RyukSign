//
//  VersionHistoryView.swift
//  RyukSign
//
//  Created by Nagata Asami on 27/7/25.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import NimbleExtensions

// MARK: - VersionHistoryView
struct VersionHistoryView: View {
	@ObservedObject private var _downloads = DownloadManager.shared

	let app: ASRepository.App
	let source: ASRepository

	@State private var _older: [ASRepository.App.Version] = []
	@State private var _page = 2
	@State private var _hasMore: Bool
	@State private var _isLoading = false
	@State private var _isWaiting = false
	@State private var _copies: [URL: AppInfoPresentable] = [:]
	@State private var _query = ""

	init(app: ASRepository.App, source: ASRepository) {
		self.app = app
		self.source = source
		__hasMore = State(initialValue: source.hasOlderVersions && GitHubSource(source) != nil)
	}

	private var _versions: [(offset: Int, element: ASRepository.App.Version)] {
		((app.versions ?? []) + _older).enumerated().filter {
			$1.version.matches(search: _query) || $1.localizedDescription?.matches(search: _query) == true
		}
	}

	// MARK: Body
	var body: some View {
		let versions = _versions
		return ScrollView {
			LazyVStack(spacing: 12) {
				ForEach(versions, id: \.offset) { _, version in
					_row(version)
					Divider()
				}
				if _hasMore { _olderVersions }
			}
			.padding()
		}
		.navigationTitle(.localized("Version History"))
		.navigationBarTitleDisplayMode(.inline)
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .always))
		.noResults(!_query.isEmpty && versions.isEmpty)
		.onAppear(perform: _findCopies)
		.onReceive(NotificationCenter.default.publisher(for: AppOrigins.didChange).receive(on: DispatchQueue.main)) { _ in _findCopies() }
	}

	private func _row(_ version: ASRepository.App.Version) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack(spacing: 12) {
				VStack(alignment: .leading, spacing: 2) {
					Text(version.version)
						.font(.headline)
						.lineLimit(1)
						.truncationMode(.middle)
					Text(_caption(version))
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
				Spacer(minLength: 0)
				_action(version)
			}
			if let notes = version.localizedDescription, !notes.isEmpty {
				ExpandableText(text: notes, lineLimit: 3)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.contextMenu {
			if let url = version.downloadURL {
				Button(.localized("Download"), systemImage: "arrow.down.circle") { _download(version) }
				Button(.localized("Copy Download URL"), systemImage: "doc.on.clipboard") {
					UIPasteboard.general.string = url.absoluteString
				}
			}
		}
	}

	@ViewBuilder
	private func _action(_ version: ASRepository.App.Version) -> some View {
		if let url = version.downloadURL {
			if let download = _downloads.downloads.first(where: { $0.url == url }) {
				DownloadProgressButton(download: download)
			} else if let copy = _copies[url] {
				Button {
					copy.uuid.map(TabSelectionObserver.shared.navigateToLibraryWithHighlight(uuid:))
				} label: {
					RowPill(title: .localized(copy.isSigned ? "Signed" : "Imported"), style: .quiet)
				}
				.buttonStyle(.borderless)
			} else {
				Button { _download(version) } label: {
					RowPill(title: .localized("Get"), systemImage: "arrow.down.circle")
				}
				.buttonStyle(.borderless)
			}
		}
	}

	/// Searching could go through every page, so it only loads more when asked
	@ViewBuilder
	private var _olderVersions: some View {
		if _query.isEmpty, !_isWaiting {
			ProgressView()
				.padding(.vertical)
				.task(id: _page) { await _loadOlder() }
		} else {
			Button { Task { await _loadOlder() } } label: {
				if _isLoading { ProgressView() } else { Text(.localized("Load Older Versions")) }
			}
			.disabled(_isLoading)
			.padding(.vertical)
		}
	}

	// MARK: Actions

	private func _caption(_ version: ASRepository.App.Version) -> String {
		[
			version.date?.date.formatted(.relative(presentation: .named)),
			version.size.map { Int64(clamping: $0).formattedByteCount }
		].compactMap { $0 }.joined(separator: " · ")
	}

	private func _download(_ version: ASRepository.App.Version) {
		NBHaptic.tap()
		SourceAppActions.download(app, from: SourcesViewModel.shared.sourceID(for: source), version: version)
	}

	private func _findCopies() {
		let origins = AppOrigins.shared.all
		_copies = Storage.shared.getAllApps().reduce(into: [:]) { copies, app in
			guard let url = app.uuid.flatMap({ origins[$0]?.downloadURL }), copies[url]?.isSigned != true else { return }
			copies[url] = app
		}
	}

	private func _loadOlder() async {
		guard !_isLoading, let gitHub = GitHubSource(source), let id = app.id else { return }
		_isLoading = true
		defer { _isLoading = false }
		do {
			let older = try await gitHub.versions(of: id, page: _page)
			_older += older.versions
			_hasMore = older.hasMore
			// Pages without this app could go on for a while
			_isWaiting = older.versions.isEmpty
			_page += 1
		} catch is CancellationError {
		} catch {
			guard (error as? URLError)?.code != .cancelled else { return }
			_isWaiting = true
			Toast.error(error.localizedDescription)
		}
	}
}
