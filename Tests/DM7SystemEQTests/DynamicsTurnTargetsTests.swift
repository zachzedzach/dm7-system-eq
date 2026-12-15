import SwiftUI
import XCTest
@testable import DM7SystemEQ

final class DynamicsTurnTargetsTests: XCTestCase {
    func testEveryDynamicsFieldWritesItsOwnSetting() {
        var settings = DM7DynamicsSettings.default
        let binding = Binding(get: { settings }, set: { settings = $0 })
        let cases: [(DynamicsMode, DynamicsParameter, WritableKeyPath<DM7DynamicsSettings, Double>, Double)] = [
            (.gate, .threshold, \.gateThresholdDB, -32),
            (.gate, .secondary, \.gateRangeDB, 22),
            (.gate, .attack, \.gateAttackMilliseconds, 4),
            (.gate, .release, \.gateReleaseMilliseconds, 240),
            (.compressor, .threshold, \.compressorThresholdDB, -12),
            (.compressor, .secondary, \.compressorRatio, 6),
            (.compressor, .attack, \.compressorAttackMilliseconds, 8),
            (.compressor, .release, \.compressorReleaseMilliseconds, 320),
            (.compressor, .makeup, \.compressorMakeupDB, 3),
            (.limiter, .threshold, \.limiterThresholdDB, -3),
            (.limiter, .release, \.limiterReleaseMilliseconds, 180),
            (.limiter, .makeup, \.limiterMakeupDB, 2)
        ]
        for (mode, parameter, path, value) in cases {
            let before = settings
            let target = DynamicsTurnTargets.target(parameter, mode: mode, settings: binding)
            target.value.wrappedValue = value
            var expected = before
            expected[keyPath: path] = value
            XCTAssertEqual(settings, expected, target.id)
            XCTAssertEqual(target.value.wrappedValue, value, target.id)
        }
    }

    func testTargetsClampAndStayWithTheirSelectedMode() {
        var settings = DM7DynamicsSettings.default
        let binding = Binding(get: { settings }, set: { settings = $0 })
        let compressor = DynamicsTurnTargets.target(.threshold, mode: .compressor, settings: binding)
        settings.limiterMode = true
        let limiter = DynamicsTurnTargets.target(.threshold, mode: .limiter, settings: binding)
        XCTAssertNotEqual(compressor.id, limiter.id)
        limiter.value.wrappedValue = 10
        XCTAssertEqual(settings.limiterThresholdDB, 0)
        XCTAssertEqual(settings.compressorThresholdDB, -18)
        compressor.value.wrappedValue = -80
        XCTAssertEqual(settings.compressorThresholdDB, -60)
        XCTAssertEqual(settings.limiterThresholdDB, 0)
    }
}
