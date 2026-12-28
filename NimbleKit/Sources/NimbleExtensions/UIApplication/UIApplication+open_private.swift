//
//  UIApplication+open.swift
//  Feather
//
//  Created by samara on 21.04.2025.
//

import UIKit.UIApplication

extension UIApplication {
	/// Opens an app with an identifier
	/// - Parameter identifier: Application identifier
	@discardableResult
	static public func openApp(with identifier: String) -> Bool {
		let classNameBase64 = "TFNBcHBsaWNhdGlvbldvcmtzcGFjZQ==" 			// LSApplicationWorkspace
		let defaultSelectorBase64 = "ZGVmYXVsdFdvcmtzcGFjZQ=="     			// defaultWorkspace
		let openSelectorBase64 = "b3BlbkFwcGxpY2F0aW9uV2l0aEJ1bmRsZUlEOg==" // openApplicationWithBundleID:
		
		guard
			let classNameData = Data(base64Encoded: classNameBase64),
			let defaultSelectorData = Data(base64Encoded: defaultSelectorBase64),
			let openSelectorData = Data(base64Encoded: openSelectorBase64),
			let className = String(data: classNameData, encoding: .utf8),
			let defaultSelector = String(data: defaultSelectorData, encoding: .utf8),
			let openSelector = String(data: openSelectorData, encoding: .utf8)
		else {
			return false
		}
		
		guard
			let workspaceClass = NSClassFromString(className) as? NSObject.Type,
			let workspace = workspaceClass.perform(NSSelectorFromString(defaultSelector))?.takeUnretainedValue()
		else {
			return false
		}
		
		let selector = NSSelectorFromString(openSelector)
		guard let workspaceObject = workspace as? NSObject, workspaceObject.responds(to: selector) else { return false }
		typealias Function = @convention(c) (AnyObject, Selector, NSString) -> Bool
		let function = unsafeBitCast(workspaceObject.method(for: selector), to: Function.self)
		return function(workspaceObject, selector, identifier as NSString)
	}

	/// Whether an app with this bundle ID is actually installed.
	static public func isAppInstalled(with identifier: String) -> Bool {
		let className = "LSApplicationWorkspace"
		guard let workspaceClass = NSClassFromString(className) as? NSObject.Type,
			  let workspace = workspaceClass.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject
		else { return false }
		let selector = NSSelectorFromString("applicationIsInstalled:")
		guard workspace.responds(to: selector) else { return false }
		typealias Function = @convention(c) (AnyObject, Selector, NSString) -> Bool
		let function = unsafeBitCast(workspace.method(for: selector), to: Function.self)
		return function(workspace, selector, identifier as NSString)
	}

	/// Returns install progress for a bundle identifier (0.0 – 1.0)
	/// - Parameters:
	///   - identifier: Bundle identifier
	///   - synchronous: Whether the call should block
	/// - Returns: Progress value if available
	nonisolated static public func installProgress(
		for identifier: String,
		makeSynchronous synchronous: Bool = true
	) -> Double? {

		let classNameBase64 = "TFNBcHBsaWNhdGlvbldvcmtzcGFjZQ==" // LSApplicationWorkspace
		let defaultSelectorBase64 = "ZGVmYXVsdFdvcmtzcGFjZQ=="   // defaultWorkspace
		let progressSelectorBase64 = "aW5zdGFsbFByb2dyZXNzRm9yQnVuZGxlSUQ6bWFrZVN5bmNocm9ub3VzOg==" // installProgressForBundleID:makeSynchronous:

		guard
			let className = String(data: Data(base64Encoded: classNameBase64)!, encoding: .utf8),
			let defaultSelector = String(data: Data(base64Encoded: defaultSelectorBase64)!, encoding: .utf8),
			let progressSelector = String(data: Data(base64Encoded: progressSelectorBase64)!, encoding: .utf8),
			let workspaceClass = NSClassFromString(className) as? NSObject.Type,
			let workspace = workspaceClass.perform(NSSelectorFromString(defaultSelector))?.takeUnretainedValue() as? NSObject
		else { return nil }

		let selector = NSSelectorFromString(progressSelector)
		guard workspace.responds(to: selector) else { return nil }

		typealias Function = @convention(c) (AnyObject, Selector, NSString, Bool) -> Unmanaged<AnyObject>?
		let function = unsafeBitCast(workspace.method(for: selector), to: Function.self)
		return (function(workspace, selector, identifier as NSString, synchronous)?.takeUnretainedValue() as? Progress)?.fractionCompleted
	}
}
