import SwiftUI
import UsageBoxCore

/// 마우스를 올렸을 때 뜨는 상세(292 폭). 값(BoxModel)만 받는다.
/// - 머리 오른쪽은 늘 «초기화 시각», 손잡이 없음
/// - 이름은 한글 표기
/// - 가운데 열은 처음부터 초기화 시각(눈금과 전환 없음)
/// - 주간과 5시간을 각자 원래 값으로, 5시간 줄에도 이름이 있어 밑줄 대신 «! 86%»
public struct DetailBoxView: View {
    public let model: BoxModel
    /// 화면이 좁아 다 못 넣을 때의 높이 제한. nil이면 제한 없음.
    public let maxHeight: CGFloat?
    /// 제한이 걸렸을 때 위로 밀어 올린 양(pt). 0이면 맨 위.
    public let scrollOffset: CGFloat
    /// 다시 그리기 번호. SwiftUI는 받은 값이 모두 같으면 다시 그리지 않을 수 있다.
    /// 모델에 없는 것(시간대, 배경색)이 바뀌면 이 번호를 올려 처음부터 다시 그리게 한다.
    public let drawing: Int
    /// 가리킨 AI의 작업별 비중. nil이면 한도만 보인다.
    let panel: TaskPanel?

    init(model: BoxModel, panel: TaskPanel? = nil, maxHeight: CGFloat? = nil,
         scrollOffset: CGFloat = 0, drawing: Int = 0) {
        self.drawing = drawing
        self.panel = panel
        self.model = model
        self.maxHeight = maxHeight
        self.scrollOffset = scrollOffset
    }

    /// 제한이 걸렸을 때 밀어 올릴 수 있는 최대량.
    static func scrollRange(model: BoxModel, panel: TaskPanel? = nil, maxHeight: CGFloat?) -> CGFloat {
        guard let maxHeight else { return 0 }
        return max(0, height(model: model, panel: panel) - maxHeight)
    }

    static func height(model: BoxModel, panel: TaskPanel?) -> CGFloat {
        panel?.height(for: model) ?? BoxMetrics.height(for: model)
    }

    /// 그림자 여백을 더한 창 크기.
    static func panelSize(model: BoxModel, panel: TaskPanel?) -> CGSize {
        CGSize(width: BoxMetrics.width(for: model) + BoxMetrics.shadowMargin * 2,
               height: height(model: model, panel: panel) + BoxMetrics.shadowMargin * 2)
    }

    /// 높이 제한이 걸리면 본문만 밀어 올려 보여 준다. 아니면 전처럼 제 높이로 둔다.
    ///
    /// 상세 창은 마우스를 받지 않으므로(초점을 뺏지 않으려고) SwiftUI의 ScrollView는
    /// 스스로 구를 수 없다. 그래서 박스 위에서 받은 휠 입력만큼 여기서 밀어 올린다.
    @ViewBuilder
    private var sized: some View {
        let full = Self.height(model: model, panel: panel)
        if let maxHeight, maxHeight < full {
            content
                .frame(width: BoxMetrics.width(for: model), height: full, alignment: .top)
                .offset(y: -min(max(0, scrollOffset), full - maxHeight))
                .frame(width: BoxMetrics.width(for: model), height: max(0, maxHeight), alignment: .top)
                .clipped()
        } else {
            content
                .frame(width: BoxMetrics.width(for: model), height: full, alignment: .top)
        }
    }

    /// 좌우 여백을 뺀 내용 폭. 이름이 길면 상세가 넓어지므로 함께 늘어난다.
    private var contentWidth: CGFloat {
        BoxMetrics.width(for: model) - BoxMetrics.horizontalPadding * 2
    }

