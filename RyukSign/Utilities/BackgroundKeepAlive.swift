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

	/// How often the kept-alive app re-runs the notification checks
	/// (library updates, source/GitHub releases, certificates,
	/// watchlist, pinned Telegram channels, self-update).
	private static let _checkInterval: UInt64 = 15 * 60 * 1_000_000_000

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
		_checkLoop = Task { @MainActor [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(nanoseconds: Self._checkInterval)
				guard !Task.isCancelled, self?.isRunning == true else { break }
				await UpdateNotifications.check(background: true)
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
		// Deliberately no setActive(false): the audio session is shared
		// with BackgroundTaskManager (downloads/signing keep-alives),
		// and deactivating here could cut those off. A silent,
		// mixWithOthers session left active costs nothing audible.
	}

	private func _stopAudio() {
		_player?.stop()
		_player = nil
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
		// Transient location errors don't stop the updates.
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
			_player?.prepareToPlay()
		}
		guard _player?.play() == true else {
			lastError = String.localized("Couldn't start background audio")
			return false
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
