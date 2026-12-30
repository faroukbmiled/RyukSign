//
//  AppUpdateCheckerTests.swift
//  RyukSignTests
//

import XCTest
@testable import RyukSign

final class AppUpdateCheckerTests: XCTestCase {

	func testInstalledVersionNeedsANumberFromTheSource() {
		let installed = AppUpdateChecker.installedVersion(source: "Latest", bundle: "16.635.1")
		XCTAssertEqual(installed, "16.635.1")
		XCTAssertFalse(AppUpdateChecker.isNewerVersion("15.535.13", than: installed))
		XCTAssertTrue(AppUpdateChecker.isNewerVersion("16.700.0", than: installed))
		XCTAssertFalse(AppUpdateChecker.isNewerVersion("Latest", than: installed))

		XCTAssertEqual(AppUpdateChecker.installedVersion(source: "", bundle: "16.635.1"), "16.635.1")
		XCTAssertEqual(AppUpdateChecker.installedVersion(source: "21.0", bundle: "1.0"), "21.0")
		XCTAssertEqual(AppUpdateChecker.installedVersion(source: nil, bundle: "1.0"), "1.0")
	}
}
