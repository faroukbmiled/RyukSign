//
//  RyukSignApp.swift / AppDelegate
//  RyukSign
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import UserNotifications
import Nuke
import IDeviceSwift
import BackgroundTasks
import OSLog

@main
struct RyukSignApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    let heartbeat = HeartbeatManager.shared

    @StateObject var downloadManager = DownloadManager.shared
    @StateObject private var tabSelection = TabSelectionObserver.shared
    @StateObject private var selfUpdate = SelfUpdateManager.shared
    @StateObject private var _downloads = DownloadsNavigator.shared
    @AppStorage(DownloadDisplay.key) private var _downloadDisplay = DownloadDisplay.floating
    @AppStorage(AppLanguage.storageKey) private var _appLanguage = AppLanguage.english.rawValue
    @State private var _splashVisible = true
    @State private var _resumeTask: Task<Void, Never>?
    @State private var _backgroundedAt: Date?
    let storage = Storage.shared

    private var _language: AppLanguage { AppLanguage(rawValue: _appLanguage) ?? .english }

    private var activeManualDownloads: [Download] {
        downloadManager.manualDownloads.filter { 
            $0.isActive || $0.progress > 0 || $0.unpackageProgress > 0 
        }
    }
    
    private var activeNonManualDownloads: [Download] {
        downloadManager.nonManualDownloads.filter { 
            $0.isActive || $0.progress > 0 || $0.unpackageProgress > 0 
        }
    }
    
    private var hasActiveDownloads: Bool {
        !activeManualDownloads.isEmpty || !activeNonManualDownloads.isEmpty
    }
    
    init() {
        // Before anything writes defaults or builds UI: English on first
        // launch, existing users keep their language.
        AppLanguage.prepareAtLaunch()
        // Navigation/tab chrome follows the chosen font from
        // the first frame, not only after Settings is opened.
        AppFont.applyToUIKitChrome()
        // First frame must match the splash: named color resolves
        // light/dark with the window's trait collection, so no
        // white flash between launch screen and Home in dark mode.
        if let splash = UIColor(named: "WasmSplashBackground") {
            UIWindow.appearance().backgroundColor = splash
        }
        UserDefaults.standard.register(defaults: [
            "Feather.serverMethod": 0, // Fully Local signing
            "Feather.backgroundDownloadHeaderStartState": "collapsed",
            "Feather.showDownloadHeaderInSourcesTab": true,
			"Feather.sourcesShowUpdatesAsTab": true,
            "Feather.dynamicOverlaySize": true,
            DownloadManager.keepRecentKey: true
        ])
        Trash.purge()
        // Built-in TryBox source: seeded once, before the
        // launch catalog load below so it paints with the rest.
        BuiltInSources.seedIfNeeded()
        // Categories must exist before any background notification is
        // posted, or iOS collapses them into the generic summary.
        NotificationRouter.registerCategories()
        if !UserDefaults.standard.bool(forKey: "wasm.notifications.v57Reset") {
            UserDefaults.standard.set(true, forKey: "wasm.notifications.v57Reset")
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        }
        // Self-heal a dangling alternate icon: iOS keeps the chosen
        // alternate across updates, and if an older signing wiped
        // its declaration the system shows the blank grid in
        // notifications. Reset ONLY "WasmTeal" (the primary teal
        // icon now, so no alternate row matches it) or a name this
        // bundle declares in neither icon section. A declared
        // icon stays even if this build's hardcoded lists predate
        // it or it ships no loose PNG (Assets.car rendition only)
        // — resetting those was wiping valid newer choices.
        if let alternate = UIApplication.shared.alternateIconName {
            let declared = ["CFBundleIcons", "CFBundleIcons~ipad"].contains { key in
                ((Bundle.main.infoDictionary?[key] as? [String: Any])?["CFBundleAlternateIcons"]
                    as? [String: Any])?[alternate] != nil
            }
            if alternate == "WasmTeal" || !declared {
                UIApplication.shared.setAlternateIconName(nil) { _ in }
            }
        }

        // Enable liquid glass on iOS 19+
        if #available(iOS 19.0, *),
           UserDefaults.standard.object(forKey: "com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck") == nil {
            UserDefaults.standard.set(true, forKey: "com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck")
        }
        // Settings lockout guard: never leave both shortcuts off.
        if !UserDefaults.standard.bool(forKey: "wasm.profileButtonEnabled"),
           UserDefaults.standard.object(forKey: "wasm.profileButtonEnabled") != nil,
           !UserDefaults.standard.bool(forKey: "wasm.longPressHomeSettings") {
            UserDefaults.standard.set(true, forKey: "wasm.profileButtonEnabled")
        }

        // Instant Home: cached catalogs before the first frame,
        // then stale/missing sources refresh behind them — no
        // manual pull needed for apps to appear.
        Task {
            await SourcesViewModel.shared.loadOnLaunch(
                Storage.shared.getSources(),
                refresh: UserDefaults.standard.object(forKey: AppUpdateChecker.launchCheckKey) as? Bool ?? true
            )
        }

        // Hosted UIKit lists skip scroll edge tracking.
        if #unavailable(iOS 26) {
            let appearance = UITabBarAppearance()
            appearance.configureWithDefaultBackground()
            UITabBar.appearance().scrollEdgeAppearance = appearance
        }
    }
    
    var body: some Scene {
        WindowGroup {
            // One tab bar for every display mode, a second one would lose the open page when switching
            VStack(spacing: 0) {
                if _downloadDisplay == .header, !_downloads.isPageVisible {
                    if hasActiveDownloads {
                        downloadHeaderContent
                            .transition(.move(edge: .top).combined(with: .opacity))
                            .zIndex(1)
                    }

                    if !downloadManager.failedDownloads.isEmpty {
                        FailedDownloadsHeaderView(downloadManager: downloadManager)
                            .transition(.move(edge: .top).combined(with: .opacity))
                            .zIndex(1)
                    }
                }

                VariedTabbarView()
                    .environment(\.managedObjectContext, storage.context)
                    .environmentObject(tabSelection)
                    .onOpenURL(perform: _handleURL)
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: hasActiveDownloads)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: downloadManager.failedDownloads.isEmpty)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: _downloads.isPageVisible)
            // Live language + font switch on every surface: locale,
            // RTL/LTR direction and font design, rebuilding the tree
            // so String.localized values computed in bodies refresh.
            .background(Color(.systemBackground).ignoresSafeArea())
            .wasmRootEnvironment()
            .overlay {
                if _downloadDisplay == .floating {
                    DownloadBubbleOverlay()
                }
            }
            .overlay(alignment: .bottom) {
                StatusPills()
            }
            // Hidden update card: browse normally while the
            // update runs behind this pill; tap to reopen.
            .overlay(alignment: .bottomLeading) {
                SelfUpdateHiddenPill()
                    .wasmRootEnvironment()
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.84), value: selfUpdate.hiddenRelease?.id)
            .onReceive(NotificationCenter.default.publisher(for: .heartbeatInvalidHost)) { _ in
                DispatchQueue.main.async {
                    UIAlertController.showAlertWithOk(
                        title: .localized("Invalid Pairing File"),
                        message: .localized("Your pairing file is invalid and is incompatible with your device, please import a valid pairing file.")
                    )
                }
            }
            .onAppear {
                // Second launch trigger (init may race Core Data
                // and see zero sources): cache first, refresh
                // behind; coalesced with the init load.
                Task {
                    await SourcesViewModel.shared.loadOnLaunch(
                        Storage.shared.getSources(),
                        refresh: UserDefaults.standard.object(forKey: AppUpdateChecker.launchCheckKey) as? Bool ?? true
                    )
                }
                UIApplication.topViewController()?.view.window?.tintColor = UIColor(Color.userTint)
                ToastWindowManager.shared.ensure()
                UIUserInterfaceStyle.saved.apply()

                if storage.loadError == nil {
                    CertificateReminders.reschedule()
                }

                if let error = storage.loadError {
                    DispatchQueue.main.async {
                        UIAlertController.showAlertWithOk(
                            title: .localized("Library Unavailable"),
                            message: .localized("Your apps and certificates are safe, but the library couldn't be opened. Free up storage and restart RyukSign.\n\n%@", arguments: error.localizedDescription)
                        )
                    }
                }
            }
            .onChange(of: scenePhase) { newPhase in
                if newPhase == .background {
                    _backgroundedAt = Date()
                    _resumeTask?.cancel()
                    _resumeTask = nil
                    Task { await WidgetManager.shared.refresh() }
                    WidgetManager.scheduleRefresh()
                    // One immediate self-update check on the way
                    // out, inside iOS's background grace: catches a
                    // release published just before backgrounding
                    // and notifies now instead of at the next wake.
                    if UpdateNotifications.backgroundChecksEnabled {
                        Task { await SelfUpdateManager.shared.checkInBackground() }
                    }
                }
                if newPhase == .active {
                    // Heal keep-alive on return: restarts silent
                    // audio paused by an interruption/route change
                    // and picks up a location grant made in
                    // Settings. No-op when the option is off.
                    // Keep-alive heal moved INTO the staggered
                    // sequence below: activating the audio
                    // session / location manager synchronously
                    // in the scenePhase change blocked the
                    // first frame back.
                    // Staggered, coalesced resume: everything used
                    // to fire in the first frame back — source
                    // refresh, notification check (which forced
                    // every catalog again), self-update check,
                    // widget refresh, shared-import drain, plus
                    // every visible cell's installed-check — and
                    // the app hung, then recovered. Now the UI
                    // paints first and each job runs after the
                    // previous one, seconds apart. A quick
                    // out-and-back cancels the pending sequence
                    // instead of stacking another one.
                    // Away-time gate (resume heaviness root):
                    // this sequence ran on EVERY return — and
                    // once at launch, duplicating init/onAppear
                    // loads — so even a few seconds away paid a
                    // self-update check, a full source load
                    // (isFinished/completedLoads publishes ->
                    // Home full rebuild) and a notification
                    // diff over every catalog. Quick returns
                    // now only heal keep-alive + drain shared
                    // imports; the heavy pass runs only after
                    // 5+ minutes away. Self-update is covered
                    // by its 60s watch loop + checkOnOpen, the
                    // widget by its background schedule.
                    let away = _backgroundedAt.map { Date().timeIntervalSince($0) }
                    _backgroundedAt = nil
                    _resumeTask?.cancel()
                    _resumeTask = Task { @MainActor in
                        func pause(_ ms: UInt64) async -> Bool {
                            try? await Task.sleep(nanoseconds: ms * 1_000_000)
                            return !Task.isCancelled
                                && UIApplication.shared.applicationState == .active
                        }
                        guard await pause(600) else { return }
                        BackgroundKeepAlive.shared.startIfEnabled()
                        SharedImportInbox.drain()
                        guard let away, away >= 300 else { return }
                        guard await pause(600) else { return }
                        await SourcesViewModel.shared.loadOnLaunch(
                            Storage.shared.getSources(),
                            refresh: UserDefaults.standard.object(forKey: AppUpdateChecker.launchCheckKey) as? Bool ?? true
                        )
                        guard await pause(600) else { return }
                        await UpdateNotifications.checkOnOpen()
                    }
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
                DuoDisplay.refreshSupportedOrientations()
            }
            .task {
                await selfUpdate.checkOnLaunch()
                await selfUpdate.watchWhileOpen()
            }
            // Update cards float over the app as a small centered
            // card only — no sheet, no white full-screen page behind
            // them; the app stays visible all around the card.
            .overlay {
                if let release = selfUpdate.prompted {
                    SelfUpdateSheet(release: release, onClose: { selfUpdate.dismissPrompt() })
                        .wasmRootEnvironment()
                        .transition(.opacity)
                } else if let info = selfUpdate.postUpdate {
                    PostUpdateSheet(info: info, onClose: { selfUpdate.postUpdate = nil })
                        .wasmRootEnvironment()
                        .transition(.opacity)
                }
            }
            // No root spring here: the card animates itself;
            // a second spring on the overlay made its
            // movement heavy and double-eased.
            .sheet(item: $tabSelection.presentedTab) { $0.sheetPage.wasmRootEnvironment() }
            .sheet(isPresented: $tabSelection.showLibrarySettings) {
                NavigationStack { LibrarySettingsView() }
                    .wasmRootEnvironment()
            }
            .sheet(isPresented: $tabSelection.showSourcesSettings) {
                NavigationStack { SourcesSettingsView() }
                    .wasmRootEnvironment()
            }
            // Animated splash over Home: same logo/background
            // as the launch screen, so launch -> splash -> Home
            // is one continuous motion, never a jump.
            .overlay {
                if _splashVisible {
                    WasmSplashView {
                        let reduce = UIAccessibility.isReduceMotionEnabled
                        withAnimation(reduce ? .easeOut(duration: 0.25)
                                             : .easeInOut(duration: 0.35)) {
                            _splashVisible = false
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    .zIndex(10)
                }
            }
        }
    }

    @ViewBuilder
    private var downloadHeaderContent: some View {
        if !activeManualDownloads.isEmpty {
            DownloadHeaderView(downloadManager: downloadManager)
        } else if !activeNonManualDownloads.isEmpty {
            let showInSourcesTab = UserDefaults.standard.bool(forKey: "Feather.showDownloadHeaderInSourcesTab")
            let shouldHide = tabSelection.selectedTab == .sources && !showInSourcesTab

            if !shouldHide {
                ConditionalDownloadHeaderView(downloads: activeNonManualDownloads)
            }
        }
    }
	
	private func _handleURL(_ url: URL) {
		if url.scheme == "feather" {
			/// feather://import-certificate?p12=<base64>&mobileprovision=<base64>&password=<base64>
			if url.host == "import-certificate" {
				guard
					let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
					let queryItems = components.queryItems
				else {
					return
				}
				
				func queryValue(_ name: String) -> String? {
					queryItems.first(where: { $0.name == name })?.value?.removingPercentEncoding
				}
				
				guard
					let p12Base64 = queryValue("p12"),
					let provisionBase64 = queryValue("mobileprovision"),
					let passwordBase64 = queryValue("password"),
					let passwordData = Data(base64Encoded: passwordBase64),
					let password = String(data: passwordData, encoding: .utf8)
				else {
					return
				}
				
				let generator = UINotificationFeedbackGenerator()
				generator.prepare()
				
				guard
					let p12URL = FileManager.default.decodeAndWrite(base64: p12Base64, pathComponent: ".p12"),
					let provisionURL = FileManager.default.decodeAndWrite(base64: provisionBase64, pathComponent: ".mobileprovision"),
					FR.checkPasswordForCertificate(for: p12URL, with: password, using: provisionURL)
				else {
					generator.notificationOccurred(.error)
					UIAlertController.showAlertWithOk(
						title: .localized("Import Failed"),
						message: .localized("Failed to import certificate. Please check that the certificate and password are valid.")
					)
					return
				}
				
				FR.handleCertificateFiles(
					p12URL: p12URL,
					provisionURL: provisionURL,
					p12Password: password
				) { error in
					if let error = error {
						UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
					} else {
						generator.notificationOccurred(.success)
					}
				}
				
				return
			}
			/// feather://export-certificate?callback_template=<template>
			/// ?callback_template=: This is how we callback to the application requesting the certificate, this will be a url scheme
			/// 	example: livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29
			/// 	decoded: livecontainer://certificate?cert=$(BASE64_CERT)&password=$(PASSWORD)
			/// $(BASE64_CERT) and $(PASSWORD) must be presenting in the callback template so we can replace them with the proper content
			if url.host == "export-certificate" {
				guard
					let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
				else {
					return
				}
				
				let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
				guard let callbackTemplate = queryItems["callback_template"]?.removingPercentEncoding else { return }
				
				FR.exportCertificateAndOpenUrl(using: callbackTemplate)
			}
			/// feather://source/<url>
			if let fullPath = url.validatedScheme(after: "/source/") {
				FR.handleSource(fullPath) { _ in }
			}
			/// feather://install/<url.ipa>
			if
				let fullPath = url.validatedScheme(after: "/install/"),
				let downloadURL = URL(string: fullPath)
			{
				UIAlertController.showAlertWithCancel(
					title: .localized("Install"),
					message: .localized("Do you want to download and install this file?") + "\n\n\(downloadURL)",
					actions: [
						UIAlertAction(title: .localized("Install"), style: .default) { _ in
							_ = DownloadManager.shared.startDownload(from: downloadURL)
						}
					]
				)
			}
		} else if url.scheme == "ryuksign", url.host == "import-shared" {
			SharedImportInbox.drain()
		} else if let route = url.scheme == "ryuksign" ? url.host.flatMap(AppRoute.init(rawValue:)) : nil {
			route.open()
		} else {
			let ext = url.pathExtension.lowercased()
			if ext == "ipa" || ext == "tipa" {
				// Handle file import using NSFileCoordinator for proper access control
				let tempDir = FileManager.default.uniqueTemporaryDirectory("FeatherShared")
				let destinationURL = tempDir.appendingPathComponent(url.lastPathComponent)

				let didStartAccessing = url.startAccessingSecurityScopedResource()

				let coordinator = NSFileCoordinator()
				var coordinatorError: NSError?

				var copyError: Error?
				coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatorError) { sourceURL in
					do {
						try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
						try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
					} catch {
						copyError = error
					}
				}

				if didStartAccessing {
					url.stopAccessingSecurityScopedResource()
				}

				// Surface the real reason the staged copy failed, if any.
				if let error = copyError {
					UIAlertController.showErrorWithCopy(
						title: .localized("Import Failed"),
						message: .localized("Could not copy the shared file into the app.\n\nFile: %@\nReason: %@", arguments: url.lastPathComponent, error.localizedDescription)
					)
					return
				}

				if let error = coordinatorError {
					UIAlertController.showErrorWithCopy(
						title: .localized("Import Failed"),
						message: .localized("Could not read the shared file. The other app may have denied access.\n\nFile: %@\nReason: %@", arguments: url.lastPathComponent, error.localizedDescription)
					)
					return
				}

				guard FileManager.default.fileExists(atPath: destinationURL.path) else {
					UIAlertController.showErrorWithCopy(
						title: .localized("Import Failed"),
						message: .localized("The shared file could not be copied into the app. It may be inaccessible, or storage may be full.\n\nFile: %@", arguments: url.lastPathComponent)
					)
					return
				}

				_importSharedApp(destinationURL)
				return
			}

			// Tweak files shared into the app (Open in / share sheet / AirDrop) → Tweak Manager.
			let tweakExtensions: Set<String> = ["dylib", "deb", "framework", "bundle", "zip"]
			if tweakExtensions.contains(ext) {
				_importSharedTweak(url)
				return
			}
		}
	}

	// Manual download to show progress in the header; completion reports the real outcome.
	private func _importSharedApp(_ url: URL) {
		_ = DownloadManager.shared.startArchive(from: url, id: "FeatherManualDownload_\(UUID().uuidString)") { error in
			if let error = error {
				UIAlertController.showErrorWithCopy(
					title: .localized("Import Failed"),
					message: error.localizedDescription
				)
			} else {
				Toast.success(String.localized("Imported successfully"), systemImage: "square.and.arrow.down.fill")
			}
		}
	}

	/// Imports a tweak file shared into the app. Archives are unpacked and scanned for
	/// injectables; everything else is added directly. Cleans up its temp copy afterwards.
	private func _importSharedTweak(_ url: URL) {
		let ext = url.pathExtension.lowercased()
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("FeatherSharedTweak_\(UUID().uuidString)", isDirectory: true)
		let destinationURL = tempDir.appendingPathComponent(url.lastPathComponent)

		let didStartAccessing = url.startAccessingSecurityScopedResource()
		let coordinator = NSFileCoordinator()
		var coordinatorError: NSError?
		coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatorError) { sourceURL in
			do {
				try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
				try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
			} catch {
				DispatchQueue.main.async { Toast.error(String.localized("Import Failed"), duration: .long) }
			}
		}
		if didStartAccessing { url.stopAccessingSecurityScopedResource() }

		guard coordinatorError == nil, FileManager.default.fileExists(atPath: destinationURL.path) else {
			Toast.error(String.localized("Import Failed"), duration: .long)
			return
		}

		if ext == "zip", ZipListing.wrapsApps(destinationURL) {
			_importSharedApp(destinationURL)
		} else if ext == "zip" {
			Task {
				do {
					let result = try await TweakExtractor.extract(fromZip: destinationURL)
					await MainActor.run {
						// Ignore artifacts inside a packaged app (a zipped .app/Payload).
						let injectables = result.candidates.filter { !$0.url.path.contains(".app/") }
						var added = 0
						for candidate in injectables {
							if TweakManager.shared.addTweak(
								name: candidate.url.deletingPathExtension().lastPathComponent,
								from: candidate.url
							) != nil { added += 1 }
						}
						try? FileManager.default.removeItem(at: result.workDir)
						try? FileManager.default.removeItem(at: tempDir)
						if added > 0 {
							Toast.success(String.localized("Added %lld tweaks", arguments: added), systemImage: "wrench.and.screwdriver.fill")
						} else {
							Toast.error(String.localized("No tweaks found in the archive"), duration: .long)
						}
					}
				} catch {
					await MainActor.run {
						try? FileManager.default.removeItem(at: tempDir)
						Toast.error(error.localizedDescription, duration: .long)
					}
				}
			}
		} else {
			if TweakManager.shared.addTweak(
				name: destinationURL.deletingPathExtension().lastPathComponent,
				from: destinationURL
			) != nil {
				Toast.success(String.localized("Added to Tweak Manager"), systemImage: "wrench.and.screwdriver.fill")
			} else {
				Toast.error(String.localized("Couldn't import tweak"), duration: .sticky)
			}
			try? FileManager.default.removeItem(at: tempDir)
		}
	}
}


