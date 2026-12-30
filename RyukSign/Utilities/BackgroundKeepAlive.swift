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
		let manager = _locationManager ?? CLLocationManager()
		_locationManager = manager
		manager.delegate = self
		manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
		manager.distanceFilter = 1000
		manager.pausesLocationUpdatesAutomatically = false
		manager.allowsBackgroundLocationUpdates = true
		manager.showsBackgroundLocationIndicator = true

		switch manager.authorizationStatus {
		case .notDetermined:
			manager.requestAlwaysAuthorization()
			lastError = String.localized("Allow location access so WasmSign can stay running in the background.")
			return false
		case .denied, .restricted:
			lastError = String.localized("Location access is off. Turn it on in Settings, or choose Audio instead.")
			return false
		case .authorizedAlways, .authorizedWhenInUse:
			break
		@unknown default:
			break
		}
		manager.startUpdatingLocation()
		lastError = nil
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
				self.lastError = String.localized("Location access is off. Turn it on in Settings, or choose Audio instead.")
			default:
				break
			}
		}
	}

	nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
		// Deliberately discarded: keep-alive only, never stored/sent.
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
			self.lastError = String.localized("Location access is off. Turn it on in Settings, or choose Audio instead.")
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
		guard _player?.play() == true else {
			lastError = String.localized("Couldn't start background audio")
			return false
		}
		if !_sessionRetained {
			_sessionRetained = true
			BackgroundTaskManager.retainSharedAudioSession()
		}
		lastError = nil
		return true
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
