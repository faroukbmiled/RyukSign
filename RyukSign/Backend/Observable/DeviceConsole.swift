//
//  DeviceConsole.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import IDeviceSwift

struct ConsoleFilter: Equatable {
	var level = DeviceLogEntry.Level.notice
	var isAppsOnly = false
	var shownProcesses: Set<String> = []
	var hiddenProcesses: Set<String> = []
	var search = ""

	var isDefault: Bool {
		var filter = self
		filter.search = ""
		return filter == ConsoleFilter()
	}

	func accepts(_ level: DeviceLogEntry.Level, _ process: String, isApp: Bool) -> Bool {
		level >= self.level
			&& (isApp || !isAppsOnly)
			&& (shownProcesses.isEmpty || shownProcesses.contains(process))
			&& !hiddenProcesses.contains(process)
	}

	func accepts(_ entry: DeviceLogEntry) -> Bool {
		accepts(entry.level, entry.process, isApp: entry.isApp)
			&& [entry.message, entry.process, entry.library, entry.subsystem, entry.category].contains { $0.matches(search: search) }
	}

	mutating func showOnly(_ process: String) {
		shownProcesses = [process]
		hiddenProcesses.remove(process)
	}

	mutating func hide(_ process: String) {
		shownProcesses.remove(process)
		hiddenProcesses.insert(process)
	}
}

struct ConsoleLines {
	var entries: [DeviceLogEntry] = []
	var version = 0
	/// Changes when the list is a different one, not just a longer one
	var generation = 0
}

@MainActor
final class DeviceConsole: ObservableObject {
	enum Phase: Equatable {
		case connecting, live, paused
		case failed(String)
	}

	enum Failure: LocalizedError {
		case silent

		var errorDescription: String? { .localized("This device stopped sending logs. Try again in a minute.") }
	}

	@Published private(set) var phase = Phase.connecting
	@Published private(set) var lines = ConsoleLines()
	@Published var filter = ConsoleFilter() {
		didSet {
			guard filter != oldValue else { return }
			_queue.async { [_buffer, filter] in _buffer.apply(filter) }
			_refresh()
		}
	}

	var isRunning: Bool { phase == .connecting || phase == .live }
	var processes: [String: Int] { _buffer.processes }

	private static let _backgroundLimit: UInt64 = 10 * 60 * 1_000_000_000
	private static let _updateInterval: UInt64 = 300_000_000
	/// 15 seconds, a phone always logs something
	private static let _maxSilentUpdates = 50

	private let _buffer = ConsoleBuffer()
	private let _queue = DispatchQueue(label: "app.ryuksign.console", qos: .userInitiated)
	private var _stream: Task<Void, Never>?
	private var _updates: Task<Void, Never>?
	private var _backgroundTimer: Task<Void, Never>?
	private var _isPausedByUser = false
	private var _isConnected = false

	// MARK: Controls

	func resume() {
		_isPausedByUser = false
		appear()
	}

	func pause() {
		_isPausedByUser = true
		_stop()
	}

	func clear() {
		_queue.async { [_buffer] in _buffer.clear() }
		_refresh()
	}

	func appear() {
		guard !_isPausedByUser, _stream == nil else { return }
		_start()
	}

	func disappear() {
		_stop()
	}

	func enterBackground() {
		guard isRunning else { return }
		_backgroundTimer?.cancel()
		_backgroundTimer = Task { [weak self] in
			try? await Task.sleep(nanoseconds: Self._backgroundLimit)
			guard !Task.isCancelled else { return }
			self?.pause()
		}
	}

	func enterForeground() {
		_backgroundTimer?.cancel()
		_backgroundTimer = nil
	}

	func export() async throws -> URL {
		let entries = lines.entries
		return try await Task.detached {
			let url = FileManager.default.temporaryDirectory
				.appendingPathComponent("Console \(LogFormat.fileStamp(Date())).txt")
			try entries.map(\.exportText).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
			return url
		}.value
	}

	// MARK: Stream

	private func _start() {
		phase = .connecting
		_isConnected = false
		let id = _buffer.open()

		_stream = Task { [weak self, _buffer] in
			do {
				guard try await InstallConnection.connect() else { throw InstallConnection.Failure.mobileData }
				let stream = try await InstallConnection.open { try DeviceLogStream() }
				try Task.checkCancellation()
				self?._isConnected = true
				try await Thread.run {
					try stream.read {
						_buffer.wants(id, $0, $1, isApp: $2)
					} onEntry: {
						_buffer.append($0)
					}
				}
			} catch {
				guard !Task.isCancelled else { return }
				self?._fail(error)
			}
		}
		// Apart from the stream, which can hang on a lost connection
		_updates = Task { [weak self] in
			let keepAlive = BackgroundTaskManager(
				taskName: "Console",
				expirationTitle: .localized("Console paused"),
				expirationBody: .localized("Open RyukSign to continue")
			)
			keepAlive.start()
			defer { keepAlive.stop() }

			await BuiltInTunnel.shared.keepingAwake {
				var received = 0
				var silentUpdates = 0
				while !Task.isCancelled {
					try? await Task.sleep(nanoseconds: Self._updateInterval)
					guard !Task.isCancelled, let self else { return }

					let total = self._buffer.received
					silentUpdates = self._isConnected && total == received ? silentUpdates + 1 : 0
					received = total
					if total > 0, self.phase == .connecting { self.phase = .live }
					if silentUpdates > Self._maxSilentUpdates { self._fail(Failure.silent) }
					self._refresh()
				}
			}
		}
	}

