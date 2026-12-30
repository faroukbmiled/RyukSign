//
//  Thread+run.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

extension Thread {
	/// Blocking work would take one of Swift's few task threads, cancelling only ends the wait
	static func run<T>(_ work: @escaping () throws -> T) async throws -> T {
		let waiter = Waiter<T>()
		return try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { continuation in
				waiter.start(continuation)
				Thread { waiter.finish(Result(catching: work)) }.start()
			}
		} onCancel: {
			waiter.finish(.failure(CancellationError()))
		}
	}
}

/// Work and cancellation race, only the first one may resume
private final class Waiter<T>: @unchecked Sendable {
	private let _lock = NSLock()
	private var _continuation: CheckedContinuation<T, Error>?
	private var _isCancelled = false

	func start(_ continuation: CheckedContinuation<T, Error>) {
		_lock.lock()
		defer { _lock.unlock() }
		if _isCancelled { continuation.resume(throwing: CancellationError()) } else { _continuation = continuation }
	}

	func finish(_ result: Result<T, Error>) {
		_lock.lock()
		defer { _lock.unlock() }
		if let _continuation { _continuation.resume(with: result) } else { _isCancelled = true }
		_continuation = nil
	}
}
