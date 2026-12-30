import SwiftUI
import UIKit
import NimbleExtensions

/// Join a channel/group by invite link (t.me/+…) or public username
/// (@name / t.me/name). Always previews first; nothing joins sight-unseen,
/// and a join-request link says so before the button is tapped.
struct TelegramJoinChannelView: View {
	@ObservedObject private var model = TelegramFilesModel.shared
	@Environment(\.dismiss) private var dismiss
	@State private var input = ""
	@State private var preview: TelegramJoinPreview?
	@State private var joined: TelegramChatSummary?
	@State private var joinedWasRequest = false
	@State private var isWorking = false
	@State private var errorMessage: String?

	private var target: TelegramJoinTarget? { TelegramJoinTarget.parse(input) }

	var body: some View {
		List {
			VStack(spacing: 12) {
				TelegramField(icon: "link", title: String.localized("Invite link or @username"), text: $input)
				HStack(spacing: 10) {
					Button {
						if let pasted = UIPasteboard.general.string {
							input = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
							preview = nil; errorMessage = nil
						}
						TelegramHaptics.tap()
					} label: {
						Label(String.localized("Paste"), systemImage: "doc.on.clipboard")
							.font(.wasm(.subheadline).weight(.semibold))
							.frame(maxWidth: .infinity).padding(.vertical, 11)
					}
					.buttonStyle(.wasmGlass(corner: 14, padded: false))
					Button { Task { await check() } } label: {
						HStack {
							if isWorking && preview == nil { ProgressView() }
							Text(verbatim: String.localized("Check")).font(.wasm(.headline))
						}
						.frame(maxWidth: .infinity).padding(.vertical, 11)
					}
					.buttonStyle(.wasmGlass(corner: 14, padded: false, emphasized: true))
					.disabled(target == nil || isWorking || !model.isConnected)
				}
				Text(verbatim: String.localized("Examples: t.me/+AbCdEf…, t.me/channelname or @channelname. Joining adds your Telegram account as a member."))
					.font(.wasm(.caption)).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.padding(16).telegramGlass(corner: 24).telegramRow()

			if !model.isConnected {
				ContentUnavailableViewCompat(
					title: String.localized("Not connected"),
					systemImage: "paperplane",
					message: String.localized("Connect Telegram first, then join channels from here."))
					.telegramRow()
			}
			if let errorMessage {
				Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
					.font(.wasm(.footnote)).foregroundStyle(.orange)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(14).telegramGlass(corner: 18).telegramRow()
			}
			if let preview, joined == nil {
				previewCard(preview).telegramRow()
			}
			if let joined {
				joinedCard(joined).telegramRow()
			}
		}
		.listStyle(.plain)
		.scrollContentBackground(.hidden)
		.telegramLandscapeColumn()
		.background(TelegramBackdrop())
		.navigationTitle(String.localized("Join channel"))
		.navigationBarTitleDisplayMode(.inline)
		.onAppear { model.restoreSessionIfNeeded() }
		.onChange(of: input) { _ in
			// A changed link invalidates the old preview.
			if preview?.target != target { preview = nil }
			joined = nil
		}
	}

	private func previewCard(_ preview: TelegramJoinPreview) -> some View {
		VStack(spacing: 12) {
			HStack(spacing: 13) {
				ChannelAvatar(chat: TelegramChatSummary(id: 0, title: preview.title,
				                                        isChannel: preview.isChannel ?? true, fileCount: 0),
				              size: 56)
				VStack(alignment: .leading, spacing: 3) {
					Text(preview.title).font(.wasm(.headline)).lineLimit(2)
					Text(previewSubtitle(preview)).font(.wasm(.caption)).foregroundStyle(.secondary)
				}
				Spacer()
			}
			if preview.createsJoinRequest {
				Label(String.localized("This link sends a join request. An admin has to approve it before files appear."),
				      systemImage: "hourglass")
					.font(.wasm(.footnote)).foregroundStyle(.orange)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			Button { Task { await join(preview) } } label: {
				HStack {
					if isWorking { ProgressView().tint(.white) }
					Label(preview.createsJoinRequest
					      ? String.localized("Send join request")
					      : String.localized("Join"),
					      systemImage: "person.badge.plus.fill")
						.font(.wasm(.headline))
				}
				.frame(maxWidth: .infinity).padding(.vertical, 13)
			}
			.buttonStyle(.wasmGlass(corner: 16, padded: false, emphasized: true))
			.disabled(isWorking)
		}
		.padding(16).telegramGlass(corner: 24)
		.transition(.opacity.combined(with: .move(edge: .top)))
	}

	private func previewSubtitle(_ preview: TelegramJoinPreview) -> String {
		var parts: [String] = []
		if let isChannel = preview.isChannel {
			parts.append(isChannel ? String.localized("Channel") : String.localized("Group"))
		} else {
			parts.append(String.localized("Channel or group"))
		}
		if let count = preview.memberCount {
			parts.append(String.localized("%lld members", arguments: count))
		}
		return parts.joined(separator: " · ")
	}

	private func joinedCard(_ chat: TelegramChatSummary) -> some View {
		VStack(spacing: 12) {
			SuccessCheck()
			Text(joinedWasRequest
			     ? String.localized("Join request sent to %@", arguments: chat.title)
			     : String.localized("Joined %@", arguments: chat.title))
				.font(.wasm(.headline)).multilineTextAlignment(.center)
			NavigationLink { TelegramChatFilesView(chat: chat) } label: {
				Label(String.localized("Open channel files"), systemImage: "folder.fill")
					.font(.wasm(.headline)).frame(maxWidth: .infinity).padding(.vertical, 13)
			}
			.buttonStyle(.wasmGlass(corner: 16, padded: false, emphasized: true))
			Button(String.localized("Done")) { dismiss() }
				.font(.wasm(.subheadline).weight(.semibold))
		}
		.padding(16).telegramGlass(corner: 24)
		.transition(.opacity.combined(with: .scale(scale: 0.96)))
	}

	private func check() async {
		guard let target, !isWorking else { return }
		TelegramHaptics.tap()
		isWorking = true; errorMessage = nil; joined = nil
		defer { isWorking = false }
		do {
			withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { preview = nil }
			let found = try await model.previewJoin(target)
			withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { preview = found }
		} catch {
			errorMessage = telegramErrorMessage(error)
			TelegramHaptics.error()
		}
	}

	private func join(_ preview: TelegramJoinPreview) async {
		guard !isWorking else { return }
		TelegramHaptics.tap()
		isWorking = true; errorMessage = nil
		defer { isWorking = false }
		do {
			let chat = try await model.join(preview.target)
			joinedWasRequest = preview.createsJoinRequest
			withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { joined = chat }
			TelegramHaptics.success()
		} catch {
			errorMessage = telegramErrorMessage(error)
			TelegramHaptics.error()
		}
	}
}