    private var content: some View {
        VStack(spacing: 0) {
            if let panel {
                TaskShareView(panel: panel, width: contentWidth)
                taskHeader
            } else {
                header
            }
            ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                if index > 0, panel == nil {
                    Rectangle()
                        .fill(BoxColor.rowSeparator)
                        .frame(width: contentWidth, height: BoxMetrics.rowSeparator)
                }
                rowView(row)
            }
        }
        .padding(.horizontal, BoxMetrics.horizontalPadding)
        .padding(.bottom, panel == nil ? BoxMetrics.bottomPadding : TaskMetrics.bottomPadding)
    }

    public var body: some View {
        sized
        .background(RoundedRectangle(cornerRadius: BoxMetrics.cornerRadius).fill(BoxColor.background))
        .overlay(
            RoundedRectangle(cornerRadius: BoxMetrics.cornerRadius)
                .strokeBorder(BoxColor.innerBorder, lineWidth: 1)
        )
        .overlay(alignment: panel?.tip?.isAtBottom == true ? .bottomLeading : .topLeading) {
            if let tip = panel?.tip { TaskTip(tip: tip) }
        }
        .compositingGroup()
        .shadow(color: BoxColor.shadowFar, radius: 10, x: 0, y: 8)
        .shadow(color: BoxColor.shadowNear, radius: 2.5, x: 0, y: 2)
        .padding(BoxMetrics.shadowMargin)
        .fixedSize()
        .id(drawing)
    }

    // MARK: - 머리

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("주간 사용량")
                Spacer(minLength: 0)
                Text("초기화 시각")
            }
            .font(BoxFont.header)
            .foregroundStyle(BoxColor.quiet)
            .frame(width: contentWidth, height: BoxMetrics.headerHeight - BoxMetrics.headerRule)

            Rectangle()
                .fill(BoxColor.headerRule)
                .frame(width: contentWidth, height: BoxMetrics.headerRule)
        }
        .frame(width: contentWidth, height: BoxMetrics.headerHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("주간 사용량, 초기화 시각")
    }

    /// 작업별 비중 아래에 놓는 한도의 머리. 앞의 수와 뜻이 달라 «한도 사용률»이라고 적는다.
    private var taskHeader: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(BoxColor.headerRule)
                .frame(width: contentWidth, height: BoxMetrics.headerRule)
            HStack(spacing: 0) {
                Text("주간").frame(width: BoxMetrics.nameWidth(for: model), alignment: .leading)
                Text("초기화 시각").frame(width: BoxMetrics.midWidth, alignment: .leading)
                Text("한도 사용률").fixedSize().frame(width: BoxMetrics.valueWidth, alignment: .trailing)
            }
            .font(BoxFont.header)
            .foregroundStyle(BoxColor.quiet)
            .frame(width: contentWidth, height: TaskMetrics.headerHeight - BoxMetrics.headerRule)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("주간, 초기화 시각, 한도 사용률")
    }

    // MARK: - 회사 한 묶음

    private func rowView(_ row: ItemRow) -> some View {
        VStack(spacing: 0) {
            limitLine(row: row, reading: row.weekly, window: .weekly)
            if let five = row.fiveHour {
                limitLine(row: row, reading: five, window: .fiveHour)
            }
            if let issue = row.issue {
                let text = UsageText.note(issue: issue, lastSuccessAt: row.lastSuccessAt, hasValue: !row.hasNoValue)
                Text(text)
                    .font(BoxFont.note)
                    .foregroundStyle(BoxColor.note)
                    .frame(width: contentWidth, height: BoxMetrics.noteHeight, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(text)
            }
        }
        .padding(.vertical, panel == nil ? BoxMetrics.rowPadding : TaskMetrics.groupPadding)
    }

    // MARK: - 한 줄

    private func limitLine(row: ItemRow, reading: LimitReading?, window: LimitWindow) -> some View {
        let muted = row.issue != nil
        let height = window == .weekly ? BoxMetrics.weeklyLineHeight : BoxMetrics.fiveHourLineHeight

        return HStack(spacing: 0) {
            nameCell(row: row, window: window, muted: muted)
            midCell(row: row, reading: reading)
            valueCell(reading: reading, muted: muted)
        }
        .frame(width: contentWidth, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(row: row, reading: reading, window: window))
    }

    private func nameCell(row: ItemRow, window: LimitWindow, muted: Bool) -> some View {
        Group {
            if window == .weekly {
                Text(row.item.shortName)
                    .font(BoxFont.name)
                    .foregroundStyle(muted ? BoxColor.mutedInk : BoxColor.ink)
            } else {
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(BoxColor.fiveHourBar)
                        .frame(width: BoxMetrics.fiveHourBarWidth, height: BoxMetrics.fiveHourBarHeight)
                    Text("5시간")
                        .font(BoxFont.fiveHourLabel)
                        .foregroundStyle(BoxColor.quiet)
                        .padding(.leading, BoxMetrics.fiveHourTextInset)
                }
            }
        }
        .frame(width: BoxMetrics.nameWidth(for: model), alignment: .leading)
    }

    /// 가운데 열은 처음부터 초기화 시각이다. 모르면 «시각 미확인».
    /// 저장값이 없으면 첫 조회 중에는 «조회 중», 아니면 비운다.
    private func midCell(row: ItemRow, reading: LimitReading?) -> some View {
        Group {
            if let reading {
                Text(UsageText.resetTime(reading.resetsAt))
                    .font(BoxFont.resetTime)
                    .foregroundStyle(BoxColor.resetTime)
            } else {
                Text(row.isLoading ? "조회 중" : "")
                    .font(BoxFont.resetTime)
                    .foregroundStyle(BoxColor.quiet)
            }
        }
        .frame(width: BoxMetrics.midWidth, alignment: panel == nil ? .center : .leading)
    }

    private func valueCell(reading: LimitReading?, muted: Bool) -> some View {
        Group {
            if let reading {
                let p = UsageMath.displayPercent(reading.usedPercent)
                let severity = UsageSeverity.of(displayPercent: p)
                let color = muted ? BoxColor.mutedInk
                    : (severity.showsBang ? BoxColor.fill(for: severity) : BoxColor.ink)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(UsageText.valueText(displayPercent: p, muted: muted))
                        .font(p == 100 ? BoxFont.valueFull : BoxFont.value)
                    Text("%")
                        .font(BoxFont.percentSign)
                }
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize()
            } else {
                // 기록 없는 값은 «—».
                Text("—")
                    .font(BoxFont.value)
                    .foregroundStyle(muted ? BoxColor.mutedInk : BoxColor.ink)
            }
        }
        .frame(width: BoxMetrics.valueWidth, alignment: .trailing)
    }

    // MARK: - 화면 읽기

    private func accessibilityLabel(row: ItemRow, reading: LimitReading?, window: LimitWindow) -> String {
        let period = window == .weekly ? "주간" : "5시간"
        let name = row.item.shortName
        // 오류면 회사명 다음에 상태를 먼저 읽는다.
        let prefix = row.issue.map { "\(name), \($0.label)" } ?? name
        guard let reading else {
            return "\(prefix), \(period), \(row.isLoading ? "조회 중" : "값 없음")"
        }
        let p = UsageMath.displayPercent(reading.usedPercent)
        let reset = reading.resetsAt == nil ? "시각 미확인" : UsageText.resetTime(reading.resetsAt)
        return "\(prefix), \(period), \(p)% 사용, 초기화 \(reset)"
    }
}
