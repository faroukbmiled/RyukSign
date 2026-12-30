//
//  AppUpdateCheckerTests.swift
//  RyukSignTests
//

import XCTest
@testable import RyukSign

final class AppUpdateCheckerTests: XCTestCase {

	func testCommitsAreNotVersions() {
		XCTAssertFalse(AppUpdateChecker.isNewerVersion("8b6e503", than: "3.8.0"))
		XCTAssertEqual(AppUpdateChecker.installedVersion(source: "8b6e503", bundle: "3.8.0"), "3.8.0")
		XCTAssertTrue(AppUpdateChecker.isNewerVersion("5.0.0b6", than: "5.0.0b5"))
		XCTAssertTrue(AppUpdateChecker.isNewerVersion("1234568", than: "1234567"))
	}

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
