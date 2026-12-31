import SwiftUI
import UIKit
import NimbleExtensions

/// Settings → IPAs from Telegram, and the Telegram entry in Sources.
/// Modern glass design: original channel photos, search, sort, file filters.
struct TelegramFilesView: View {
	/// Notification deep link: open this channel's files directly.
	var initialChatID: Int64?
	@ObservedObject private var model = TelegramFilesModel.shared
	@State private var _pullRefresh = HomePullRefreshModel()
	@State private var _deepLinkedChat: TelegramChatSummary?
	@State private var apiId = ""
	@State private var apiHash = ""
	@State private var phone = ""
	@State private var code = ""
	@State private var password = ""
	@State private var search = ""
	@AppStorage("telegramChannelSort") private var sortRaw = ChannelSort.files.rawValue
	private var sort: ChannelSort { ChannelSort(rawValue: sortRaw) ?? .files }
	private var sortBinding: Binding<ChannelSort> {
		Binding(get: { sort }, set: { sortRaw = $0.rawValue })
	}
	@State private var showAccount = false
	@State private var isRefreshing = false
	@State private var appeared = false
	@AppStorage("telegramPinnedChatIds") private var pinnedIdsRaw = ""
	@AppStorage(TelegramFilesModel.pinnedNotificationsKey) private var pinnedNotifications = false

	enum ChannelSort: String, CaseIterable {
		case files = "Most files"
		case newest = "Date (Newest First)"
		case oldest = "Date (Oldest First)"
		case name = "Name"
	}

