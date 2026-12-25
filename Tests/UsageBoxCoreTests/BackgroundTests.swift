import TestSupport
import XCTest
@testable import UsageBoxCore

/// 배경 조절의 셈. 기준이 되는 수치를 그대로 못 박는다.
final class BackgroundMathTests: XCTestCase {

    func test채우기불투명도는1에서투명도를뺀값이다() {
        XCTAssertEqual(BackgroundMath.fillAlpha(transparency: 0), 1, accuracy: 1e-9)
        XCTAssertEqual(BackgroundMath.fillAlpha(transparency: 50), 0.5, accuracy: 1e-9)
        XCTAssertEqual(BackgroundMath.fillAlpha(transparency: 80), 0.2, accuracy: 1e-9)
        XCTAssertEqual(BackgroundMath.fillAlpha(transparency: 95), 0.05, accuracy: 1e-9)
    }

    func test배경색의세기준점() {
        XCTAssertEqual(BackgroundMath.background(brightness: 0).hex, 0x000000)
        XCTAssertEqual(BackgroundMath.background(brightness: 20).hex, 0x172331)
        XCTAssertEqual(BackgroundMath.background(brightness: 100).hex, 0xFFFFFF)
    }

    func test중간값50에서C는6E767E다() {
        // #172331과 #FFFFFF 사이의 3/8 자리.
        XCTAssertEqual(BackgroundMath.background(brightness: 50).hex, 0x6E767E)
    }

    func test기준점사이를채널별로선형보간한다() {
        // 0~20 구간의 한가운데. 0x17/2 = 11.5 → 반올림해 12.
        let c = BackgroundMath.background(brightness: 10)
        XCTAssertEqual(c.hex, 0x0C1219)
        // 20~100 구간은 밝기가 오를수록 단조 증가한다.
        var previous = BackgroundMath.background(brightness: 20).bytes.r
        for b in stride(from: 25, through: 100, by: 5) {
            let r = BackgroundMath.background(brightness: b).bytes.r
            XCTAssertGreaterThan(r, previous, "밝기 \(b)")
            previous = r
        }
    }

    func test기본값80과85의바탕() {
        let p = BoxPalette.make(.default)
        XCTAssertEqual(p.fillAlpha, 0.2, accuracy: 1e-9)
        // 선은 A² = 4%, 그림자는 0.25 × A² = 1%.
        XCTAssertEqual(p.borderAlpha, 0.04, accuracy: 1e-9)
        XCTAssertEqual(p.shadowAlpha, 0.01, accuracy: 1e-9)
    }

    func test투명도95에서선과그림자() {
        let p = BoxPalette.make(BackgroundSettings(transparency: 95, brightness: 85))
        XCTAssertEqual(p.borderAlpha, 0.0025, accuracy: 1e-9)
        XCTAssertEqual(p.shadowAlpha, 0.000625, accuracy: 1e-9)
    }

    func test윤곽불투명도는중간회색과높은투명도에서남는다() {
        // 밝기 50은 중간 회색이라 투명도 0에서도 윤곽을 남긴다.
        XCTAssertEqual(BackgroundMath.rimOpacity(transparency: 0, brightness: 50), 0.95, accuracy: 1e-9)
        // 밝기 100·투명도 0이면 윤곽이 없다.
        XCTAssertEqual(BackgroundMath.rimOpacity(transparency: 0, brightness: 100), 0, accuracy: 1e-9)
        // 투명도 65부터는 고정된다(더 번지지 않게).
        XCTAssertEqual(BackgroundMath.rimOpacity(transparency: 65, brightness: 100), 0.95, accuracy: 1e-9)
        XCTAssertEqual(BackgroundMath.rimOpacity(transparency: 95, brightness: 100), 0.95, accuracy: 1e-9)
        // 기본값 80/85.
        XCTAssertEqual(BackgroundMath.rimOpacity(transparency: 80, brightness: 85), 0.95, accuracy: 1e-9)
    }

    func test밝기50까지는밝은글자55부터어두운글자() {
        XCTAssertTrue(BackgroundMath.usesLightInk(brightness: 0))
        XCTAssertTrue(BackgroundMath.usesLightInk(brightness: 50))
        XCTAssertFalse(BackgroundMath.usesLightInk(brightness: 55))
        XCTAssertFalse(BackgroundMath.usesLightInk(brightness: 100))
    }