	private func _fail(_ error: Error) {
		FileLogger.error(error.message, category: "console")
		_stop(.failed(error.message))
	}

	private func _stop(_ phase: Phase = .paused) {
		guard _stream != nil else { return }
		_buffer.close()
		_stream?.cancel()
		_stream = nil
		_updates?.cancel()
		_updates = nil
		enterForeground()
		_refresh()
		self.phase = phase
	}

	private func _refresh() {
		_queue.async { [weak self, _buffer] in
			let new = _buffer.lines
			DispatchQueue.main.async {
				guard let self, new.version > self.lines.version else { return }
				self.lines = new
			}
		}
	}

	deinit {
		_buffer.close()
		_stream?.cancel()
		_updates?.cancel()
	}
}

// MARK: - ConsoleBuffer
/// Busy phones log over 10,000 lines a second
private final class ConsoleBuffer: @unchecked Sendable {
	private static let _limit = 10_000
	/// Dropping lines one by one would move the whole list every time
	private static let _slack = 1_000

	private let _lock = NSLock()
	private var _stream: UUID?
	private var _received = 0
	private var _appended = 0
	private var _filter = ConsoleFilter()
	private var _entries: [DeviceLogEntry] = []
	private var _lines = ConsoleLines()
	private var _processes: [String: Int] = [:]

	var received: Int { _lock.withLock { _received } }
	var lines: ConsoleLines { _lock.withLock { _lines } }
	var processes: [String: Int] { _lock.withLock { _processes } }

	func open() -> UUID {
		_lock.withLock {
			let id = UUID()
			_stream = id
			_received = 0
			return id
		}
	}

	func close() {
		_lock.withLock { _stream = nil }
	}

	/// - Returns: Nil once the stream was closed
	func wants(_ stream: UUID, _ level: DeviceLogEntry.Level, _ process: String, isApp: Bool) -> Bool? {
		_lock.withLock {
			guard stream == _stream else { return nil }
			_received += 1
			_processes[process, default: 0] += 1
			return _filter.accepts(level, process, isApp: isApp)
		}
	}

	func append(_ entry: DeviceLogEntry) {
		_lock.withLock {
			_entries.append(entry)
			_appended += 1
			_trim(&_entries)
			guard _filter.accepts(entry) else { return }
			_lines.entries.append(entry)
			_lines.version += 1
			_trim(&_lines.entries)
		}
	}

	func apply(_ filter: ConsoleFilter) {
		let (entries, appended) = _lock.withLock {
			_filter = filter
			return (_entries, _appended)
		}
		let matches = entries.filter(filter.accepts)
		_lock.withLock {
			_replaceLines(with: matches + _entries.suffix(_appended - appended).filter(filter.accepts))
		}
	}

	func clear() {
		_lock.withLock {
			_entries = []
			_replaceLines(with: [])
		}
	}

	private func _replaceLines(with entries: [DeviceLogEntry]) {
		_lines = ConsoleLines(entries: entries, version: _lines.version + 1, generation: _lines.generation + 1)
	}

	private func _trim(_ entries: inout [DeviceLogEntry]) {
		guard entries.count >= Self._limit + Self._slack else { return }
		entries.removeFirst(Self._slack)
	}
}

// MARK: - DeviceLogEntry
extension DeviceLogEntry {
	var exportText: String {
		let source = library.isEmpty || library == process ? process : "\(process)(\(library))"
		let label = subsystem.isEmpty ? "" : " [\(subsystem):\(category)]"
		return "\(LogFormat.fullStamp(date)) \(source)[\(pid)] <\(level.name)>\(label) \(message)"
	}
}

extension DeviceLogEntry.Level {
	var title: String {
		switch self {
		case .debug: .localized("Debug")
		case .info: .localized("Info")
		case .notice: .localized("Default")
		case .error: .localized("Error")
		case .fault: .localized("Fault")
		}
	}

	/// For exports, same names as Console on the Mac
	var name: String {
		switch self {
		case .debug: "Debug"
		case .info: "Info"
		case .notice: "Default"
		case .error: "Error"
		case .fault: "Fault"
		}
	}
}
