import Foundation

/// 색 하나. AppKit·SwiftUI에 기대지 않아 그대로 단위 시험한다.
public struct BoxRGBA: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// 0xRRGGBB로 적는다.
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    /// 불투명도만 바꾼 같은 색.
    public func withAlpha(_ a: Double) -> BoxRGBA {
        BoxRGBA(red: red, green: green, blue: blue, alpha: min(max(a, 0), 1))
    }

    /// 8비트 채널 값(0…255). 반올림은 가장 가까운 정수, 정확히 절반이면 올린다.
    public var bytes: (r: Int, g: Int, b: Int) {
        func q(_ v: Double) -> Int { Int((v * 255).rounded(.toNearestOrAwayFromZero)) }
        return (q(red), q(green), q(blue))
    }

    /// 0xRRGGBB로 되돌린다. 시험에서 읽기 쉽게.
    public var hex: UInt32 {
        let b = bytes
        return UInt32(b.r) << 16 | UInt32(b.g) << 8 | UInt32(b.b)
    }
}

/// 배경 조절 값. 둘 다 정수 백분율이고 5 단위로 움직인다.
public struct BackgroundSettings: Sendable, Equatable {
    /// 투명도 0~95.
    public var transparency: Int
    /// 밝기 0~100.
    public var brightness: Int

    public init(transparency: Int, brightness: Int) {
        self.transparency = transparency
        self.brightness = brightness
    }

    /// 흰 문서에 맞춘 처음 값.
    public static let `default` = BackgroundSettings(transparency: 80, brightness: 85)

    public static let step = 5
    public static let transparencyRange = 0...95
    public static let brightnessRange = 0...100

    /// 저장된 값이 쓸 만한지. 범위와 단계가 맞아야 한다. 저장한 0도 유효하다.
    public static func validTransparency(_ v: Int) -> Bool {
        transparencyRange.contains(v) && v % step == 0
    }

    public static func validBrightness(_ v: Int) -> Bool {
        brightnessRange.contains(v) && v % step == 0
    }

    /// 항목마다 따로 본다. 하나가 잘못돼도 다른 하나는 살린다.
    public static func sanitized(transparency: Int?, brightness: Int?) -> BackgroundSettings {
        BackgroundSettings(
            transparency: transparency.flatMap { validTransparency($0) ? $0 : nil }
                ?? `default`.transparency,
            brightness: brightness.flatMap { validBrightness($0) ? $0 : nil }
                ?? `default`.brightness
        )
    }
}

/// 배경 조절의 셈. 모두 순수 함수다.
public enum BackgroundMath {

    /// 채우기 불투명도 A = 1 − T/100.
    public static func fillAlpha(transparency T: Int) -> Double {
        1 - Double(T) / 100
    }

    /// 배경색 C. B가 0·20·100일 때 각각 #000000·#172331·#FFFFFF이고
    /// 인접한 두 기준점 사이에서 채널별로 선형 보간한다.
    public static func background(brightness B: Int) -> BoxRGBA {
        let b = min(max(B, 0), 100)
        let 검정 = BoxRGBA(hex: 0x000000)
        let 기본 = BoxRGBA(hex: 0x172331)
        let 흰색 = BoxRGBA(hex: 0xFFFFFF)
        if b <= 20 {
            return mix(검정, 기본, Double(b) / 20)
        }
        return mix(기본, 흰색, Double(b - 20) / 80)
    }

    /// 채널별 선형 보간. 8비트로 반올림해 되돌린다(정확히 절반이면 올린다).
    static func mix(_ a: BoxRGBA, _ b: BoxRGBA, _ t: Double) -> BoxRGBA {
        func ch(_ x: Double, _ y: Double) -> Double {
            let v = (x + (y - x) * t) * 255
            return v.rounded(.toNearestOrAwayFromZero) / 255
        }
        return BoxRGBA(red: ch(a.red, b.red), green: ch(a.green, b.green), blue: ch(a.blue, b.blue))
    }

    /// 안쪽 선의 불투명도 A².
    public static func borderAlpha(transparency T: Int) -> Double {
        let a = fillAlpha(transparency: T)
        return a * a
    }

    /// 그림자 불투명도 0.25 × A².
    public static func shadowAlpha(transparency T: Int) -> Double {
        0.25 * borderAlpha(transparency: T)
    }

    /// 글자 윤곽의 불투명도. 배경이 불투명해도 중간 회색 부근에서는 윤곽을 남기고,
    /// 투명도 65%부터는 더 번지지 않게 고정한다.
    public static func rimOpacity(transparency T: Int, brightness B: Int) -> Double {
        let middle = max(0, 1 - abs(Double(B) - 50) / 25)
        return 0.95 * max(middle, min(1, Double(T) / 65))
    }

    /// B가 0~50이면 밝은 글자, 55~100이면 어두운 글자.
    public static func usesLightInk(brightness B: Int) -> Bool { B <= 50 }

    /// 상세는 작은 문구를 읽도록 불투명한 한 면으로 채운다.
    /// B 0~50이면 C와 #263442의 채널별 작은 값, 55~100이면 C와 #E6EEF7의 큰 값.
    public static func detailBackground(brightness B: Int) -> BoxRGBA {
        let c = background(brightness: B)
        if usesLightInk(brightness: B) {
            let 어둠 = BoxRGBA(hex: 0x263442)
            return BoxRGBA(red: min(c.red, 어둠.red), green: min(c.green, 어둠.green),
                           blue: min(c.blue, 어둠.blue))
        }
        let 밝음 = BoxRGBA(hex: 0xE6EEF7)
        return BoxRGBA(red: max(c.red, 밝음.red), green: max(c.green, 밝음.green),
                       blue: max(c.blue, 밝음.blue))
    }

