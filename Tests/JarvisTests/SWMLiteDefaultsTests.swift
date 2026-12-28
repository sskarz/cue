import Foundation
import XCTest
@testable import JarvisCore

final class SWMLiteDefaultsTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "SWMLiteDefaultsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        SWMLiteConfig.setTestOverride(nil)
    }

    override func tearDown() {
        SWMLiteConfig.setTestOverride(nil)
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testEnabledByDefaultWhenNoPreferenceIsSaved() {
        XCTAssertNil(defaults.object(forKey: SWMLiteConfig.defaultsKey))
        XCTAssertTrue(SWMLiteConfig.resolveEnabled(environmentValue: nil, defaults: defaults))
        XCTAssertTrue(SWMLiteConfig.resolveEnabled(environmentValue: "", defaults: defaults))
        XCTAssertTrue(SWMLiteConfig.resolveEnabled(environmentValue: "   ", defaults: defaults))
    }

    func testExplicitSavedOffIsPreserved() {
        SWMLiteConfig.setEnabled(false, defaults: defaults)
        XCTAssertFalse(SWMLiteConfig.resolveEnabled(environmentValue: nil, defaults: defaults))
        XCTAssertFalse(SWMLiteConfig.resolveEnabled(environmentValue: "maybe", defaults: defaults))
    }

    func testExplicitSavedOnIsPreserved() {
        SWMLiteConfig.setEnabled(true, defaults: defaults)
        XCTAssertTrue(SWMLiteConfig.resolveEnabled(environmentValue: nil, defaults: defaults))
    }

    func testExplicitEnvironmentOffOverridesDefaultAndSavedOn() {
        for raw in ["0", "false", "FALSE", "no", "off", " Off "] {
            XCTAssertFalse(
                SWMLiteConfig.resolveEnabled(environmentValue: raw, defaults: defaults),
                "CUE_SWM_LITE=\(raw) should disable SWM-Lite"
            )
            SWMLiteConfig.setEnabled(true, defaults: defaults)
            XCTAssertFalse(
                SWMLiteConfig.resolveEnabled(environmentValue: raw, defaults: defaults),
                "CUE_SWM_LITE=\(raw) should override a saved on preference"
            )
        }
    }

    func testExplicitEnvironmentOnOverridesSavedOff() {
        SWMLiteConfig.setEnabled(false, defaults: defaults)
        for raw in ["1", "true", "TRUE", "yes", "on", " On "] {
            XCTAssertTrue(
                SWMLiteConfig.resolveEnabled(environmentValue: raw, defaults: defaults),
                "CUE_SWM_LITE=\(raw) should enable SWM-Lite"
            )
        }
    }

    func testUnrecognizedEnvironmentValueFallsBackToSavedPreference() {
        SWMLiteConfig.setEnabled(false, defaults: defaults)
        XCTAssertFalse(SWMLiteConfig.resolveEnabled(environmentValue: "2", defaults: defaults))
    }

    func testTestOverrideStillWins() {
        SWMLiteConfig.setEnabled(false, defaults: defaults)
        SWMLiteConfig.setTestOverride(true)
        XCTAssertTrue(SWMLiteConfig.isEnabled)
        SWMLiteConfig.setTestOverride(false)
        XCTAssertFalse(SWMLiteConfig.isEnabled)
        SWMLiteConfig.setTestOverride(nil)
    }
}