	private var pinnedIds: [Int64] {
		TelegramFilesModel.parsePinnedIds(pinnedIdsRaw)
	}
	private func isPinned(_ chat: TelegramChatSummary) -> Bool { pinnedIds.contains(chat.id) }
	private var pinnedChannels: [TelegramChatSummary] {
		pinnedIds.compactMap { id in channels.first { $0.id == id } }
	}
	private var unpinnedChannels: [TelegramChatSummary] {
		channels.filter { !isPinned($0) }
	}
	private func togglePin(_ chat: TelegramChatSummary) {
		TelegramHaptics.tap()
		let willPin = !pinnedIds.contains(chat.id)
		withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
			var ids = pinnedIds
			if let i = ids.firstIndex(of: chat.id) { ids.remove(at: i) }
			else { ids.insert(chat.id, at: 0) }
			pinnedIdsRaw = ids.map(String.init).joined(separator: ",")
		}
		// Baseline the newest file now so pinning never alerts for old files.
		if willPin { Task { await model.seedPinnedBaseline(chatId: chat.id) } }
	}

	private var channels: [TelegramChatSummary] {
		let filtered = search.isEmpty ? model.chats
			: model.chats.filter { $0.title.localizedCaseInsensitiveContains(search) }
		switch sort {
		case .files: return filtered.sorted { ($0.fileCount, $0.title) > ($1.fileCount, $1.title) }
		case .newest: return filtered.sorted(by: Self.newestFirst)
		case .oldest: return filtered.sorted(by: Self.oldestFirst)
		case .name: return filtered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
		}
	}

	/// Latest-file date order; channels with no known file date sink
	/// to the end in both directions, title breaks ties (stable).
	private static func newestFirst(_ a: TelegramChatSummary, _ b: TelegramChatSummary) -> Bool {
		switch (a.latestFileDate, b.latestFileDate) {
		case let (x?, y?): return x == y ? a.title < b.title : x > y
		case (_?, nil): return true
		case (nil, _?): return false
		case (nil, nil): return a.title < b.title
		}
	}
	private static func oldestFirst(_ a: TelegramChatSummary, _ b: TelegramChatSummary) -> Bool {
		switch (a.latestFileDate, b.latestFileDate) {
		case let (x?, y?): return x == y ? a.title < b.title : x < y
		case (_?, nil): return true
		case (nil, _?): return false
		case (nil, nil): return a.title < b.title
		}
	}

	var body: some View {
		List {
			WasmPullMarker(model: _pullRefresh, space: "wasmTelegramScroll")
			header.telegramRow()
			// Connect card only for first login / expired session / manual toggle.
			if model.needsLogin || (!model.hasSavedSession && !model.isConnected) || (showAccount && model.isConnected) {
				accountCard.telegramRow()
			}
			if model.isConnected {
				HStack(spacing: 10) {
					NavigationLink { TelegramGlobalSearchView() } label: {
						actionCard(icon: "magnifyingglass",
						           title: String.localized("Search all channels"),
						           subtitle: String.localized("Files across every channel"))
					}.buttonStyle(PressableStyle())
					NavigationLink { TelegramJoinChannelView() } label: {
						actionCard(icon: "person.badge.plus.fill",
						           title: String.localized("Join channel"),
						           subtitle: String.localized("Invite link or @username"))
					}.buttonStyle(PressableStyle())
				}.telegramRow()
				pinnedNotificationsCard.telegramRow()
			}
				if let error = model.errorMessage {
					Label(error, systemImage: "exclamationmark.triangle.fill")
						.font(.wasm(.footnote)).foregroundStyle(.orange)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(14).telegramGlass(corner: 18).telegramRow()
				}
				if !model.chats.isEmpty {
					HStack {
						Text("Channels").font(.wasm(.title3).bold())
						Text("\(channels.count)").font(.wasm(.caption).bold())
							.padding(.horizontal, 8).padding(.vertical, 3)
							.background(Color.accentColor.opacity(0.15), in: Capsule())
							.foregroundStyle(Color.accentColor)
						Spacer()
						Menu {
							Picker(String.localized("Sort By"), selection: sortBinding) {
								ForEach(ChannelSort.allCases, id: \.self) { Text(verbatim: String.localized($0.rawValue)).tag($0) }
							}
						} label: {
							Label(String.localized(sort.rawValue), systemImage: "arrow.up.arrow.down")
								.font(.wasm(.subheadline).weight(.semibold))
						}
					}.telegramRow()
					if !pinnedChannels.isEmpty {
						Label("Pinned", systemImage: "pin.fill")
							.font(.wasm(.subheadline).bold()).foregroundStyle(Color.accentColor)
							.telegramRow()
						ForEach(Array(pinnedChannels.enumerated()), id: \.element.id) { index, chat in
							channelRow(chat, index: index)
						}
						if !unpinnedChannels.isEmpty {
							Text("All channels").font(.wasm(.subheadline).bold()).foregroundStyle(.secondary)
								.telegramRow()
						}
					}
					ForEach(Array(unpinnedChannels.enumerated()), id: \.element.id) { index, chat in
						channelRow(chat, index: index + pinnedChannels.count)
					}
					.animation(.spring(response: 0.5, dampingFraction: 0.82), value: pinnedIdsRaw)
					.animation(.spring(response: 0.45, dampingFraction: 0.85), value: channels.map(\.id))
					.animation(.spring(response: 0.4, dampingFraction: 0.85), value: search)
				} else if model.isRestoring || (model.isConnected && (isRefreshing || !appeared)) {
					TelegramSkeletonRows().telegramRow()
				} else if model.isConnected {
					ContentUnavailableViewCompat(title: String.localized("No channels with files"),
						systemImage: "paperplane", message: String.localized("Channels and groups containing IPA, dylib or deb files will appear here.")).telegramRow()
				}
		}
		.listStyle(.plain)
		.scrollContentBackground(.hidden)
		.telegramLandscapeColumn()
		.wasmPullRefresh(model: _pullRefresh, space: "wasmTelegramScroll") { await refreshChannels() }
		.background(TelegramBackdrop())
		.navigationTitle("IPAs from Telegram")
		.searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search channels")
		.onAppear {
			apiId = model.credentials.apiId
			apiHash = model.credentials.apiHash
			phone = model.credentials.phone
			showAccount = false
			model.restoreSessionIfNeeded()
			_openDeepLinkedChat()
			Task { await model.checkPinnedChannelsForNewFiles() }
			withAnimation { appeared = true }
		}
		.onChange(of: pinnedNotifications) { enabled in
			guard enabled else { return }
			Task {
				// Ask once, seed baselines so old files don't alert, then check.
				if await UpdateNotifications.ensureAuthorization() {
					await model.seedAllPinnedBaselines()
					await model.checkPinnedChannelsForNewFiles(force: true)
				} else {
					pinnedNotifications = false
					model.errorMessage = String.localized("Notifications are off for WasmSign in iOS Settings, so pinned-channel alerts can't be delivered.")
				}
			}
		}
		.onChange(of: model.isConnected) { connected in
			if connected { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { showAccount = false } }
		}
		.onChange(of: model.chats) { _ in _openDeepLinkedChat() }
		.background { NavigationLink(isActive: Binding(get: { _deepLinkedChat != nil }, set: { if !$0 { _deepLinkedChat = nil } })) { if let chat = _deepLinkedChat { TelegramChatFilesView(chat: chat) } } label: { EmptyView() }.hidden() }
	}

	private func _openDeepLinkedChat() {
		guard _deepLinkedChat == nil, let initialChatID,
		      let chat = model.chats.first(where: { $0.id == initialChatID })
		else { return }
		_deepLinkedChat = chat
	}

	@ViewBuilder
	private func channelRow(_ chat: TelegramChatSummary, index: Int) -> some View {
		NavigationLink { TelegramChatFilesView(chat: chat) } label: {
			ChannelCard(chat: chat, pinned: isPinned(chat))
		}
		.buttonStyle(PressableStyle())
		.swipeActions(edge: .leading, allowsFullSwipe: true) {
			Button { togglePin(chat) } label: {
				Label(isPinned(chat) ? String.localized("Unpin") : String.localized("Pin"),
				      systemImage: isPinned(chat) ? "pin.slash.fill" : "pin.fill")
			}.tint(.orange)
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: false) {
			Button { UIPasteboard.general.string = chat.title; TelegramHaptics.tap() } label: {
				Label("Copy", systemImage: "doc.on.doc")
			}.tint(.gray)
			Button { Task { await refreshChannels() } } label: {
				Label("Refresh", systemImage: "arrow.clockwise")
			}.tint(.blue)
		}
		.contextMenu {
			Button { togglePin(chat) } label: {
				Label(isPinned(chat) ? String.localized("Unpin from top") : String.localized("Pin to top"),
				      systemImage: isPinned(chat) ? "pin.slash.fill" : "pin.fill")
			}
			Label(chat.isChannel ? "Channel" : "Group", systemImage: chat.isChannel ? "megaphone.fill" : "person.2.fill")
			Button { UIPasteboard.general.string = chat.title; TelegramHaptics.tap() } label: {
				Label("Copy name", systemImage: "doc.on.doc")
			}
			Button { Task { await refreshChannels() } } label: {
				Label("Refresh channels", systemImage: "arrow.clockwise")
			}
		} preview: { ChannelCard(chat: chat, pinned: isPinned(chat)).frame(width: 320) }
		.opacity(appeared ? 1 : 0)
		.offset(y: appeared ? 0 : 18)
		.animation(.spring(response: 0.5, dampingFraction: 0.82).delay(Double(min(index, 8)) * 0.045), value: appeared)
		.transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.94)).combined(with: .move(edge: .bottom)),
		                        removal: .opacity.combined(with: .scale(scale: 0.96))))
		.telegramRow()
	}

	private func actionCard(icon: String, title: String, subtitle: String) -> some View {
		HStack(spacing: 10) {
			Image(systemName: icon).font(.wasm(.title3)).foregroundStyle(Color.accentColor)
			VStack(alignment: .leading, spacing: 2) {
				Text(title).font(.wasm(.subheadline).weight(.semibold)).foregroundStyle(.primary)
					.lineLimit(1).minimumScaleFactor(0.8)
				Text(subtitle).font(.wasm(.caption)).foregroundStyle(.secondary).lineLimit(1)
			}
			Spacer(minLength: 0)
		}
		.padding(13).frame(maxWidth: .infinity, alignment: .leading)
		.telegramGlass(corner: 20)
		.contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
	}

	/// Local alerts for new files in pinned channels. Timing is stated
	/// honestly: checks run on open and in background refresh when iOS
	/// allows it — iOS decides when, so alerts can be delayed.
	private var pinnedNotificationsCard: some View {
		VStack(alignment: .leading, spacing: 6) {
			Toggle(isOn: $pinnedNotifications) {
				Label(String.localized("New-file alerts for pinned channels"), systemImage: "bell.badge.fill")
					.font(.wasm(.subheadline).weight(.semibold))
			}
			.disabled(pinnedIds.isEmpty)
			Text(pinnedIds.isEmpty
			     ? String.localized("Pin a channel first (swipe it right), then turn this on.")
			     : String.localized("Checked when WasmSign opens and during background refresh when iOS allows it. iOS decides the timing, so alerts may be delayed."))
				.font(.wasm(.caption)).foregroundStyle(.secondary)
		}
		.padding(14).telegramGlass(corner: 20)
	}

	private func refreshChannels() async {
		guard !isRefreshing else { return }
		if !model.isConnected { model.restoreSessionIfNeeded(); return }
		isRefreshing = true
		TelegramHaptics.tap()
		await model.connect(code: nil)
		withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { isRefreshing = false }
		TelegramHaptics.success()
	}

	private var header: some View {
		HStack(spacing: 14) {
			ZStack {
				Circle().fill(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
				Image(systemName: "paperplane.fill").font(.wasm(.title2)).foregroundStyle(.white)
					.offset(x: -1, y: 1)
			}.frame(width: 54, height: 54)
			.scaleEffect(model.isConnected ? 1 : 0.94)
			.shadow(color: .blue.opacity(model.isConnected ? 0.35 : 0.12), radius: 10, y: 4)
			.animation(.spring(response: 0.45, dampingFraction: 0.7), value: model.isConnected)
			VStack(alignment: .leading, spacing: 2) {
				Text("Telegram Files").font(.wasm(.title2).bold())
				Text(verbatim: model.isConnected ? String.localized("%lld channels & groups", arguments: model.chats.count) : model.isRestoring ? String.localized("Restoring your session…") : String.localized("Your channels, your files"))
					.font(.wasm(.subheadline)).foregroundStyle(.secondary)
			}
			Spacer()
			if model.isConnected {
				Button { TelegramHaptics.tap(); withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { showAccount.toggle() } } label: {
					Image(systemName: "person.crop.circle").font(.wasm(.title3))
				}
			}
		}
		.padding(.top, 6)
	}

	private var accountCard: some View {
		VStack(spacing: 12) {
			TelegramField(icon: "number", title: String.localized("API ID (my.telegram.org)"), text: $apiId, keyboard: .numberPad)
			TelegramField(icon: "key.fill", title: String.localized("API Hash"), text: $apiHash, secure: true)
			TelegramField(icon: "phone.fill", title: String.localized("Phone number (+20…)"), text: $phone, keyboard: .phonePad)
			TelegramField(icon: "lock.shield.fill", title: String.localized("Login code (when asked)"), text: $code, keyboard: .numberPad)
			TelegramField(icon: "lock.fill", title: String.localized("Two-step password (if asked)"), text: $password, secure: true)
			Button {
				TelegramHaptics.tap()
				model.credentials.apiId = apiId
				model.credentials.apiHash = apiHash
				model.credentials.phone = phone
				Task { await model.connect(code: code.isEmpty ? nil : code, password: password.isEmpty ? nil : password) }
			} label: {
				Label(model.isConnected ? String.localized("Connected") : String.localized("Connect Telegram"),
				      systemImage: model.isConnected ? "checkmark.circle.fill" : "paperplane.fill")
					.font(.wasm(.headline)).frame(maxWidth: .infinity).padding(.vertical, 13)
			}
			.buttonStyle(.wasmGlass(corner: 16, padded: false, emphasized: true))
			.scaleEffect(model.isConnected ? 1.0 : 0.99)
			.animation(.spring(response: 0.35, dampingFraction: 0.7), value: model.isConnected)
			.disabled(apiId.isEmpty || apiHash.isEmpty || phone.isEmpty)
			if model.credentials.isConfigured {
				Button("Disconnect & forget account", role: .destructive) { model.disconnect() }
					.font(.wasm(.subheadline).weight(.semibold))
			}
			Text("Login stays only on this iPhone, encrypted in Keychain. Files come straight from Telegram.")
				.font(.wasm(.caption)).foregroundStyle(.secondary).multilineTextAlignment(.center)
		}
		.padding(16).telegramGlass(corner: 24)
		.transition(.opacity.combined(with: .move(edge: .top)))
	}
}

