//
//  BackgroundKeepAlive.swift
//  RyukSign
//
//  Optional keep-alive, user's choice of method: a looping
//  silent-audio session (`audio` background mode) or continuous
//  low-accuracy location updates (`location` background mode; the
//  coordinates are discarded, never stored or sent). Either keeps
//  WasmSign running after it is backgrounded, so the existing
//  local-notification checks keep firing without reopening the app —
//  the same trick modified messengers use. Honest limits: it costs
//  battery the whole time it
//  is on, iOS can still kill the app under memory pressure, and
//  force-quitting from the app switcher stops it until the next open.
//  Off by default; the user opts in from Notifications settings.
//

import Foundation
import UIKit
import AVFoundation
import CoreLocation

@MainActor
final class BackgroundKeepAlive: NSObject, ObservableObject, CLLocationManagerDelegate {
	enum Method: String, CaseIterable {
		case audio
		case location

		var title: String {
			switch self {
			case .audio: return String.localized("Audio")
			case .location: return String.localized("Location")
			}
		}

		var systemImage: String {
			switch self {
			case .audio: return "waveform"
			case .location: return "location"
			}
		}
	}

	static let shared = BackgroundKeepAlive()
	static let enabledKey = "RyukSign.notifications.keepAlive"
	static let methodKey = "RyukSign.notifications.keepAlive.method"

	/// Fast tick: the kept-alive app re-checks WasmSign's own
	/// update about every minute (one conditional ETag request,
	/// normally a 304), so a release published while the app sits
	/// in the background notifies within about a minute instead
	/// of up to a quarter hour later.
	private static let _fastCheckInterval: UInt64 = 60 * 1_000_000_000
	/// The full notification check (library updates, source/GitHub
	/// releases, certificates, watchlist, pinned Telegram
	/// channels) still runs only every ~15 fast ticks: refreshing
	/// every catalog each minute would burn battery/radio and,
	/// for GitHub-backed sources, the shared unauthenticated API
	/// quota. Their conditional requests already make the
	/// 15-minute pass cheap when nothing changed.
	private static let _fullCheckEveryTicks = 15

	@Published private(set) var isRunning = false
	/// True only after proof the method is actually working:
	/// a location update arrived, or the silent player's time is
	/// advancing. Never claimed from start calls alone.
	@Published private(set) var isVerified = false
	/// True when the fix lives in iOS Settings (system Location
	/// Services off, or access denied) so the UI can offer the
	/// deep link. An app cannot switch system Location Services
	/// on programmatically.
	@Published private(set) var needsSettings = false
	@Published private(set) var lastError: String?

	var isEnabled: Bool {
		UserDefaults.standard.bool(forKey: Self.enabledKey)
	}

	var method: Method {
		Method(rawValue: UserDefaults.standard.string(forKey: Self.methodKey) ?? "") ?? .audio
	}

	private var _player: AVAudioPlayer?
	private var _locationManager: CLLocationManager?
	private var _checkLoop: Task<Void, Never>?
	private var _watchdog: Task<Void, Never>?
	private var _lastLocationUpdate: Date?
	private var _locationRestartedAt: Date?
	private var _lastAudioSample: (time: TimeInterval, at: Date)?
	private var _audioRestartFailures = 0
	private var _checkLoopGeneration = 0
	private var _sessionRetained = false
	private var _observers: [NSObjectProtocol] = []

	private override init() { super.init() }

	/// Call on launch and on entering the background: starts the
	/// keep-alive only if the user turned the option on.
	func startIfEnabled() {
		// One-time cleanup of the removed APNs experiment's defaults.
		for key in ["wasm.apns.enabled", "wasm.apns.serverURL",
					"wasm.apns.deviceToken", "wasm.apns.registeredToken"] {
			UserDefaults.standard.removeObject(forKey: key)
		}
		guard isEnabled else { return }
		start()
	}

	func setEnabled(_ enabled: Bool) {
		UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
		if enabled {
			start()
		} else {
			stop()
		}
	}