    /// «투명도 줄이기»가 켜지면 실제 투명도를 0으로 고정한다. 저장값은 건드리지 않는다.
    public static func effectiveTransparency(saved: Int, reduceTransparency: Bool) -> Int {
        reduceTransparency ? 0 : saved
    }
}

/// 박스와 상세가 쓰는 색 전부. **여기 한곳에서만** 색을 정한다.
/// 배경 조절 값에서 만들어 내므로 투명도·밝기가 바뀌면 전부 따라 바뀐다.
public struct BoxPalette: Sendable, Equatable {
    /// 실제로 쓰는 투명도(«투명도 줄이기»를 반영한 값).
    public var transparency: Int
    public var brightness: Int

    // 바탕과 테두리
    public var background: BoxRGBA
    public var detailBackground: BoxRGBA
    public var compactBorder: BoxRGBA
    public var detailBorder: BoxRGBA

    // 선
    public var headerRule: BoxRGBA
    public var rowSeparator: BoxRGBA
    public var fiveHourBar: BoxRGBA

    // 글자
    public var ink: BoxRGBA
    public var mutedInk: BoxRGBA
    public var quiet: BoxRGBA
    public var loading: BoxRGBA
    public var resetTime: BoxRGBA
    /// 글자 윤곽.
    public var rim: BoxRGBA

    // 값 색
    public var warn: BoxRGBA
    public var limit: BoxRGBA
    public var symbol: BoxRGBA

    /// 작업별 비중의 막대와 수치, 막대의 바탕.
    public var accent: BoxRGBA
    public var barTrack: BoxRGBA

    /// 대체 마크 타일.
    public var markTile: BoxRGBA

    /// 채우기·선·그림자의 불투명도.
    public var fillAlpha: Double
    public var borderAlpha: Double
    public var shadowAlpha: Double
    /// 글자 윤곽의 불투명도.
    public var rimOpacity: Double

    public static let shadowColor = BoxRGBA(hex: 0x07101F)

    /// 배경 조절 값에서 색 한 벌을 만든다.
    public static func make(_ settings: BackgroundSettings, reduceTransparency: Bool = false) -> BoxPalette {
        let T = BackgroundMath.effectiveTransparency(
            saved: settings.transparency, reduceTransparency: reduceTransparency
        )
        let B = settings.brightness
        let 밝은글자 = BackgroundMath.usesLightInk(brightness: B)

        return BoxPalette(
            transparency: T,
            brightness: B,
            background: BackgroundMath.background(brightness: B),
            detailBackground: BackgroundMath.detailBackground(brightness: B),
            compactBorder: BoxRGBA(hex: 밝은글자 ? 0x64758A : 0x68798C),
            detailBorder: BoxRGBA(hex: 밝은글자 ? 0x536172 : 0x8395A7),
            headerRule: BoxRGBA(hex: 밝은글자 ? 0x394757 : 0xC4CFD9),
            rowSeparator: BoxRGBA(hex: 밝은글자 ? 0x394757 : 0xC4CFD9),
            fiveHourBar: BoxRGBA(hex: 밝은글자 ? 0x536172 : 0x8395A7),
            ink: BoxRGBA(hex: 밝은글자 ? 0xF7FAFF : 0x172331),
            mutedInk: BoxRGBA(hex: 밝은글자 ? 0xC2CEDA : 0x46596D),
            quiet: BoxRGBA(hex: 밝은글자 ? 0xBAC9D9 : 0x41566B),
            loading: BoxRGBA(hex: 밝은글자 ? 0xBAC9D9 : 0x41566B),
            resetTime: BoxRGBA(hex: 밝은글자 ? 0xE1EBF6 : 0x2C4058),
            rim: BoxRGBA(hex: 밝은글자 ? 0x07101F : 0xFFFFFF),
            warn: BoxRGBA(hex: 밝은글자 ? 0xFFC365 : 0x795000),
            limit: BoxRGBA(hex: 밝은글자 ? 0xFF9189 : 0xAC1825),
            symbol: BoxRGBA(hex: 밝은글자 ? 0xFFD08A : 0x764100),
            accent: BoxRGBA(hex: 밝은글자 ? 0xB9AFFF : 0x5140C8),
            barTrack: BoxRGBA(hex: 밝은글자 ? 0x40506A : 0xD0D5EB),
            // 마크는 원래 색과 투명도를 유지한다. 대체 글자 타일도
            // 밝기를 따라가지 않고 #405164로 고정해 흰 글자가 읽히게 둔다.
            markTile: BoxRGBA(hex: 0x405164),
            fillAlpha: BackgroundMath.fillAlpha(transparency: T),
            borderAlpha: BackgroundMath.borderAlpha(transparency: T),
            shadowAlpha: BackgroundMath.shadowAlpha(transparency: T),
            rimOpacity: BackgroundMath.rimOpacity(transparency: T, brightness: B)
        )
    }

    /// 지금 쓰는 색. 조절 창에서 바꾸면 여기만 갈아 끼운다.
    public static var current: BoxPalette = .make(.default)

    /// 값의 심각도에 따른 글자 색.
    public func ink(for severity: UsageSeverity) -> BoxRGBA {
        switch severity {
        case .normal: return ink
        case .warn: return warn
        case .limit: return limit
        }
    }
}