struct ChannelCard: View {
	let chat: TelegramChatSummary
	var pinned = false
	var body: some View {
		HStack(spacing: 13) {
			ChannelAvatar(chat: chat, size: 56)
			VStack(alignment: .leading, spacing: 3) {
				Text(chat.title).font(.wasm(.headline)).lineLimit(1).foregroundStyle(.primary)
				Label(chat.isChannel ? "Channel" : "Group",
				      systemImage: chat.isChannel ? "megaphone.fill" : "person.2.fill")
					.font(.wasm(.caption).weight(.medium)).foregroundStyle(.secondary)
			}
			Spacer()
			if pinned {
				Image(systemName: "pin.fill").font(.wasm(.caption).bold())
					.foregroundStyle(.orange)
					.rotationEffect(.degrees(35))
					.transition(.scale.combined(with: .opacity))
			}
			if chat.fileCount > 0 {
				Text("\(chat.fileCount)").font(.wasm(.caption).bold())
					.padding(.horizontal, 9).padding(.vertical, 4)
					.background(Color.accentColor, in: Capsule()).foregroundStyle(.white)
			}
		}
		.padding(13).telegramGlass(corner: 22)
	}
}

/// Original channel photo when cached, gradient initials otherwise.
struct ChannelAvatar: View {
	let chat: TelegramChatSummary
	var size: CGFloat = 56
	var body: some View {
		Group {
			if let path = chat.photoPath, let image = LocalImageCache.image(atPath: path) {
				Image(uiImage: image).resizable().scaledToFill()
			} else {
				ZStack {
					LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
					Text(initials).font(.wasm(size: size * 0.36, weight: .bold))
						.foregroundStyle(.white)
				}
			}
		}
		.frame(width: size, height: size)
		.clipShape(Circle())
		.overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
		.shadow(color: .black.opacity(0.12), radius: 3, y: 1)
	}
	private var initials: String {
		chat.title.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
	}
	private var palette: [Color] {
		let sets: [[Color]] = [[.cyan, .blue], [.purple, .pink], [.orange, .red],
		                       [.green, .teal], [.indigo, .purple], [.pink, .orange]]
		return sets[abs(Int(chat.id % Int64(sets.count)))]
	}
}

