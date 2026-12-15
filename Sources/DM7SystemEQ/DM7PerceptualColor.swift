import SwiftUI

// Each hue uses its Display P3 cusp, where a channel reaches zero and another reaches one.
enum DM7PerceptualColor {
    static let hues = [25.0, 55.0, 95.0, 145.0]

    static let bandLinearP3: [SIMD3<Double>] = hues.map { hue in
        var lower = 0.0
        var upper = 1.0
        for _ in 0..<32 {
            let chroma = (lower + upper) / 2
            let rgb = linearP3(lightness: 1, chroma: chroma, hue: hue)
            if (0..<3).allSatisfy({ rgb[$0] >= 0 }) {
                lower = chroma
            } else {
                upper = chroma
            }
        }
        let rgb = linearP3(lightness: 1, chroma: lower * 0.9999, hue: hue)
        let peak = max(rgb.x, max(rgb.y, rgb.z))
        return SIMD3(max(0, rgb.x) / peak, max(0, rgb.y) / peak, max(0, rgb.z) / peak)
    }

    static let bandColors: [Color] = bandLinearP3.map { rgb in
        Color(.displayP3, red: encoded(rgb.x), green: encoded(rgb.y), blue: encoded(rgb.z))
    }

    static let nodeColors: [Color] = hues.map { hue in
        let rgb = linearP3(lightness: 0.68, chroma: 0.13, hue: hue)
        return Color(.displayP3, red: encoded(max(0, rgb.x)), green: encoded(max(0, rgb.y)), blue: encoded(max(0, rgb.z)))
    }

    static func linearP3(lightness: Double, chroma: Double, hue: Double) -> SIMD3<Double> {
        let radians = hue * .pi / 180
        let a = chroma * cos(radians)
        let b = chroma * sin(radians)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let blue = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return SIMD3(
            0.8224619687 * r + 0.1775380313 * g,
            0.0331941989 * r + 0.9668058011 * g,
            0.0170826307 * r + 0.0723974407 * g + 0.9105199286 * blue
        )
    }

    private static func encoded(_ linear: Double) -> Double {
        linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
    }
}
