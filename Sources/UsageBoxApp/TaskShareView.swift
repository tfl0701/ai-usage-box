import SwiftUI
import UsageBoxCore

/// 상세 맨 위에 펼칠 AI 하나의 작업별 비중.
struct TaskPanel: Equatable {
    /// 상세에서 가리킨 칸으로 내민 모서리.
    struct Tip: Equatable {
        /// 상세 왼쪽 끝에서 잰 칸의 가운데.
        var x: CGFloat
        var isAtBottom: Bool
    }

    var item: UsageItem
    var state: TaskShareState
    /// 화면이 좁아 1위만 남긴다.
    var leadOnly = false
    var tip: Tip?
    /// 마크를 일부러 대체 글자로 그린다(그림 저장 전용).
    var forceFallbackMark = false

    var visibleRows: ArraySlice<TaskShareRow> { state.rows.prefix(leadOnly ? 1 : 4) }

    /// 줄 하나의 이름을 화면에 놓을 모습. 첫 이름만 두 줄까지 간다.
    func nameLines(_ index: Int, contentWidth: CGFloat) -> [String] {
        let name = state.rows[index].name
        guard index == 0 else { return [name] }
        let width = contentWidth - TaskMetrics.barWidth - TaskMetrics.percentWidth - TaskMetrics.nameGap
        return TaskNameLines.split(name, font: Self.nameFont(emphasized: state.emphasizesFirst), width: width)
    }

    static func nameFont(emphasized: Bool) -> NSFont {
        .monospacedDigitSystemFont(ofSize: emphasized ? 15 : 14, weight: emphasized ? .bold : .medium)
    }

    /// 비중 부분의 높이(한도 머리 앞까지).
    func shareHeight(contentWidth: CGFloat) -> CGFloat {
        let head = TaskMetrics.topPadding + TaskMetrics.markSize
            + TaskMetrics.basisTop + TaskMetrics.basisHeight + TaskMetrics.basisBottom
        let body = state.notice != nil
            ? TaskMetrics.basisHeight + TaskMetrics.noticePadding * 2
            : visibleRows.indices.reduce(0) { $0 + rowHeight($1, contentWidth: contentWidth) }
        return head + body + TaskMetrics.sectionGap
    }

    func rowHeight(_ index: Int, contentWidth: CGFloat) -> CGFloat {
        max(TaskMetrics.lineHeight,
            TaskMetrics.nameLineHeight * CGFloat(nameLines(index, contentWidth: contentWidth).count))
    }

    func height(for model: BoxModel) -> CGFloat {
        let limits = model.rows.reduce(CGFloat(0)) { sum, row in
            sum + TaskMetrics.groupPadding * 2 + BoxMetrics.weeklyLineHeight
                + (row.fiveHour == nil ? 0 : BoxMetrics.fiveHourLineHeight)
                + (row.issue == nil ? 0 : BoxMetrics.noteHeight)
        }
        return shareHeight(contentWidth: BoxMetrics.width(for: model) - BoxMetrics.horizontalPadding * 2)
            + TaskMetrics.headerHeight + limits + TaskMetrics.bottomPadding
    }
}

/// 이름을 두 줄로 나눈다. 높이를 재는 곳과 그리는 곳이 같은 결과를 쓰게 직접 나눈다.
enum TaskNameLines {
    static func split(_ name: String, font: NSFont, width: CGFloat) -> [String] {
        func fits(_ text: Substring) -> Bool {
            (String(text) as NSString).size(withAttributes: [.font: font]).width <= width
        }
        guard !fits(name[...]) else { return [name] }
        // 낱말 사이에서 끊는다. 첫 낱말부터 넘치면 글자 사이에서 끊는다.
        let spaces = name.indices.filter { name[$0] == " " }
        let cut = spaces.last { fits(name[..<$0]) }
            ?? name.indices.last { $0 > name.startIndex && fits(name[..<$0]) }
            ?? name.index(after: name.startIndex)
        return [String(name[..<cut]), name[cut...].trimmingCharacters(in: .whitespaces)]
    }
}

