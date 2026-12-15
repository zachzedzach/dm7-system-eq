import SwiftUI

struct TurnTarget {
    let id: String
    let label: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let defaultValue: Double
    var logarithmic = false
    var unit = ""
    var decimals = 1
}

enum DynamicsMode {
    case gate, compressor, limiter
}

enum DynamicsParameter {
    case threshold, secondary, attack, release, makeup
}

enum DynamicsTurnTargets {
    static func target(_ parameter: DynamicsParameter, mode: DynamicsMode,
                       settings: Binding<DM7DynamicsSettings>) -> TurnTarget {
        let title = mode == .gate ? "DYN1" : "DYN2"
        let type = mode == .gate ? "GATE" : mode == .limiter ? "LIMITER" : "COMP"
        let path: WritableKeyPath<DM7DynamicsSettings, Double>
        let name: String
        let range: ClosedRange<Double>
        let defaultValue: Double
        let unit: String
        let decimals: Int
        let logarithmic: Bool
        switch parameter {
        case .threshold:
            path = mode == .gate ? \.gateThresholdDB : mode == .limiter ? \.limiterThresholdDB : \.compressorThresholdDB
            (name, range, defaultValue, unit, decimals, logarithmic) = ("THR", -60...0, mode == .gate ? -55 : mode == .limiter ? -6 : -18, "dB", 0, false)
        case .secondary:
            precondition(mode != .limiter)
            path = mode == .gate ? \.gateRangeDB : \.compressorRatio
            (name, range, defaultValue, unit, decimals, logarithmic) = mode == .gate
                ? ("RANGE", 0...60, 30, "dB", 0, false) : ("RATIO", 1...20, 4, ":1", 1, false)
        case .attack:
            precondition(mode != .limiter)
            path = mode == .gate ? \.gateAttackMilliseconds : \.compressorAttackMilliseconds
            (name, range, defaultValue, unit, decimals, logarithmic) = ("ATT", 0.1...500, 10, "ms", 1, true)
        case .release:
            path = mode == .gate ? \.gateReleaseMilliseconds : mode == .limiter ? \.limiterReleaseMilliseconds : \.compressorReleaseMilliseconds
            (name, range, defaultValue, unit, decimals, logarithmic) = ("REL", 5...2_000, 100, "ms", 0, true)
        case .makeup:
            precondition(mode != .gate)
            path = mode == .limiter ? \.limiterMakeupDB : \.compressorMakeupDB
            (name, range, defaultValue, unit, decimals, logarithmic) = ("MAKEUP", -12...12, 0, "dB", 1, false)
        }
        let value = Binding<Double>(get: { settings.wrappedValue[keyPath: path] }, set: { next in
            var updated = settings.wrappedValue
            updated[keyPath: path] = min(max(next, range.lowerBound), range.upperBound)
            settings.wrappedValue = updated
        })
        return TurnTarget(id: "\(title)-\(type)-\(name)", label: "\(title) \(name)", value: value,
                          range: range, defaultValue: defaultValue, logarithmic: logarithmic, unit: unit, decimals: decimals)
    }
}

struct EncoderScale {
    let range: ClosedRange<Double>
    let logarithmic: Bool

    func normalized(_ value: Double) -> Double {
        let safe = min(max(value, range.lowerBound), range.upperBound)
        if logarithmic {
            return log(safe / range.lowerBound) / log(range.upperBound / range.lowerBound)
        }
        return (safe - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    func value(at position: Double) -> Double {
        let t = min(max(position, 0), 1)
        if logarithmic {
            return range.lowerBound * pow(range.upperBound / range.lowerBound, t)
        }
        return range.lowerBound + t * (range.upperBound - range.lowerBound)
    }
}

private struct TurnSelection: ViewModifier {
    let target: TurnTarget
    @Binding var selection: TurnTarget?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { selection = target })
            .overlay {
                if selection?.id == target.id {
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(Color(red: 141/255, green: 213/255, blue: 230/255), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func turnSelectable(_ target: TurnTarget, selection: Binding<TurnTarget?>) -> some View {
        modifier(TurnSelection(target: target, selection: selection))
    }
}
