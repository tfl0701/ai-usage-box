import SwiftUI
import UsageBoxCore

/// 상세(최소 폭 292)의 치수.
public enum BoxMetrics {
    public static let width: CGFloat = 292
    public static let horizontalPadding: CGFloat = 16
    public static let contentWidth: CGFloat = 260
    public static let cornerRadius: CGFloat = 18

    public static let headerHeight: CGFloat = 40      // 아래 선 1 포함
    public static let headerRule: CGFloat = 1

    public static let rowPadding: CGFloat = 4
    public static let weeklyLineHeight: CGFloat = 32
    public static let fiveHourLineHeight: CGFloat = 26
    public static let noteHeight: CGFloat = 22
    public static let rowSeparator: CGFloat = 1
    public static let bottomPadding: CGFloat = 10

    public static let nameWidth: CGFloat = 72
    public static let midWidth: CGFloat = 119
    public static let valueWidth: CGFloat = 69

    public static let fiveHourBarWidth: CGFloat = 2
    public static let fiveHourBarHeight: CGFloat = 20
    public static let fiveHourTextInset: CGFloat = 8

    /// 그림자가 잘리지 않게 창을 박스보다 이만큼 키운다.
    public static let shadowMargin: CGFloat = 24

    /// 줄 수에 맞춘 상세 높이.
    public static func height(for model: BoxModel) -> CGFloat {
        BoxGeometry.detailHeight(for: model)
    }

    /// 이름 열에 쓰는 글꼴. 폭을 재는 데도 같은 것을 쓴다.
    static let nameUIFont = NSFont.systemFont(ofSize: 16, weight: .semibold)

    /// 이름 열에 들어갈 가장 긴 이름의 실측 폭.
    public static func longestNameWidth(for model: BoxModel) -> CGFloat {
        model.rows.reduce(0) { most, row in
            let w = (row.item.shortName as NSString)
                .size(withAttributes: [.font: nameUIFont]).width
            return max(most, w.rounded(.up))
        }
    }

    /// 상세 폭. 최소 292이고, 긴 이름이 있으면 이름 열이 늘어난 만큼 넓어진다.
    public static func width(for model: BoxModel) -> CGFloat {
        BoxGeometry.detailWidth(longestNameWidth: longestNameWidth(for: model))
    }

    /// 늘어난 이름 열의 폭.
    public static func nameWidth(for model: BoxModel) -> CGFloat {
        max(nameWidth, longestNameWidth(for: model))
    }

    public static func panelSize(for model: BoxModel) -> CGSize {
        CGSize(width: width(for: model) + shadowMargin * 2,
               height: height(for: model) + shadowMargin * 2)
    }
}

/// 상세의 색. 값은 모두 **BoxPalette 한곳**에서 받는다.
/// 배경 투명도·밝기를 바꾸면 거기서 만든 새 색이 여기까지 따라온다.
public enum BoxColor {
    /// 지금 쓰는 색 한 벌.
    static var palette: BoxPalette { BoxPalette.current }

    /// 상세는 작은 문구를 읽도록 불투명한 한 면으로 채운다.
    public static var background: Color { Color(palette.detailBackground) }
    public static var innerBorder: Color { Color(palette.detailBorder) }
    public static var shadowNear: Color { Color(BoxPalette.shadowColor.withAlpha(0.15)) }
    public static var shadowFar: Color { Color(BoxPalette.shadowColor.withAlpha(0.20)) }
    public static var headerRule: Color { Color(palette.headerRule) }
    public static var rowSeparator: Color { Color(palette.rowSeparator) }

    public static var ink: Color { Color(palette.ink) }
    public static var quiet: Color { Color(palette.quiet) }
    public static var resetTime: Color { Color(palette.resetTime) }
    public static var fiveHourBar: Color { Color(palette.fiveHourBar) }

    public static var warn: Color { Color(palette.warn) }
    public static var limit: Color { Color(palette.limit) }
    public static var mutedInk: Color { Color(palette.mutedInk) }
    public static var note: Color { Color(palette.symbol) }
    static var accent: Color { Color(palette.accent) }
    static var barTrack: Color { Color(palette.barTrack) }
    static var markTile: Color { Color(palette.markTile) }

    public static func fill(for severity: UsageSeverity) -> Color {
        Color(palette.ink(for: severity))
    }
}

public enum BoxFont {
    public static let name = Font.system(size: 16, weight: .semibold)
    public static let header = Font.system(size: 13, weight: .semibold)
    public static let fiveHourLabel = Font.system(size: 13, weight: .semibold)
    public static let resetTime = Font.system(size: 14, weight: .medium).monospacedDigit()
    public static let note = Font.system(size: 13, weight: .medium).monospacedDigit()
    public static let value = Font.system(size: 21, weight: .bold).monospacedDigit()
    public static let valueFull = Font.system(size: 18, weight: .bold).monospacedDigit()
    public static let percentSign = Font.system(size: 14, weight: .semibold)
}

/// 마우스를 올렸을 때와 끌 때의 기준.
public enum HoverTiming {
    /// 누른 버튼 없이 이만큼 머물면 상세를 띄운다.
    public static let dwell: TimeInterval = 0.350
    /// 투명도 전환.
    public static let fade: TimeInterval = 0.090
    /// 끌기로 보는 최소 이동 거리.
    public static let dragThreshold: CGFloat = 3
}

/// 작업별 비중을 켠 상세의 치수. 폭과 모서리, 줄 높이는 BoxMetrics와 같다.
enum TaskMetrics {
    static let topPadding: CGFloat = 15
    static let markSize: CGFloat = 23
    static let markOutset: CGFloat = 2     // 그림의 빈 테두리만큼 왼쪽으로 내민다
    static let markGap: CGFloat = 6
    static let basisTop: CGFloat = 3
    static let basisHeight: CGFloat = 20
    static let basisBottom: CGFloat = 7
    static let lineHeight: CGFloat = 25
    static let nameLineHeight: CGFloat = 19
    static let nameGap: CGFloat = 7
    static let barWidth: CGFloat = 58
    static let barHeight: CGFloat = 6
    static let percentWidth: CGFloat = 43
    static let noticePadding: CGFloat = 6
    static let sectionGap: CGFloat = 12
    static let headerHeight: CGFloat = 32  // 위 선 1 포함
    static let groupPadding: CGFloat = 1
    static let bottomPadding: CGFloat = 8
    static let tipSide: CGFloat = 10
}

extension Color {
    /// 팔레트의 색을 SwiftUI 색으로.
    init(_ c: BoxRGBA) {
        self.init(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }

    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}