    func test상세바탕은불투명하게한쪽으로몬다() {
        // 어두운 쪽: C와 #263442의 채널별 작은 값.
        let 어두움 = BackgroundMath.detailBackground(brightness: 50)
        XCTAssertEqual(어두움.hex, 0x263442, "C(#6E767E)보다 어두운 #263442가 채널마다 작다")
        XCTAssertEqual(BackgroundMath.detailBackground(brightness: 0).hex, 0x000000)
        // 밝은 쪽: C와 #E6EEF7의 큰 값.
        XCTAssertEqual(BackgroundMath.detailBackground(brightness: 100).hex, 0xFFFFFF)
        XCTAssertEqual(BackgroundMath.detailBackground(brightness: 55).hex, 0xE6EEF7)
        // 상세는 늘 불투명하다.
        XCTAssertEqual(BoxPalette.make(.default).detailBackground.alpha, 1)
    }

    func test투명도줄이기는실제투명도를0으로고정한다() {
        XCTAssertEqual(BackgroundMath.effectiveTransparency(saved: 80, reduceTransparency: true), 0)
        XCTAssertEqual(BackgroundMath.effectiveTransparency(saved: 80, reduceTransparency: false), 80)
        XCTAssertEqual(BackgroundMath.effectiveTransparency(saved: 0, reduceTransparency: true), 0)
    }

    func test투명도줄이기면바탕이불투명해지고저장값은그대로다() {
        let s = BackgroundSettings(transparency: 95, brightness: 85)
        let p = BoxPalette.make(s, reduceTransparency: true)
        XCTAssertEqual(p.fillAlpha, 1)
        XCTAssertEqual(p.borderAlpha, 1)
        XCTAssertEqual(s.transparency, 95, "저장값은 건드리지 않는다")
    }
}

/// 밝은 글자·어두운 글자 두 벌의 색이 뜻하지 않게 바뀌지 않는지.
final class BoxPaletteColorTests: XCTestCase {

    func test밝은글자쪽표() {
        let p = BoxPalette.make(BackgroundSettings(transparency: 0, brightness: 20))
        XCTAssertEqual(p.ink.hex, 0xF7FAFF)
        XCTAssertEqual(p.warn.hex, 0xFFC365)
        XCTAssertEqual(p.limit.hex, 0xFF9189)
        XCTAssertEqual(p.symbol.hex, 0xFFD08A)
        XCTAssertEqual(p.quiet.hex, 0xBAC9D9)
        XCTAssertEqual(p.resetTime.hex, 0xE1EBF6)
        XCTAssertEqual(p.mutedInk.hex, 0xC2CEDA)
        XCTAssertEqual(p.compactBorder.hex, 0x64758A)
        XCTAssertEqual(p.rim.hex, 0x07101F)
        XCTAssertEqual(p.detailBorder.hex, 0x536172)
        XCTAssertEqual(p.fiveHourBar.hex, 0x536172)
        XCTAssertEqual(p.rowSeparator.hex, 0x394757)
        XCTAssertEqual(p.headerRule.hex, 0x394757)
    }

    func test어두운글자쪽표() {
        let p = BoxPalette.make(BackgroundSettings(transparency: 0, brightness: 85))
        XCTAssertEqual(p.ink.hex, 0x172331)
        XCTAssertEqual(p.warn.hex, 0x795000)
        XCTAssertEqual(p.limit.hex, 0xAC1825)
        XCTAssertEqual(p.symbol.hex, 0x764100)
        XCTAssertEqual(p.quiet.hex, 0x41566B)
        XCTAssertEqual(p.resetTime.hex, 0x2C4058)
        XCTAssertEqual(p.mutedInk.hex, 0x46596D)
        XCTAssertEqual(p.compactBorder.hex, 0x68798C)
        XCTAssertEqual(p.rim.hex, 0xFFFFFF)
        XCTAssertEqual(p.detailBorder.hex, 0x8395A7)
        XCTAssertEqual(p.rowSeparator.hex, 0xC4CFD9)
    }

    func test투명도를움직여도글자색은뒤집히지않는다() {
        for t in stride(from: 0, through: 95, by: 5) {
            let p = BoxPalette.make(BackgroundSettings(transparency: t, brightness: 85))
            XCTAssertEqual(p.ink.hex, 0x172331, "투명도 \(t)")
        }
    }