	func setMethod(_ method: Method) {
		// No same-value guard: the settings picker (@AppStorage) has
		// already persisted the new value before onChange fires, so
		// comparing against self.method would always early-return
		// and the running keep-alive would never switch.
		UserDefaults.standard.set(method.rawValue, forKey: Self.methodKey)
		guard isEnabled else { return }
		// Restart on the newly chosen method; the check loop keeps
		// running across the switch.
		_stopAudio()
		_stopLocation()
		isRunning = false
		isVerified = false
		needsSettings = false
		_lastLocationUpdate = nil
		_lastAudioSample = nil
		start()
	}

	func start() {
		guard isEnabled else { return }
		let started: Bool
		switch method {
		case .audio: started = _startAudio()
		case .location: started = _startLocation()
		}
		guard started else { return }
		isRunning = true
		_observeInterruptions()
		_startWatchdog()
		guard _checkLoop == nil else { return }
		_checkLoopGeneration += 1
		let generation = _checkLoopGeneration
		_checkLoop = Task { @MainActor [weak self] in
			// Clear the stored task on exit: a loop that breaks
			// (e.g. isRunning momentarily false during a failed
			// method switch) must not leave a dead Task behind,
			// or every later start() would see _checkLoop != nil
			// and never recreate the loop — keep-alive running
			// with no checks until toggled off and on.
			defer {
				if let self, self._checkLoopGeneration == generation {
					self._checkLoop = nil
				}
			}
			var ticksSinceFullCheck = 0
			while !Task.isCancelled {
				guard let self, self.isRunning else { break }
				// Immediate first fast check on start (no more
				// 15-minute blind window), then every tick. While
				// the app is in the foreground the watch loop owns
				// the self-update check and prompts with the card,
				// so the fast path only notifies from background.
				// No backgroundChecksEnabled gate here: turning
				// keep-alive on is itself the opt-in to background
				// checks (the full check below already runs
				// regardless), and checkInBackground still honours
				// the master notification toggle before posting.
				if UIApplication.shared.applicationState != .active {
					await SelfUpdateManager.shared.checkInBackground()
				}
				ticksSinceFullCheck += 1
				if ticksSinceFullCheck >= Self._fullCheckEveryTicks {
					ticksSinceFullCheck = 0
					await UpdateNotifications.check(background: true)
				}
				try? await Task.sleep(nanoseconds: Self._fastCheckInterval)
			}
		}
	}

	func stop() {
		_checkLoop?.cancel()
		_checkLoop = nil
		_watchdog?.cancel()
		_watchdog = nil
		isVerified = false
		needsSettings = false
		_lastLocationUpdate = nil
		_lastAudioSample = nil
		_stopAudio()
		_stopLocation()
		for observer in _observers {
			NotificationCenter.default.removeObserver(observer)
		}
		_observers = []
		isRunning = false
		lastError = nil
		// No direct setActive(false): _stopAudio releases this
		// feature's retain on the shared session, and the session
		// only deactivates when no BackgroundTaskManager
		// (downloads/signing) is using it either.
	}

	private func _stopAudio() {
		_player?.stop()
		_player = nil
		if _sessionRetained {
			_sessionRetained = false
			BackgroundTaskManager.releaseSharedAudioSession()
		}
	}

	private func _stopLocation() {
		_locationManager?.stopUpdatingLocation()
		_locationManager = nil
	}

	// MARK: - Location

	/// Continuous, lowest-accuracy location updates. The coordinates
	/// are thrown away in the delegate callback — this exists only to
	/// keep the process alive, and the usage strings say so.
	private func _startLocation() -> Bool {
		// System-wide Location Services first: if the master
		// switch is off, no authorization prompt appears and no
		// update ever arrives. iOS gives apps no way to turn it
		// on — the honest path is guidance + a Settings link.
		guard CLLocationManager.locationServicesEnabled() else {
			isVerified = false
			needsSettings = true
			lastError = String.localized("Location Services is turned off for the whole iPhone. WasmSign can't switch it on for you — turn it on in Settings > Privacy & Security > Location Services, or choose Audio instead.")
			return false
		}
		let manager = _locationManager ?? CLLocationManager()
		_locationManager = manager
		manager.delegate = self
		manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
		manager.distanceFilter = kCLDistanceFilterNone
		manager.pausesLocationUpdatesAutomatically = false
		manager.allowsBackgroundLocationUpdates = true
		manager.showsBackgroundLocationIndicator = true

		switch manager.authorizationStatus {
		case .notDetermined:
			manager.requestAlwaysAuthorization()
			isVerified = false
			lastError = String.localized("Allow location access so WasmSign can stay running in the background.")
			return false
		case .denied, .restricted:
			isVerified = false
			needsSettings = true
			lastError = String.localized("Location access is off for WasmSign. Turn it on in Settings, or choose Audio instead.")
			return false
		case .authorizedAlways, .authorizedWhenInUse:
			break
		@unknown default:
			break
		}
		manager.startUpdatingLocation()
		needsSettings = false
		lastError = nil
		// Not verified yet: only an arriving update proves it.
		return true
	}

	nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
		Task { @MainActor in
			guard self.isEnabled, self.method == .location else { return }
			switch manager.authorizationStatus {
			case .authorizedAlways, .authorizedWhenInUse:
				self.start()
			case .denied, .restricted:
				self._stopLocation()
				self.isRunning = false
				self.isVerified = false
				self.needsSettings = true
				self.lastError = String.localized("Location access is off for WasmSign. Turn it on in Settings, or choose Audio instead.")
			default:
				break
			}
		}
	}

	nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
		// Coordinates deliberately discarded: keep-alive only,
		// never stored/sent. Only the arrival is recorded, as
		// proof the updates are actually flowing.
		Task { @MainActor in
			guard self.isEnabled, self.method == .location else { return }
			self._lastLocationUpdate = Date()
			self._locationRestartedAt = nil
			if !self.isVerified {
				self.isVerified = true
				self.lastError = nil
			}
		}
	}

	nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
		// Transient location errors don't stop the updates, but a
		// denial (access revoked mid-run) must surface instead of
		// leaving the settings claiming it is running.
		guard (error as? CLError)?.code == .denied else { return }
		Task { @MainActor in
			guard self.isEnabled, self.method == .location else { return }
			self._stopLocation()
			self.isRunning = false
			self.isVerified = false
			self.needsSettings = true
			self.lastError = String.localized("Location access is off for WasmSign. Turn it on in Settings, or choose Audio instead.")
		}
	}

	// MARK: - Silent audio

	private func _startAudio() -> Bool {
		do {
			let session = AVAudioSession.sharedInstance()
			try session.setCategory(.playback, options: .mixWithOthers)
			try session.setActive(true)
		} catch {
			lastError = error.localizedDescription
			return false
		}
		if _player == nil {
			_player = try? AVAudioPlayer(data: Self._silence)
			_player?.numberOfLoops = -1
			_player?.volume = 0
			_player?.prepareToPlay()
		}
		guard _player?.play() == true, _player?.isPlaying == true else {
			isVerified = false
			lastError = String.localized("Couldn't start background audio")
			return false
		}
		_lastAudioSample = (_player?.currentTime ?? 0, Date())
		if !_sessionRetained {
			_sessionRetained = true
			BackgroundTaskManager.retainSharedAudioSession()
		}
		lastError = nil
		return true
	}


	// MARK: - Watchdog (proof, not promises)

	/// Every 10 seconds, verify the chosen method is really
	/// working — location updates arriving, or the silent
	/// player's clock advancing — and restart it if it stalled.
	/// isVerified/lastError always reflect the last proof.
	private func _startWatchdog() {
		guard _watchdog == nil else { return }
		_watchdog = Task { @MainActor [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(nanoseconds: 10_000_000_000)
				guard let self, self.isEnabled, self.isRunning else { continue }
				switch self.method {
				case .audio: self._verifyAudio()
				case .location: self._verifyLocation()
				}
			}
		}
	}

	private func _verifyAudio() {
		guard let player = _player else {
			_restartAudio(reason: "player missing")
			return
		}
		let now = Date()
		let advancing: Bool
		if let sample = _lastAudioSample {
			// The 1-second loop wraps, so compare modulo the
			// duration: forward movement (or a wrap) = playing.
			let duration = max(player.duration, 0.001)
			var delta = player.currentTime - sample.time
			if delta < 0 { delta += duration }
			advancing = delta > 0.05
		} else {
			advancing = false
		}
		_lastAudioSample = (player.currentTime, now)
		if player.isPlaying, advancing {
			_audioRestartFailures = 0
			if !isVerified {
				isVerified = true
				lastError = nil
			}
			return
		}
		_restartAudio(reason: player.isPlaying ? "clock stalled" : "not playing")
	}

	private func _restartAudio(reason: String) {
		_audioRestartFailures += 1
		isVerified = false
		_player?.stop()
		_player = nil
		_lastAudioSample = nil
		if _startAudio() {
			// _startAudio re-seeds the sample; the next watchdog
			// tick confirms the clock is really advancing.
			return
		}
		if _audioRestartFailures >= 3 {
			lastError = String.localized("Background audio keeps stopping and couldn't be restarted. Turn Keep WasmSign Running off and on, or choose Location instead.")
		}
	}

	private func _verifyLocation() {
		// System switch flipped off mid-run: surface it honestly.
		guard CLLocationManager.locationServicesEnabled() else {
			_stopLocation()
			isRunning = false
			isVerified = false
			needsSettings = true
			lastError = String.localized("Location Services is turned off for the whole iPhone. WasmSign can't switch it on for you — turn it on in Settings > Privacy & Security > Location Services, or choose Audio instead.")
			return
		}
		let now = Date()
		if let last = _lastLocationUpdate, now.timeIntervalSince(last) < 180 {
			if !isVerified { isVerified = true; lastError = nil }
			return
		}
		// No update for 3 minutes: restart the updates once,
		// then say plainly it isn't verified instead of
		// claiming it runs.
		isVerified = false
		if let restarted = _locationRestartedAt, now.timeIntervalSince(restarted) < 180 {
			lastError = String.localized("Location updates aren't arriving, so WasmSign may not stay running. Check Location Services in Settings, or choose Audio instead.")
			needsSettings = true
			return
		}
		_locationRestartedAt = now
		_locationManager?.stopUpdatingLocation()
		_locationManager?.startUpdatingLocation()
	}

	/// Phone calls and other interruptions pause the silent loop;
	/// restart it when they end so the keep-alive survives them.
	private func _observeInterruptions() {
		guard _observers.isEmpty else { return }
		let center = NotificationCenter.default
		_observers.append(center.addObserver(
			forName: AVAudioSession.interruptionNotification,
			object: AVAudioSession.sharedInstance(),
			queue: .main
		) { [weak self] note in
			guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
				  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
			Task { @MainActor in if self?.method == .audio { self?.start() } }
		})
		// Unplugging headphones / losing the output route pauses
		// playback; restart the silent loop so the keep-alive
		// survives route changes too.
		_observers.append(center.addObserver(
			forName: AVAudioSession.routeChangeNotification,
			object: AVAudioSession.sharedInstance(),
			queue: .main
		) { [weak self] note in
			guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
				  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable
			else { return }
			Task { @MainActor in
				guard let self, self.isEnabled, self.method == .audio,
					  self._player?.isPlaying != true else { return }
				self.start()
			}
		})
		_observers.append(center.addObserver(
			forName: AVAudioSession.mediaServicesWereResetNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor in
				self?._player = nil
				self?.start()
			}
		})
	}

	/// One second of 16-bit mono silence, looped forever. Same WAV
	/// construction BackgroundTaskManager uses for its brief plays.
	private static let _silence: Data = {
		let sampleRate: UInt32 = 44100
		let bytes = Int(sampleRate) * 2

		var wav = Data(capacity: 44 + bytes)
		func put<T: FixedWidthInteger>(_ value: T) {
			withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) }
		}

		wav.append(contentsOf: "RIFF".utf8)
		put(UInt32(36 + bytes))
		wav.append(contentsOf: "WAVEfmt ".utf8)
		put(UInt32(16))
		put(UInt16(1))
		put(UInt16(1))
		put(sampleRate)
		put(sampleRate * 2)
		put(UInt16(2))
		put(UInt16(16))
		wav.append(contentsOf: "data".utf8)
		put(UInt32(bytes))
		wav.append(Data(count: bytes))
		return wav
	}()
}