struct TelegramChatFilesView: View {
	let chat: TelegramChatSummary
	@ObservedObject private var model = TelegramFilesModel.shared
	@State private var search = ""
	@State private var filter: TelegramFileKind?
	@AppStorage("telegramFileSort") private var sortRaw = FileSort.newest.rawValue
	private var sort: FileSort { FileSort(rawValue: sortRaw) ?? .newest }
	private var sortBinding: Binding<FileSort> {
		Binding(get: { sort }, set: { sortRaw = $0.rawValue })
	}
	@State private var _pullRefresh = HomePullRefreshModel()
	@State private var downloading: Set<Int64> = []
	@State private var done: Set<Int64> = []
	@State private var appeared = false
	@State private var isRefreshing = false

	enum FileSort: String, CaseIterable {
		case newest = "Date (Newest First)"
		case oldest = "Date (Oldest First)"
		case name = "Name"
		case size = "Largest"
	}

	private var files: [TelegramChatFile] {
		var out = model.files.filter { $0.chatId == chat.id }
		if let filter { out = out.filter { $0.kind == filter } }
		if !search.isEmpty { out = out.filter { $0.filename.localizedCaseInsensitiveContains(search) } }
		switch sort {
		case .newest: return out.sorted(by: Self.newestFirst)
		case .oldest: return out.sorted(by: Self.oldestFirst)
		case .name: return out.sorted { $0.filename.localizedCaseInsensitiveCompare($1.filename) == .orderedAscending }
		case .size: return out.sorted { $0.size > $1.size }
		}
	}