struct TaskShareView: View {
    let panel: TaskPanel
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            Text(TaskShareText.basis(panel.state.unit))
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(BoxColor.quiet)
                .frame(height: TaskMetrics.basisHeight)
                .padding(.top, TaskMetrics.basisTop)
                .padding(.bottom, TaskMetrics.basisBottom)
            if let notice = panel.state.notice {
                Text(notice)
                    .font(.system(size: 13))
                    .foregroundStyle(BoxColor.ink)
                    .frame(height: TaskMetrics.basisHeight)
                    .padding(.vertical, TaskMetrics.noticePadding)
            } else {
                ForEach(Array(panel.visibleRows.indices), id: \.self) { row($0) }
            }
        }
        .padding(.top, TaskMetrics.topPadding)
        .padding(.bottom, TaskMetrics.sectionGap)
        .frame(width: width, height: panel.shareHeight(contentWidth: width), alignment: .topLeading)
    }

    private var title: some View {
        HStack(spacing: 0) {
            mark
                .frame(width: TaskMetrics.markSize, height: TaskMetrics.markSize)
                .padding(.leading, -TaskMetrics.markOutset)
                .padding(.trailing, TaskMetrics.markGap)
                .accessibilityHidden(true)
            // 이름이 길면 이름만 줄인다. 무엇의 비중인지는 늘 보여야 한다.
            Text(panel.item.shortName).lineLimit(1).truncationMode(.tail)
            Text(TaskShareText.titleTail(for: panel.item, unit: panel.state.unit)).fixedSize()
        }
        .font(.system(size: 16, weight: .bold))
        .tracking(-0.4)
        .foregroundStyle(BoxColor.ink)
        .frame(height: TaskMetrics.markSize)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TaskShareText.title(for: panel.item, unit: panel.state.unit))
    }

    @ViewBuilder
    private var mark: some View {
        if !panel.forceFallbackMark, let icon = ProviderMark.appIcon(for: panel.item) {
            Image(nsImage: icon).resizable().interpolation(.high)
        } else {
            let scale = TaskMetrics.markSize / CompactMetrics.markSize
            Text(panel.item.letter)
                .font(.system(size: 14 * scale, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: CompactMetrics.fallbackSize * scale, height: CompactMetrics.fallbackSize * scale)
                .background(RoundedRectangle(cornerRadius: CompactMetrics.fallbackRadius * scale).fill(BoxColor.markTile))
        }
    }

    private func row(_ index: Int) -> some View {
        let row = panel.state.rows[index]
        let emphasized = index == 0 && panel.state.emphasizesFirst
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(panel.nameLines(index, contentWidth: width).enumerated()), id: \.offset) { line in
                    Text(line.element)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(height: TaskMetrics.nameLineHeight)
                }
            }
            .font(Font(TaskPanel.nameFont(emphasized: emphasized)))
            .foregroundStyle(emphasized ? BoxColor.accent : BoxColor.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, TaskMetrics.nameGap)
            bar(row.percent)
            Text("\(row.percent)%")
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(BoxColor.accent)
                .frame(width: TaskMetrics.percentWidth, alignment: .trailing)
        }
        .frame(width: width, height: panel.rowHeight(index, contentWidth: width))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name), \(row.percent)%")
    }

    private func bar(_ percent: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: TaskMetrics.barHeight / 2)
        return shape
            .fill(BoxColor.barTrack)
            .overlay(alignment: .leading) {
                shape.fill(BoxColor.accent).frame(width: TaskMetrics.barWidth * CGFloat(percent) / 100)
            }
            .clipShape(shape)
            .frame(width: TaskMetrics.barWidth, height: TaskMetrics.barHeight)
    }
}

/// 상세의 가장자리에서 가리킨 칸으로 내민 모서리. 45° 돌린 정사각형의 두 변에만 선을 긋는다.
struct TaskTip: View {
    let tip: TaskPanel.Tip

    var body: some View {
        let side = TaskMetrics.tipSide
        ZStack {
            Rectangle().fill(BoxColor.background)
            Path { path in
                path.move(to: CGPoint(x: 0.5, y: side))
                path.addLine(to: CGPoint(x: 0.5, y: 0.5))
                path.addLine(to: CGPoint(x: side, y: 0.5))
            }
            .stroke(BoxColor.innerBorder, lineWidth: 1)
        }
        .frame(width: side, height: side)
        .rotationEffect(.degrees(tip.isAtBottom ? 225 : 45))
        .offset(x: tip.x - side / 2, y: tip.isAtBottom ? side / 2 : -side / 2)
        .accessibilityHidden(true)
    }
}