class AppDelegate: NSObject, UIApplicationDelegate, DownloadManager.ErrorDelegate {
	func application(
		_ application: UIApplication,
		didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
	) -> Bool {
		_createPipeline()
		_createDocumentsDirectories()
		StorageManager.purgeStaleTemporary()
		InstallCleanup.flush()
		_addDefaultCertificates()
		InstallService.removeLegacyFiles()
		InstallService.refreshIfStale()
		_registerBackgroundTasks()
		WidgetManager.scheduleRefresh()
		BackgroundKeepAlive.shared.startIfEnabled()

		// Idempotent, no-op after first run.
		RyukSignAPI.migrateIfNeeded()

		DownloadManager.shared.errorDelegate = self
		AppRoute.installShortcuts()
		WidgetManager.shared.start()
		JobActivity.shared.start()

		return true
	}

	func applicationDidEnterBackground(_ application: UIApplication) {
		// Re-arm background wakes synchronously on the way out; iOS may
		// suspend the app before any async scheduling callback runs.
		// Honest limit: iOS alone decides if/when these run, and
		// force-quitting the app stops them until it is opened again.
		WidgetManager.scheduleRefresh()
		CertificateReminders.reschedule()
		BackgroundKeepAlive.shared.startIfEnabled()
	}

	func application(
		_ application: UIApplication,
		configurationForConnecting session: UISceneSession,
		options: UIScene.ConnectionOptions
	) -> UISceneConfiguration {
		let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
		configuration.delegateClass = SceneDelegate.self
		return configuration
	}
	