	/// Message-date order; unknown (epoch) dates sink to the end in
	/// both directions, filename then id break ties (stable).
	private static func newestFirst(_ a: TelegramChatFile, _ b: TelegramChatFile) -> Bool {
		let x = a.date.timeIntervalSince1970, y = b.date.timeIntervalSince1970
		if (x <= 0) != (y <= 0) { return y <= 0 }
		if x != y { return x > y }
		return (a.filename, a.id) < (b.filename, b.id)
	}
	private static func oldestFirst(_ a: TelegramChatFile, _ b: TelegramChatFile) -> Bool {
		let x = a.date.timeIntervalSince1970, y = b.date.timeIntervalSince1970
		if (x <= 0) != (y <= 0) { return y <= 0 }
		if x != y { return x < y }
		return (a.filename, a.id) < (b.filename, b.id)
	}

	var body: some View {
		List {
				WasmPullMarker(model: _pullRefresh, space: "wasmTelegramChatScroll")
				HStack(spacing: 13) {
					ChannelAvatar(chat: chat, size: 62)
					VStack(alignment: .leading, spacing: 2) {
						Text(chat.title).font(.wasm(.title3).bold()).lineLimit(2)
						Text("\(files.count) files").font(.wasm(.subheadline)).foregroundStyle(.secondary)
					}
					Spacer()
					Menu {
						Picker(String.localized("Sort By"), selection: sortBinding) {
							ForEach(FileSort.allCases, id: \.self) { Text(verbatim: String.localized($0.rawValue)).tag($0) }
						}
					} label: {
						Label(String.localized(sort.rawValue), systemImage: "arrow.up.arrow.down")
							.font(.wasm(.subheadline).weight(.semibold))
					}
				}.telegramRow()
				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 8) {
						chip(nil, "All")
						ForEach(TelegramFileKind.allCases, id: \.self) { chip($0, $0.rawValue.uppercased()) }
					}.padding(.horizontal, 2)
				}.telegramRow()
				if let error = model.errorMessage {
					Label(error, systemImage: "exclamationmark.triangle.fill")
						.font(.wasm(.footnote)).foregroundStyle(.orange)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(14).telegramGlass(corner: 18).telegramRow()
				}
				if files.isEmpty && (isRefreshing || !appeared) {
					TelegramSkeletonRows().telegramRow()
				} else if files.isEmpty {
					ContentUnavailableViewCompat(title: String.localized("No files"), systemImage: "doc.badge.plus",
						message: String.localized("No IPA, dylib or deb files match here.")).telegramRow()
				} else {
						ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
							fileRow(file)
								.opacity(appeared ? 1 : 0)
								.offset(y: appeared ? 0 : 16)
								.animation(.spring(response: 0.5, dampingFraction: 0.82).delay(Double(min(index, 8)) * 0.04), value: appeared)
								.transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.95)),
								                        removal: .opacity.combined(with: .move(edge: .trailing))))
								.telegramRow()
						}
					.animation(.spring(response: 0.4, dampingFraction: 0.85), value: files.map(\.id))
					.animation(.spring(response: 0.38, dampingFraction: 0.85), value: search)
					.animation(.spring(response: 0.38, dampingFraction: 0.85), value: filter)
				}
		}
		.listStyle(.plain)
		.scrollContentBackground(.hidden)
		.telegramLandscapeColumn()
		.wasmPullRefresh(model: _pullRefresh, space: "wasmTelegramChatScroll") {
			isRefreshing = true
			await model.open(chat)
			withAnimation { isRefreshing = false }
		}
		.background(TelegramBackdrop())
		.navigationTitle(chat.title)
		.navigationBarTitleDisplayMode(.inline)
		.searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search files")
		.task { await model.open(chat); withAnimation { appeared = true } }
	}

	private func chip(_ kind: TelegramFileKind?, _ title: String) -> some View {
		Button { TelegramHaptics.tap(); withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { filter = kind } } label: {
			Text(title).font(.wasm(.subheadline).weight(.semibold))
				.foregroundStyle(Color.wasmAction)
				.padding(.horizontal, 14).padding(.vertical, 8)
				.wasmGlassButton(corner: 17, emphasized: filter == kind)
		}.buttonStyle(PressableStyle(scale: 0.92))
	}

	private func fileRow(_ file: TelegramChatFile) -> some View {
		// Whole row is the download button — tapping the file itself downloads it.
		Button { startDownload(file) } label: {
			HStack(spacing: 12) {
				ZStack {
					RoundedRectangle(cornerRadius: 13, style: .continuous).fill(kindColor(file.kind).gradient)
					Image(systemName: kindIcon(file.kind)).font(.wasm(.title3)).foregroundStyle(.white)
				}.frame(width: 48, height: 48)
				VStack(alignment: .leading, spacing: 3) {
					Text(file.filename).font(.wasm(.subheadline).weight(.semibold)).lineLimit(2)
					HStack(spacing: 6) {
						Text((file.kind?.rawValue ?? "file").uppercased()).font(.wasm(.caption2).bold())
							.padding(.horizontal, 6).padding(.vertical, 2)
							.background(kindColor(file.kind).opacity(0.15), in: Capsule())
							.foregroundStyle(kindColor(file.kind))
						Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
						Text("·")
						Text(file.date, style: .date)
					}.font(.wasm(.caption)).foregroundStyle(.secondary)
					if downloading.contains(file.id) {
						ProgressView(value: model.downloadProgress[file.id] ?? 0)
							.tint(kindColor(file.kind))
					}
				}
				Spacer()
				if downloading.contains(file.id) {
					DownloadRing(progress: model.downloadProgress[file.id] ?? 0, color: kindColor(file.kind))
						.transition(.scale.combined(with: .opacity))
				} else if done.contains(file.id) {
					SuccessCheck()
						.transition(.scale(scale: 0.4).combined(with: .opacity))
				} else {
					Image(systemName: "arrow.down.circle.fill")
						.font(.wasm(size: 30))
						.foregroundStyle(Color.accentColor)
						.transition(.scale.combined(with: .opacity))
				}
			}
			.padding(12).telegramGlass(corner: 20)
			.contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
		}
		.buttonStyle(PressableStyle())
		.disabled(downloading.contains(file.id))
		.contextMenu {
			Button { startDownload(file) } label: { Label("Download", systemImage: "arrow.down.circle") }
			Button { UIPasteboard.general.string = file.filename; TelegramHaptics.tap() } label: {
				Label("Copy filename", systemImage: "doc.on.doc")
			}
			Label(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file), systemImage: "externaldrive")
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: true) {
			Button { startDownload(file) } label: { Label("Download", systemImage: "arrow.down.circle.fill") }
				.tint(.blue)
			Button { UIPasteboard.general.string = file.filename; TelegramHaptics.tap() } label: {
				Label("Copy", systemImage: "doc.on.doc")
			}.tint(.gray)
		}
	}

	private func startDownload(_ file: TelegramChatFile) {
		guard !downloading.contains(file.id) else { return }
		TelegramHaptics.tap()
		withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { _ = downloading.insert(file.id) }
		Task {
			let ok = await model.downloadAndImport(file)
			withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) {
				downloading.remove(file.id)
				if ok { _ = done.insert(file.id) }
			}
			if ok { TelegramHaptics.success() } else { TelegramHaptics.error() }
		}
	}

	private func kindIcon(_ kind: TelegramFileKind?) -> String {
		switch kind { case .ipa: return "app.fill"; case .dylib, .deb: return "puzzlepiece.extension.fill"; case nil: return "doc.fill" }
	}
	private func kindColor(_ kind: TelegramFileKind?) -> Color {
		switch kind { case .ipa: return .blue; case .dylib: return .purple; case .deb: return .orange; case nil: return .gray }
	}
}