    func test심각도에따른글자색() {
        let p = BoxPalette.make(.default)
        XCTAssertEqual(p.ink(for: .normal), p.ink)
        XCTAssertEqual(p.ink(for: .warn), p.warn)
        XCTAssertEqual(p.ink(for: .limit), p.limit)
    }
}

/// 저장값 검사.
final class BackgroundSettingsTests: XCTestCase {

    func test기본값은투명도80밝기85() {
        XCTAssertEqual(BackgroundSettings.default.transparency, 80)
        XCTAssertEqual(BackgroundSettings.default.brightness, 85)
    }

    func test범위와단계를본다() {
        XCTAssertTrue(BackgroundSettings.validTransparency(0), "저장한 0도 유효하다")
        XCTAssertTrue(BackgroundSettings.validTransparency(95))
        XCTAssertFalse(BackgroundSettings.validTransparency(100), "투명도는 95까지")
        XCTAssertFalse(BackgroundSettings.validTransparency(-5))
        XCTAssertFalse(BackgroundSettings.validTransparency(83), "5단계가 아니다")

        XCTAssertTrue(BackgroundSettings.validBrightness(0))
        XCTAssertTrue(BackgroundSettings.validBrightness(100))
        XCTAssertFalse(BackgroundSettings.validBrightness(105))
        XCTAssertFalse(BackgroundSettings.validBrightness(42))
    }

    func test잘못된항목만기본값으로바꾼다() {
        // 투명도만 틀렸다.
        let a = BackgroundSettings.sanitized(transparency: 83, brightness: 30)
        XCTAssertEqual(a.transparency, 80)
        XCTAssertEqual(a.brightness, 30, "맞는 항목은 그대로 둔다")
        // 밝기만 없다.
        let b = BackgroundSettings.sanitized(transparency: 0, brightness: nil)
        XCTAssertEqual(b.transparency, 0)
        XCTAssertEqual(b.brightness, 85)
        // 둘 다 없다(새 설치).
        XCTAssertEqual(BackgroundSettings.sanitized(transparency: nil, brightness: nil), .default)
    }
}

/// 저장·읽기. 쓰고 있는 앱의 설정을 건드리지 않게 따로 만든 설정에서만 한다.
final class BackgroundStoreTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = MemoryDefaults()
    }

    func test새설치는기본값이고저장하지않는다() {
        let store = BackgroundStore(defaults: defaults)
        XCTAssertEqual(store.load(), .default)
        XCTAssertNil(defaults.object(forKey: BackgroundStore.transparencyKey),
                     "읽기만으로 쓰지 않는다")
    }

    func test저장한값을그대로읽는다() {
        let store = BackgroundStore(defaults: defaults)
        store.save(BackgroundSettings(transparency: 0, brightness: 0))
        XCTAssertEqual(store.load(), BackgroundSettings(transparency: 0, brightness: 0))
        store.save(BackgroundSettings(transparency: 95, brightness: 100))
        XCTAssertEqual(store.load(), BackgroundSettings(transparency: 95, brightness: 100))
    }

    func test정수가아닌값은기본값으로() {
        let store = BackgroundStore(defaults: defaults)
        defaults.set(82.5, forKey: BackgroundStore.transparencyKey)
        defaults.set("밝게", forKey: BackgroundStore.brightnessKey)
        XCTAssertEqual(store.load(), .default)
    }

    func test참거짓은숫자로치지않는다() {
        let store = BackgroundStore(defaults: defaults)
        defaults.set(true, forKey: BackgroundStore.transparencyKey)
        XCTAssertEqual(store.load().transparency, 80)
    }

    func test숫자로적힌글은받는다() {
        let store = BackgroundStore(defaults: defaults)
        defaults.set("45", forKey: BackgroundStore.brightnessKey)
        XCTAssertEqual(store.load().brightness, 45)
    }

    func test범위밖한쪽만기본값이된다() {
        let store = BackgroundStore(defaults: defaults)
        defaults.set(100, forKey: BackgroundStore.transparencyKey)   // 투명도는 95까지
        defaults.set(5, forKey: BackgroundStore.brightnessKey)
        let got = store.load()
        XCTAssertEqual(got.transparency, 80)
        XCTAssertEqual(got.brightness, 5)
    }
}