	func application(
		_ application: UIApplication,
		supportedInterfaceOrientationsFor window: UIWindow?
	) -> UIInterfaceOrientationMask {
		DuoDisplay.supportedOrientations(for: window)
	}

	// MARK: - DownloadManager.ErrorDelegate
	
	func showUIErrorMessage(title: String, message: String) {
		DispatchQueue.main.async {
			UIAlertController.showErrorWithCopy(
				title: .localized(title),
				message: message
			)
		}
	}

	func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        if identifier == "wasm.selfupdate.background" {
            SelfUpdateManager.shared.backgroundCompletionHandler = completionHandler
        } else {
            DownloadManager.shared.backgroundCompletionHandler = completionHandler
        }
    }
	
	private func _registerBackgroundTasks() {
        #if !targetEnvironment(macCatalyst)
        if #available(iOS 19.0, *) {
            // BGContinuedProcessingTask: user-initiated download that starts foreground, continues backgrounded.
            BGTaskScheduler.shared.register(
                forTaskWithIdentifier: "ryuk.app.Feather.background.download.continued",
                using: nil
            ) { task in
                guard let continuedTask = task as? BGContinuedProcessingTask else { return }
                self._handleContinuedProcessing(task: continuedTask)
            }
        }
        #endif

        // BGProcessingTask: scheduled background downloads (iOS 16+).
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: "ryuk.app.Feather.background.download",
            using: nil
        ) { task in
            self._handleBackgroundDownload(task: task as! BGProcessingTask)
        }

        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: WidgetManager.refreshTask,
            using: nil
        ) { task in
            self._handleBackgroundRefresh(task: task as! BGAppRefreshTask)
        }

        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: WidgetManager.processingTask,
            using: nil
        ) { task in
            self._handleBackgroundProcessing(task: task as! BGProcessingTask)
        }
    }
	
	#if !targetEnvironment(macCatalyst)
	@available(iOS 19.0, *)
	private func _handleContinuedProcessing(task: BGContinuedProcessingTask) {
        // Runs in background; DownloadManager already handles Live Activity updates.
        // Expiration and the polling loop race each other, and
        // downloads is mutated on the main queue: guard the
        // flags with a lock, snapshot on main, and complete
        // the task exactly once (a second setTaskCompleted
        // is misuse the system can trap on).
        let lock = NSLock()
        var wasExpired = false
        var completed = false
        func complete(_ success: Bool) {
            lock.lock()
            let first = !completed
            completed = true
            lock.unlock()
            if first { task.setTaskCompleted(success: success) }
        }
        func expired() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return wasExpired
        }

        task.expirationHandler = {
            lock.lock()
            wasExpired = true
            lock.unlock()
            // Don't pause — let DownloadManager handle continuation.
            complete(false)
        }

        // Progress tracking is required by the system.
        let progress = task.progress
        progress.totalUnitCount = 100

        DispatchQueue.global(qos: .userInitiated).async {
            while !expired() {
                // (hasDownloads, average active progress)
                let snapshot: (Bool, Double?) = DispatchQueue.main.sync {
                    let downloads = DownloadManager.shared.downloads
                    let active = downloads.filter {
                        $0.isActive || ($0.progress > 0 && $0.progress < 1.0 && !$0.isPaused)
                    }
                    return (!downloads.isEmpty,
                            active.isEmpty ? nil : active.reduce(0.0) { $0 + $1.progress } / Double(active.count))
                }
                guard snapshot.0, let average = snapshot.1 else {
                    progress.completedUnitCount = 100
                    break
                }
                progress.completedUnitCount = Int64(average * 100)
                Thread.sleep(forTimeInterval: 2.0)
            }

            let drained = DispatchQueue.main.sync { DownloadManager.shared.downloads.isEmpty }
            complete(!expired() && drained)
        }
    }
	#endif

	// iOS 17 and below.
	private func _handleBackgroundDownload(task: BGProcessingTask) {
        // Same race as above: expiration (arbitrary queue)
        // vs the polling loop, and downloads lives on main.
        let lock = NSLock()
        var completed = false
        func complete(_ success: Bool) {
            lock.lock()
            let first = !completed
            completed = true
            lock.unlock()
            if first { task.setTaskCompleted(success: success) }
        }

        task.expirationHandler = {
            DispatchQueue.main.async {
                DownloadManager.shared.pauseAllDownloads(byUser: false)
                complete(false)
            }
        }

        DownloadManager.shared.resumeAllDownloads(byUser: false)

        let timeout: TimeInterval = 4 * 60
        let startTime = Date()

        DispatchQueue.global().async {
            while DispatchQueue.main.sync(execute: { !DownloadManager.shared.downloads.isEmpty }) {
                if Date().timeIntervalSince(startTime) > timeout {
                    break
                }
                Thread.sleep(forTimeInterval: 5.0)
            }
            complete(true)
        }
    }
	
	private func _handleBackgroundRefresh(task: BGAppRefreshTask) {
        _runBackgroundUpdateCheck(task)
    }

	private func _handleBackgroundProcessing(task: BGProcessingTask) {
        _runBackgroundUpdateCheck(task)
    }

	/// Re-arms both one-shot requests first, so the next wake is queued
	/// even if this one expires mid-check.
	private func _runBackgroundUpdateCheck(_ task: BGTask) {
        if !DownloadManager.shared.downloads.isEmpty {
            _scheduleBackgroundDownloadTask()
        }
        WidgetManager.scheduleRefresh()

        final class Completion: @unchecked Sendable {
            private let lock = NSLock()
            private var finished = false
            func run(_ body: () -> Void) {
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                body()
            }
        }
        let completion = Completion()
        func complete(_ success: Bool) {
            completion.run { task.setTaskCompleted(success: success) }
        }

        let work = Task {
            if UpdateNotifications.backgroundChecksEnabled {
                await UpdateNotifications.check(background: true)
            }
            // Pinned-channel alerts have their own toggle, independent of the
            // update-notifications master switch gating check() above, so run
            // them unconditionally here. Throttled (15 min) and baseline-diffed,
            // so this second call right after check() cannot re-notify.
            await TelegramFilesModel.shared.checkPinnedChannelsForNewFiles()
            await WidgetManager.shared.refreshInBackground()
            complete(!Task.isCancelled)
        }
        task.expirationHandler = {
            work.cancel()
            complete(false)
        }
    }

    func _scheduleBackgroundDownloadTask() {
        let request = BGProcessingTaskRequest(identifier: "ryuk.app.Feather.background.download")
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 1)

        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
        }
    }

    // iOS 19+: for active foreground downloads that may be backgrounded.
    @available(iOS 19.0, *)
    func submitContinuedProcessingTask() {
        #if !targetEnvironment(macCatalyst)
        let activeDownloads = DownloadManager.shared.downloads.filter {
            $0.isActive || ($0.progress > 0 && $0.progress < 1.0)
        }

        guard !activeDownloads.isEmpty else { return }

        let count = activeDownloads.count
        let request = BGContinuedProcessingTaskRequest(
            identifier: "ryuk.app.Feather.background.download.continued",
            title: .localized("Downloading Apps"),
            subtitle: .localized("Processing %lld items", arguments: count)
        )

        // .queue lets the task continue if backgrounded.
        request.strategy = .queue

        if BGTaskScheduler.supportedResources.contains(.gpu) {
            request.requiredResources = .gpu
        }

        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            Logger.misc.error("Failed to submit BGContinuedProcessingTask: \(error.localizedDescription)")
        }
        #endif
    }

	private func _addDefaultCertificates() {
		CertificateAutoImporter.shared.importBundledCertificatesIfNeeded()
	}
	
	private func _createPipeline() {
		DataLoader.sharedUrlCache.diskCapacity = 0
		
		let pipeline = ImagePipeline {
			let dataLoader: DataLoader = {
				let config = URLSessionConfiguration.default
				// Nuke's DataCache is the disk layer; a second
				// URLCache would only duplicate bytes.
				config.urlCache = nil
				config.requestCachePolicy = .reloadIgnoringLocalCacheData
				config.httpMaximumConnectionsPerHost = 6
				config.timeoutIntervalForRequest = 30
				return DataLoader(configuration: config)
			}()
			let dataCache = try? DataCache(name: "thewonderofyou.Feather.datacache") // disk cache
			let imageCache = Nuke.ImageCache() // memory cache
			// Sized for iPhone 12: a 500 MB disk cache churns
			// storage and a 100 MB decoded-image cache invites
			// the memory-pressure purge that blanks every icon
			// at once. Smaller, LRU-evicted caches stay warm.
			dataCache?.sizeLimit = 300 * 1024 * 1024
			imageCache.costLimit = 64 * 1024 * 1024
			imageCache.countLimit = 400
			$0.dataCache = dataCache
			$0.imageCache = imageCache
			$0.dataLoader = dataLoader
			// The same artwork is shown at many sizes (hero,
			// shelf, icon, detail). `.automatic` stores only the
			// processed size, so a second size after relaunch
			// goes back to the network; `.storeAll` keeps the
			// original beside the processed image, so every
			// other size is reprocessed from disk offline.
			$0.dataCachePolicy = .storeAll
			$0.isStoringPreviewsInMemoryCache = false
		}
		
		ImagePipeline.shared = pipeline
	}
	
	private func _createDocumentsDirectories() {
		let fileManager = FileManager.default

		let directories: [URL] = [
			fileManager.archives,
			fileManager.certificates,
			fileManager.signed,
			fileManager.unsigned
		]
		
		for url in directories {
			try? fileManager.createDirectoryIfNeeded(at: url)
		}
	}
}