// MARK: - Shared pieces

struct TelegramField: View {
	let icon: String
	let title: String
	@Binding var text: String
	var keyboard: UIKeyboardType = .default
	var secure = false
	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: icon).foregroundStyle(Color.accentColor).frame(width: 22)
			if secure { SecureField(title, text: $text) }
			else { TextField(title, text: $text).keyboardType(keyboard).autocorrectionDisabled() }
		}
		.padding(.horizontal, 13).padding(.vertical, 12)
		.background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
	}
}

struct TelegramBackdrop: View {
	var body: some View {
		ZStack {
			Color(.systemGroupedBackground)
			LinearGradient(colors: [.cyan.opacity(0.16), .clear, .blue.opacity(0.10)],
			               startPoint: .topLeading, endPoint: .bottomTrailing)
		}.ignoresSafeArea()
	}
}

struct ContentUnavailableViewCompat: View {
	let title: String
	let systemImage: String
	let message: String
	var body: some View {
		VStack(spacing: 10) {
			Image(systemName: systemImage).font(.wasm(.largeTitle)).foregroundStyle(.secondary)
			Text(title).font(.wasm(.headline))
			Text(message).font(.wasm(.subheadline)).foregroundStyle(.secondary).multilineTextAlignment(.center)
		}.padding(28).frame(maxWidth: .infinity).telegramGlass(corner: 24)
	}
}

