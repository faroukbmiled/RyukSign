import SwiftUI

/// Settings → IPAs from Telegram, and the Telegram entry in Sources.
struct TelegramFilesView: View {
	@ObservedObject private var model = TelegramFilesModel.shared
	@State private var apiId = ""
	@State private var apiHash = ""
	@State private var phone = ""
	@State private var code = ""
	@State private var password = ""

	var body: some View {
		Form {
			Section {
				TextField("API ID (from my.telegram.org)", text: $apiId).keyboardType(.numberPad)
				SecureField("API Hash", text: $apiHash)
				TextField("Phone number (+20…)", text: $phone).keyboardType(.phonePad)
				TextField("Login code (when asked)", text: $code).keyboardType(.numberPad)
				SecureField("Two-step password (if asked)", text: $password)
			} header: { Text("Your Telegram account") } footer: {
				Text("Login stays only on this iPhone, encrypted in Keychain. RyukSign never sees or sends your session anywhere; files come straight from Telegram.")
			}
			Section {
				Button(model.isConnected ? "Connected" : "Connect Telegram") {
					model.credentials.apiId = apiId
					model.credentials.apiHash = apiHash
					model.credentials.phone = phone
					Task { await model.connect(code: code.isEmpty ? nil : code, password: password.isEmpty ? nil : password) }
				}.disabled(apiId.isEmpty || apiHash.isEmpty || phone.isEmpty)
				if model.credentials.isConfigured {
					Button("Disconnect & forget account", role: .destructive) { model.disconnect() }
				}
			}
			if !model.chats.isEmpty {
				Section("Channels & groups with files") {
					ForEach(model.chats) { chat in
						NavigationLink {
							TelegramChatFilesView(chat: chat)
						} label: {
							Label(chat.title, systemImage: chat.isChannel ? "megaphone" : "bubble.left")
							Spacer()
							if chat.fileCount > 0 { Text("\(chat.fileCount)").foregroundStyle(.secondary) }
						}
					}
				}
			}
			if let error = model.errorMessage {
				Section { Text(error).foregroundStyle(.secondary) }
			}
		}
		.navigationTitle("IPAs from Telegram")
		.onAppear {
			apiId = model.credentials.apiId
			apiHash = model.credentials.apiHash
			phone = model.credentials.phone
		}
	}
}

struct TelegramChatFilesView: View {
	let chat: TelegramChatSummary
	@ObservedObject private var model = TelegramFilesModel.shared
	var body: some View {
		List(model.files) { file in
			HStack {
				Image(systemName: file.kind == .ipa ? "app" : "puzzlepiece.extension")
				VStack(alignment: .leading) {
					Text(file.filename).lineLimit(1)
					Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
						.font(.caption).foregroundStyle(.secondary)
				}
				Spacer()
				Button { Task { await model.downloadAndImport(file) } } label: {
					Image(systemName: "arrow.down.circle")
				}
			}
		}
		.navigationTitle(chat.title)
		.task { await model.open(chat) }
	}
}