/// Approved splash, matching the reference GIF: the glass
/// logo mark only — no arcs, no icon tile, no text — on a
/// deep aurora-dark background in BOTH appearances (the
/// white light-mode background was why it looked wrong).
/// The first frame is pixel-identical to the launch screen
/// (same background colour, same 232x186 mark, full
/// opacity), so launch -> splash never jumps backwards;
/// then the caustic glow blooms, motes fade in, a shine
/// sweeps the glass and the mark settles with a slight
/// scale. Transform and opacity only. The countdown starts
/// in `onAppear`, after the splash is actually on screen,
/// so launch work cannot eat the animation: entrance and
/// shine finish, the finished mark holds briefly, then it
/// fades out — ~2.2s visible in total, while Home keeps
/// loading behind it (hit testing is off, nothing blocks).
/// Reduce Motion: static mark, short hold.
struct WasmSplashView: View {
    var onFinished: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var _reduceMotion
    @State private var _in = false
    @State private var _shine = false

    private static let _teal = Color(red: 0.05, green: 0.75, blue: 0.70)
    private static let _violet = Color(red: 0.45, green: 0.35, blue: 0.95)
    // Deterministic mote positions around the mark (GIF).
    private static let _motes: [(CGFloat, CGFloat, CGFloat)] = [
        (-118, -64, 3), (-96, 28, 2), (-70, -96, 2), (104, -88, 3),
        (122, -30, 2), (88, 66, 2), (-128, 74, 2), (40, -112, 2),
    ]