extension View {
	/// Real Liquid Glass on iOS 26+, material glass below it.
	func telegramGlass(corner: CGFloat) -> some View {
		modifier(TelegramGlass(corner: corner))
	}
	/// Invisible List row so native swipe actions work with the glass design.
	func telegramRow() -> some View {
		listRowBackground(Color.clear)
			.listRowSeparator(.hidden)
			.listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
	}
}

/// Phone landscape: Telegram rows cap at a centred 760pt
/// column instead of stretching edge to edge; portrait
/// (narrower than the cap) is unchanged.
struct TelegramLandscapeColumn: ViewModifier {
	@Environment(\.verticalSizeClass) private var _verticalSizeClass
	func body(content: Content) -> some View {
		content
			.frame(maxWidth: _verticalSizeClass == .compact ? 760 : .infinity)
			.frame(maxWidth: .infinity, alignment: .center)
	}
}

extension View {
	func telegramLandscapeColumn() -> some View {
		modifier(TelegramLandscapeColumn())
	}
}

struct TelegramGlass: ViewModifier {
	let corner: CGFloat
	func body(content: Content) -> some View {
		// Same white/black clear glass as every button in the
		// app (surface: cards contain real buttons).
		content
			.wasmGlassSurface(corner: corner)
			.shadow(color: .black.opacity(0.06), radius: 4, y: 2)
	}
}

