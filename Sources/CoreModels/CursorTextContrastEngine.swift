import Foundation

/// Двенадцать равноудалённых секторов цветового круга (шаг 30°).
public enum ColorWheelSector: Int, CaseIterable, Sendable, Hashable {
    case red = 0          // 0°
    case orange = 1       // 30°
    case yellow = 2       // 60°
    case chartreuse = 3   // 90°
    case green = 4        // 120°
    case springGreen = 5  // 150°
    case cyan = 6         // 180°
    case azure = 7        // 210°
    case blue = 8         // 240°
    case violet = 9       // 270°
    case magenta = 10     // 300°
    case rose = 11        // 330°

    /// Таблица противоположных (комплементарных) секторов цветового круга.
    public static let complementaryTable: [ColorWheelSector: ColorWheelSector] = [
        .red: .cyan,
        .orange: .azure,
        .yellow: .blue,
        .chartreuse: .violet,
        .green: .magenta,
        .springGreen: .rose,
        .cyan: .red,
        .azure: .orange,
        .blue: .yellow,
        .violet: .chartreuse,
        .magenta: .green,
        .rose: .springGreen
    ]

    public var centerHueDegrees: Double {
        Double(rawValue) * 30.0
    }

    public var opposite: ColorWheelSector {
        Self.complementaryTable[self] ?? Self(rawValue: (rawValue + 6) % 12)!
    }