    private var _mark: some View {
        Image("WasmSplash")
            .resizable()
            .scaledToFit()
            .frame(width: 232, height: 186)
    }

    var body: some View {
        ZStack {
            // Deep aurora-dark base, both appearances.
            Color(red: 0.008, green: 0.039, blue: 0.070)
            RadialGradient(colors: [Self._teal.opacity(_in ? 0.34 : 0), .clear],
                           center: .center, startRadius: 10, endRadius: 300)
                .scaleEffect(_in ? 1.15 : 0.85)
            RadialGradient(colors: [Self._violet.opacity(_in ? 0.16 : 0), .clear],
                           center: UnitPoint(x: 0.72, y: 0.30),
                           startRadius: 10, endRadius: 260)
            // Rising motes, fading in around the mark.
            ForEach(Array(Self._motes.enumerated()), id: \.offset) { _, mote in
                Circle()
                    .fill(.white.opacity(0.75))
                    .frame(width: mote.2, height: mote.2)
                    .offset(x: mote.0, y: mote.1 + (_in ? -8 : 6))
                    .opacity(_reduceMotion ? 0.6 : (_in ? 0.8 : 0))
            }
            // The glass mark: starts exactly as the launch
            // screen shows it, then settles slightly larger
            // while a shine sweeps across the glass.
            _mark
                .overlay {
                    LinearGradient(colors: [.clear,
                                            .white.opacity(0.50),
                                            .clear],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing)
                        .offset(x: _shine ? 280 : -280)
                        .mask(_mark)
                }
                .scaleEffect(_reduceMotion ? 1 : (_in ? 1.025 : 1))
                .shadow(color: Self._teal.opacity(_in ? 0.45 : 0),
                        radius: _in ? 26 : 0)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            if _reduceMotion {
                _in = true
                _shine = true
            } else {
                // Full entrance: glow/motes/settle over ~1.05s,
                // shine sweep 0.55s -> 1.30s, then a calm hold
                // on the finished mark before the 0.35s fade.
                withAnimation(.easeOut(duration: 1.05)) { _in = true }
                withAnimation(.easeInOut(duration: 0.75).delay(0.55)) { _shine = true }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: _reduceMotion ? 450_000_000 : 1_850_000_000)
                onFinished()
            }
        }
    }
}