// MARK: - Interactivity

enum TelegramHaptics {
	static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
	static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
	static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

/// Press scale + haptic feedback for cards, rows and chips.
/// Now the shared WasmPressStyle (WasmMotion.swift): same
/// scale/haptic, spring in the 0.35–0.5 band, transform
/// only (the old brightness dip forced a filter pass), and
/// Reduce Motion swaps the scale for a plain fade.
typealias PressableStyle = WasmPressStyle

/// Animated circular download progress with percentage.
struct DownloadRing: View {
	let progress: Double
	let color: Color
	var body: some View {
		ZStack {
			Circle().stroke(color.opacity(0.18), lineWidth: 4)
			Circle()
				.trim(from: 0, to: max(0.02, min(1, progress)))
				.stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
				.rotationEffect(.degrees(-90))
				.animation(.easeInOut(duration: 0.25), value: progress)
			Text("\(Int(progress * 100))")
				.font(.wasm(.caption2).bold()).monospacedDigit().foregroundStyle(color)
		}
		.frame(width: 38, height: 38)
	}
}

/// Springy success checkmark.
struct SuccessCheck: View {
	@State private var shown = false
	var body: some View {
		Image(systemName: "checkmark.circle.fill")
			.font(.wasm(size: 30))
			.foregroundStyle(.green)
			.scaleEffect(shown ? 1 : 0.3)
			.rotationEffect(.degrees(shown ? 0 : -25))
			.onAppear {
				withAnimation(.spring(response: 0.45, dampingFraction: 0.55)) { shown = true }
			}
	}
}

/// Shimmering skeleton rows while channels/files load.
struct TelegramSkeletonRows: View {
	@State private var phase: CGFloat = -1
	var body: some View {
		VStack(spacing: 10) {
			ForEach(0..<5, id: \.self) { _ in
				HStack(spacing: 13) {
					Circle().fill(Color.primary.opacity(0.08)).frame(width: 56, height: 56)
					VStack(alignment: .leading, spacing: 7) {
						RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.09))
							.frame(width: 150, height: 13)
						RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06))
							.frame(width: 90, height: 10)
					}
					Spacer()
				}
				.padding(13)
				.telegramGlass(corner: 22)
				.overlay(
					LinearGradient(colors: [.clear, .white.opacity(0.18), .clear],
					               startPoint: .leading, endPoint: .trailing)
						.offset(x: phase * 320)
						.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
				)
			}
		}
		.onAppear {
			withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) { phase = 1.6 }
		}
		.transition(.opacity)
	}
}
