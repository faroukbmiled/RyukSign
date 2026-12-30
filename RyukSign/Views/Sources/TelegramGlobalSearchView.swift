import SwiftUI
import UIKit
import NimbleExtensions

/// Global file search across every joined channel and group (never private
/// chats). Empty query lists the newest files everywhere; typing is
/// debounced and each new query cancels the previous TDLib search, so
/// TDLib sees at most one pair of searches per pause in typing.
struct TelegramGlobalSearchView: View {
	@ObservedObject private var model = TelegramFilesModel.shared
	@State private var query = ""
	@State private var results: [TelegramChatFile] = []
	@State private var channelOffset: String? = ""
	@State private var groupOffset: String? = ""
	@State private var hasMore = false
	@State private var isSearching = false
	@State private var errorMessage: String?
	@State private var filter: TelegramFileKind?
	@State private var downloading: Set<String> = []
	@State private var done: Set<String> = []
	@State private var openChat: TelegramChatSummary?
	@State private var searchTask: Task<Void, Never>?
	@State private var searchGeneration = 0
	@State private var didInitialLoad = false
	@State private var _pullRefresh = HomePullRefreshModel()

	private var visible: [TelegramChatFile] {
		guard let filter else { return results }
		return results.filter { $0.kind == filter }
	}

	var body: some View {
		List {
			WasmPullMarker(model: _pullRefresh, space: "wasmTelegramSearchScroll")
			ScrollView(.horizontal, showsIndicators: false) {
				HStack(spacing: 8) {
					chip(nil, String.localized("All"))
					ForEach(TelegramFileKind.allCases, id: \.self) { chip($0, $0.rawValue.uppercased()) }
				}.padding(.horizontal, 2)
			}.telegramRow()

			if !model.isConnected {
				ContentUnavailableViewCompat(
					title: String.localized("Not connected"),
					systemImage: "paperplane",
					message: String.localized("Connect Telegram first, then search every channel at once."))
					.telegramRow()
			} else if let errorMessage {
				Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
					.font(.wasm(.footnote)).foregroundStyle(.orange)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(14).telegramGlass(corner: 18).telegramRow()
			}

			if isSearching && results.isEmpty {
				TelegramSkeletonRows().telegramRow()
			} else if model.isConnected && visible.isEmpty && didInitialLoad {
				ContentUnavailableViewCompat(
					title: String.localized("No files found"),
					systemImage: "magnifyingglass",
					message: query.isEmpty
						? String.localized("No IPA, dylib or deb files in your channels yet.")
						: String.localized("No IPA, dylib or deb files match that search."))
					.telegramRow()
			} else {
				ForEach(visible, id: \.uniqueKey) { file in
					resultRow(file).telegramRow()
				}
				if hasMore {
					Button {
						Task { await loadMore() }
					} label: {
						HStack {
							Spacer()
							if isSearching { ProgressView() }
							Text(verbatim: String.localized("Load more")).font(.wasm(.subheadline).weight(.semibold))
							Spacer()
						}.padding(.vertical, 12).telegramGlass(corner: 18)
					}
					.buttonStyle(PressableStyle())
					.disabled(isSearching)
					.telegramRow()
				}
			}
		}
		.listStyle(.plain)
		.wasmPullRefresh(model: _pullRefresh, space: "wasmTelegramSearchScroll") {
			searchTask?.cancel()
			searchGeneration += 1
			await runSearch(query: query.trimmingCharacters(in: .whitespacesAndNewlines),
			                reset: true, generation: searchGeneration)
		}
		.scrollContentBackground(.hidden)
		.telegramLandscapeColumn()
		.background(TelegramBackdrop())
		.navigationTitle(String.localized("Search all channels"))
		.navigationBarTitleDisplayMode(.inline)
		.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic),
		            prompt: Text(verbatim: String.localized("Search files in all channels")))
		.navigationDestination(isPresented: Binding(
			get: { openChat != nil },
			set: { if !$0 { openChat = nil } }
		)) {
			if let openChat { TelegramChatFilesView(chat: openChat) }
		}
		.task {
			model.restoreSessionIfNeeded()
			if model.isConnected, !didInitialLoad { scheduleSearch(debounce: false) }
		}
		.onChange(of: model.isConnected) { connected in
			if connected, !didInitialLoad { scheduleSearch(debounce: false) }
		}
		.onChange(of: query) { _ in scheduleSearch(debounce: true) }
		.onDisappear { searchTask?.cancel() }
	}

	// MARK: - Searching

	/// Debounce 450 ms; a 1-character query waits for more input instead of
	/// hammering TDLib with near-useless searches. Empty = newest files.
	private func scheduleSearch(debounce: Bool) {
		searchTask?.cancel()
		let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard text.count != 1 else { return }
		searchGeneration += 1
		let generation = searchGeneration
		searchTask = Task {
			if debounce {
				try? await Task.sleep(nanoseconds: 450_000_000)
				guard !Task.isCancelled else { return }
			}
			await runSearch(query: text, reset: true, generation: generation)
		}
	}

	private func loadMore() async {
		guard hasMore, !isSearching else { return }
		await runSearch(query: query.trimmingCharacters(in: .whitespacesAndNewlines),
		                reset: false, generation: searchGeneration)
	}

	private func runSearch(query text: String, reset: Bool, generation: Int) async {
		guard model.isConnected else { return }
		isSearching = true
		errorMessage = nil
		defer { if generation == searchGeneration { isSearching = false } }
		do {
			let page = try await model.searchFiles(
				query: text,
				channelOffset: reset ? "" : channelOffset,
				groupOffset: reset ? "" : groupOffset)
			guard generation == searchGeneration, !Task.isCancelled else { return }
			channelOffset = page.channelOffset
			groupOffset = page.groupOffset
			hasMore = page.hasMore
			if reset {
				results = page.files
			} else {
				let known = Set(results.map(\.uniqueKey))
				results += page.files.filter { !known.contains($0.uniqueKey) }
				results.sort { $0.date > $1.date }
			}
			didInitialLoad = true
		} catch is CancellationError {
			// Superseded by a newer query; nothing to show.
		} catch {
			guard generation == searchGeneration else { return }
			errorMessage = telegramErrorMessage(error)
			didInitialLoad = true
		}
	}

	// MARK: - Rows

	private func chip(_ kind: TelegramFileKind?, _ title: String) -> some View {
		Button { TelegramHaptics.tap(); withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { filter = kind } } label: {
			Text(title).font(.wasm(.subheadline).weight(.semibold))
				.foregroundStyle(Color.wasmAction)
				.padding(.horizontal, 14).padding(.vertical, 8)
				.wasmGlassButton(corner: 17, emphasized: filter == kind)
		}.buttonStyle(PressableStyle(scale: 0.92))
	}

	private func summary(for file: TelegramChatFile) -> TelegramChatSummary {
		model.chats.first { $0.id == file.chatId }
			?? TelegramChatSummary(id: file.chatId,
			                       title: file.chatTitle.isEmpty ? String.localized("Channel") : file.chatTitle,
			                       isChannel: true, fileCount: 0)
	}

	private func resultRow(_ file: TelegramChatFile) -> some View {
		let chat = summary(for: file)
		return Button { startDownload(file) } label: {
			HStack(spacing: 12) {
				ChannelAvatar(chat: chat, size: 48)
				VStack(alignment: .leading, spacing: 3) {
					Text(file.filename).font(.wasm(.subheadline).weight(.semibold)).lineLimit(2)
					HStack(spacing: 6) {
						Text(chat.title).lineLimit(1).fontWeight(.semibold)
						Text("·")
						Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
						Text("·")
						Text(file.date, style: .date)
					}.font(.wasm(.caption)).foregroundStyle(.secondary)
					if downloading.contains(file.uniqueKey) {
						ProgressView(value: model.downloadProgress[file.id] ?? 0)
					}
				}
				Spacer()
				if downloading.contains(file.uniqueKey) {
					DownloadRing(progress: model.downloadProgress[file.id] ?? 0, color: .accentColor)
				} else if done.contains(file.uniqueKey) {
					SuccessCheck()
				} else {
					Image(systemName: "arrow.down.circle.fill")
						.font(.wasm(size: 30)).foregroundStyle(Color.accentColor)
				}
			}
			.padding(12).telegramGlass(corner: 20)
			.contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
		}
		.buttonStyle(PressableStyle())
		.disabled(downloading.contains(file.uniqueKey))
		.contextMenu {
			Button { startDownload(file) } label: {
				Label(String.localized("Download"), systemImage: "arrow.down.circle")
			}
			Button { openChat = chat } label: {
				Label(String.localized("Open channel"), systemImage: "megaphone.fill")
			}
			Button { UIPasteboard.general.string = file.filename; TelegramHaptics.tap() } label: {
				Label(String.localized("Copy filename"), systemImage: "doc.on.doc")
			}
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: true) {
			Button { startDownload(file) } label: {
				Label(String.localized("Download"), systemImage: "arrow.down.circle.fill")
			}.tint(.blue)
			Button { openChat = chat } label: {
				Label(String.localized("Open"), systemImage: "megaphone.fill")
			}.tint(.gray)
		}
	}

	private func startDownload(_ file: TelegramChatFile) {
		guard !downloading.contains(file.uniqueKey) else { return }
		TelegramHaptics.tap()
		withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { _ = downloading.insert(file.uniqueKey) }
		Task {
			let ok = await model.downloadAndImport(file)
			withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) {
				downloading.remove(file.uniqueKey)
				if ok { _ = done.insert(file.uniqueKey) }
			}
			if ok { TelegramHaptics.success() } else { TelegramHaptics.error() }
		}
	}
}