    public static func sector(forHueDegrees hue: Double) -> ColorWheelSector {
        let normalized = ((hue.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        let index = Int(((normalized + 15.0).truncatingRemainder(dividingBy: 360.0)) / 30.0) % 12
        return ColorWheelSector(rawValue: index) ?? .red
    }
}

/// Расчёт автоматической инверсии и контраста цвета текста под курсором.
public enum CursorTextContrastEngine: Sendable {
    public static let pureWhite = RGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    public static let nearBlack = RGBAColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1.0)

    /// Alpha-композитинг полупрозрачного цвета поверх непрозрачного фона в sRGB.
    public static func composite(_ foreground: RGBAColor, over background: RGBAColor) -> RGBAColor {
        let a = clamp01(foreground.alpha)
        let inv = 1.0 - a
        return RGBAColor(
            red: clamp01(foreground.red * a + background.red * inv),
            green: clamp01(foreground.green * a + background.green * inv),
            blue: clamp01(foreground.blue * a + background.blue * inv),
            alpha: 1.0
        )
    }

    /// Относительная яркость цвета по WCAG 2.1.
    public static func relativeLuminance(of color: RGBAColor) -> Double {
        func linearize(_ channel: Double) -> Double {
            let c = clamp01(channel)
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(color.red)
            + 0.7152 * linearize(color.green)
            + 0.0722 * linearize(color.blue)
    }

    /// Контрастное отношение двух цветов по WCAG 2.1 (от 1.0 до 21.0).
    public static func contrastRatio(_ a: RGBAColor, _ b: RGBAColor) -> Double {
        let l1 = relativeLuminance(of: a)
        let l2 = relativeLuminance(of: b)
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Перевод sRGB в HSV (оттенок в градусах `[0, 360)`).
    public static func rgbToHSV(_ color: RGBAColor) -> (hueDegrees: Double, saturation: Double, value: Double) {
        let r = clamp01(color.red)
        let g = clamp01(color.green)
        let b = clamp01(color.blue)
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let delta = maxC - minC
        let saturation = maxC == 0 ? 0.0 : delta / maxC
        var hue = 0.0
        if delta > 0.00001 {
            if maxC == r {
                hue = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == g {
                hue = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                hue = 60.0 * (((r - g) / delta) + 4.0)
            }
            if hue < 0 { hue += 360.0 }
        }
        return (hue, saturation, maxC)
    }

    /// Перевод HSV (оттенок в градусах) в sRGB.
    public static func hsvToRGB(hueDegrees: Double, saturation: Double, value: Double, alpha: Double = 1.0) -> RGBAColor {
        let h = ((hueDegrees.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        let s = clamp01(saturation)
        let v = clamp01(value)
        let c = v * s
        let x = c * (1.0 - abs(((h / 60.0).truncatingRemainder(dividingBy: 2.0)) - 1.0))
        let m = v - c
        let (r1, g1, b1): (Double, Double, Double)
        switch h {
        case 0..<60: (r1, g1, b1) = (c, x, 0)
        case 60..<120: (r1, g1, b1) = (x, c, 0)
        case 120..<180: (r1, g1, b1) = (0, c, x)
        case 180..<240: (r1, g1, b1) = (0, x, c)
        case 240..<300: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        return RGBAColor(red: clamp01(r1 + m), green: clamp01(g1 + m), blue: clamp01(b1 + m), alpha: clamp01(alpha))
    }

    /// Кратчайшее угловое расстояние между двумя оттенками на круге `[0, 180]`.
    public static func shortestHueDistance(_ h1: Double, _ h2: Double) -> Double {
        let diff = abs(h1 - h2).truncatingRemainder(dividingBy: 360.0)
        return min(diff, 360.0 - diff)
    }

    /// Возвращает исходный цвет текста, либо инвертирует его в противоположный сектор круга при конфликте с курсором.
    public static func resolvedTextColor(
        text: RGBAColor,
        cursorBackground: RGBAColor,
        panelBackground: RGBAColor
    ) -> RGBAColor {
        let effectiveBg = composite(cursorBackground, over: panelBackground)
        let effectiveText = composite(text, over: effectiveBg)
        let bgLum = relativeLuminance(of: effectiveBg)
        let textLum = relativeLuminance(of: effectiveText)
        let currentContrast = contrastRatio(effectiveText, effectiveBg)

        let textHSV = rgbToHSV(effectiveText)
        let bgHSV = rgbToHSV(effectiveBg)
        let textIsChromatic = textHSV.saturation >= 0.16 && textHSV.value >= 0.08
        let bgIsChromatic = bgHSV.saturation >= 0.16 && bgHSV.value >= 0.08
        let sameOrAdjacentRange = textIsChromatic && bgIsChromatic
            && shortestHueDistance(textHSV.hueDegrees, bgHSV.hueDegrees) <= 70.0
        let polarityMismatch = (bgLum < 0.36 && textLum < 0.25) || (bgLum > 0.65 && textLum > 0.72)

        let needsInversion = (sameOrAdjacentRange && currentContrast < 7.0)
            || currentContrast < 4.5
            || polarityMismatch
        guard needsInversion else { return text }

        let preferLight = bgLum < 0.36
        guard textHSV.saturation >= 0.16 else {
            return preferLight ? pureWhite : nearBlack
        }

        let oppositeHue = ColorWheelSector.sector(forHueDegrees: textHSV.hueDegrees).opposite.centerHueDegrees
        if preferLight {
            let whiteContrast = contrastRatio(pureWhite, effectiveBg)
            let target = min(4.5, max(3.5, whiteContrast * 0.90))
            for sat in [0.90, 0.75, 0.60, 0.45, 0.32, 0.22, 0.12] {
                let candidate = hsvToRGB(hueDegrees: oppositeHue, saturation: sat, value: 1.0)
                if contrastRatio(candidate, effectiveBg) >= target {
                    return candidate
                }
            }
            for neighborHue in [oppositeHue + 25.0, oppositeHue - 25.0] {
                for sat in [0.55, 0.45, 0.32, 0.22, 0.12] {
                    let candidate = hsvToRGB(hueDegrees: neighborHue, saturation: sat, value: 1.0)
                    if contrastRatio(candidate, effectiveBg) >= target {
                        return candidate
                    }
                }
            }
            return pureWhite
        } else {
            let blackContrast = contrastRatio(nearBlack, effectiveBg)
            let target = min(4.5, max(3.5, blackContrast * 0.90))
            for val in [0.55, 0.45, 0.35, 0.25, 0.18, 0.10, 0.0] {
                let candidate = hsvToRGB(hueDegrees: oppositeHue, saturation: 0.85, value: val)
                if contrastRatio(candidate, effectiveBg) >= target {
                    return candidate
                }
            }
            return nearBlack
        }
    }

    private static func clamp01(_ value: Double) -> Double {
        min(max(value, 0.0), 1.0)
    }
}
