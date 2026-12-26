import CoreGraphics
import Foundation

/// 상세를 어디에 놓을지.
public enum DetailPlacement: Sendable, Equatable {
    case below(CGPoint)
    case above(CGPoint)
    /// 위아래가 좁아 좌우 중 들어가는 쪽에 6 띄웠다.
    case side(CGPoint)
    /// 어느 쪽도 안 들어간다. 넓은 쪽 높이에 맞추고 본문만 스크롤한다.
    case scroll(CGPoint, height: CGFloat)

    public var topLeft: CGPoint {
        switch self {
        case .below(let p), .above(let p), .side(let p): return p
        case .scroll(let p, _): return p
        }
    }

    /// 본문을 스크롤해야 하면 그 높이.
    public var scrollHeight: CGFloat? {
        if case .scroll(_, let h) = self { return h }
        return nil
    }
}

/// 창 자리 계산. 모두 **좌상단 원점, 아래가 양수**인 좌표로 센다.
/// AppKit에 기대지 않아 그대로 단위 시험한다.
public enum BoxGeometry {
    /// 칸 하나의 폭. 마크 26, 간격 3, 값 최대 39가 들어간다.
    public static let slotWidth: CGFloat = 68
    /// 좌우 여백 합(4 + 4).
    public static let sidePadding: CGFloat = 8
    /// 한 줄 높이.
    public static let rowHeight: CGFloat = 38
    /// 모두 껐을 때 «AI 켜기» 박스 크기.
    public static let emptyWidth: CGFloat = 88
    /// 상세 최소 폭과 그 안의 이름 열 폭.
    public static let minDetailWidth: CGFloat = 292
    public static let detailNameColumn: CGFloat = 72
    /// 평소 박스와 상세 사이 간격.
    public static let gap: CGFloat = 6
    /// 첫 위치의 가장자리 여백.
    public static let startInset: CGFloat = 24

    // MARK: - 평소 박스 크기

    /// 한 줄에 n칸일 때 폭: 8 + 68 × n.
    public static func rowWidth(slots: Int) -> CGFloat {
        sidePadding + slotWidth * CGFloat(max(0, slots))
    }

    /// 켠 개수와 작업 영역 폭에 맞춘 박스 크기.
    /// 작업 영역 폭을 넘을 때만 한 줄에 들어가는 최대 칸 수로 끊고 다음 줄로 넘긴다.
    public static func compactLayout(count: Int, workAreaWidth: CGFloat) -> (size: CGSize, perRow: Int, rows: Int) {
        guard count > 0 else {
            return (CGSize(width: emptyWidth, height: rowHeight), 0, 1)
        }
        let full = rowWidth(slots: count)
        if full <= workAreaWidth {
            return (CGSize(width: full, height: rowHeight), count, 1)
        }
        let fits = Int((workAreaWidth - sidePadding) / slotWidth)
        let perRow = max(1, fits)
        let rows = Int(ceil(Double(count) / Double(perRow)))
        return (
            CGSize(width: rowWidth(slots: min(count, perRow)), height: rowHeight * CGFloat(rows)),
            perRow,
            rows
        )
    }

    // MARK: - 자리

    /// 박스 좌상단을 작업 영역 안에 가둔다.
    public static func clamp(topLeft: CGPoint, size: CGSize, workArea: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(topLeft.x, 0), max(0, workArea.width - size.width)),
            y: min(max(topLeft.y, 0), max(0, workArea.height - size.height))
        )
    }

    /// 첫 위치: 작업 영역 오른쪽 위에서 양축 24 안쪽.
    public static func defaultTopLeft(size: CGSize, workArea: CGSize) -> CGPoint {
        clamp(
            topLeft: CGPoint(x: workArea.width - startInset - size.width, y: startInset),
            size: size, workArea: workArea
        )
    }

    /// 크기가 변할 때 **가까운 좌우 가장자리까지의 거리와 위쪽 위치를 보존**한다.
    /// 거리가 같으면 왼쪽을 기준으로 한다.
    public static func preservedTopLeft(
        oldTopLeft: CGPoint, oldSize: CGSize,
        newSize: CGSize, workArea: CGSize
    ) -> CGPoint {
        let leftGap = oldTopLeft.x
        let rightGap = workArea.width - (oldTopLeft.x + oldSize.width)
        let x = (leftGap <= rightGap) ? leftGap : workArea.width - rightGap - newSize.width
        return clamp(topLeft: CGPoint(x: x, y: oldTopLeft.y), size: newSize, workArea: workArea)
    }

    // MARK: - 상세

    /// 상세 높이: 49 + 41 × n + 26 × 5시간 줄 수 + 22 × 안내 줄 수.
    public static func detailHeight(for model: BoxModel) -> CGFloat {
        let n = model.rows.count
        let fiveHourRows = model.rows.filter { $0.fiveHour != nil }.count
        let noteRows = model.rows.filter { $0.issue != nil }.count
        return 49 + 41 * CGFloat(n) + 26 * CGFloat(fiveHourRows) + 22 * CGFloat(noteRows)
    }

    /// 상세 폭. 최소 292이고, 이름 열이 72를 넘으면 넘은 만큼 전체 폭에 더한다.
    public static func detailWidth(longestNameWidth: CGFloat) -> CGFloat {
        minDetailWidth + max(0, longestNameWidth - detailNameColumn)
    }

    /// 상세 자리. 아래 → 위 → 좌우 → 스크롤 차례로 본다.
    public static func detailPlacement(
        compactTopLeft: CGPoint, compactSize: CGSize,
        detailSize: CGSize, workArea: CGSize
    ) -> DetailPlacement {
        let left = min(max(compactTopLeft.x, 0), max(0, workArea.width - detailSize.width))

        let below = compactTopLeft.y + compactSize.height + gap
        if below + detailSize.height <= workArea.height {
            return .below(CGPoint(x: left, y: below))
        }
        let above = compactTopLeft.y - gap - detailSize.height
        if above >= 0 {
            return .above(CGPoint(x: left, y: above))
        }

        // 위아래 모두 좁다. 좌우 중 들어가는 쪽에 6 띄우고 세로를 화면 안으로 제한한다.
        let y = min(max(compactTopLeft.y, 0), max(0, workArea.height - detailSize.height))
        let rightX = compactTopLeft.x + compactSize.width + gap
        if rightX + detailSize.width <= workArea.width {
            return .side(CGPoint(x: rightX, y: y))
        }
        let leftX = compactTopLeft.x - gap - detailSize.width
        if leftX >= 0 {
            return .side(CGPoint(x: leftX, y: y))
        }

        // 어느 쪽도 안 된다. 박스 위아래 중 넓은 쪽 높이에 맞춘다.
        let roomBelow = workArea.height - (compactTopLeft.y + compactSize.height + gap)
        let roomAbove = compactTopLeft.y - gap
        if roomBelow >= roomAbove {
            return .scroll(CGPoint(x: left, y: below), height: max(0, roomBelow))
        }
        return .scroll(CGPoint(x: left, y: 0), height: max(0, roomAbove))
    }

    // MARK: - 작업별 비중을 켠 상세

    /// 박스 안의 점에서 가장 가까운 칸. 좌우 여백은 끝 칸에 넣는다.
    public static func slotIndex(at point: CGPoint, count: Int, perRow: Int) -> Int? {
        guard count > 0, perRow > 0 else { return nil }
        let column = min(max(0, Int((point.x - sidePadding / 2) / slotWidth)), perRow - 1)
        let row = max(0, Int(point.y / rowHeight))
        return min(row * perRow + column, count - 1)
    }

    /// 박스 왼쪽 끝에서 잰 칸의 가운데.
    public static func slotCenterX(_ index: Int, perRow: Int) -> CGFloat {
        sidePadding / 2 + slotWidth * (CGFloat(index % max(1, perRow)) + 0.5)
    }

    public struct TaskDetailPlacement: Sendable, Equatable {
        public var topLeft: CGPoint
        /// 박스 위로 뒤집었나.
        public var isAbove: Bool
        /// 양쪽 높이가 모자라 1위만 남겨야 하나.
        public var leadOnly: Bool
        /// 1위만 남겨도 넘치면 걸 높이 제한.
        public var limit: CGFloat?
    }

    /// 박스 가운데에 맞춰 아래, 부족하면 위에 놓는다. 둘 다 모자라면 넓은 쪽에 줄인 것을 놓는다.
    public static func taskDetailPlacement(
        compactTopLeft: CGPoint, compactSize: CGSize,
        width: CGFloat, fullHeight: CGFloat, leadOnlyHeight: CGFloat, workArea: CGSize
    ) -> TaskDetailPlacement {
        let roomBelow = workArea.height - (compactTopLeft.y + compactSize.height + gap)
        let roomAbove = compactTopLeft.y - gap
        let fits = fullHeight <= max(roomBelow, roomAbove)
        let isAbove = fullHeight > roomBelow && (fits || roomAbove > roomBelow)
        let room = max(0, isAbove ? roomAbove : roomBelow)
        let wanted = fits ? fullHeight : leadOnlyHeight
        let height = min(wanted, room)
        let centered = compactTopLeft.x + (compactSize.width - width) / 2
        return TaskDetailPlacement(
            topLeft: CGPoint(
                x: min(max(centered, 0), max(0, workArea.width - width)),
                y: isAbove ? compactTopLeft.y - gap - height : compactTopLeft.y + compactSize.height + gap
            ),
            isAbove: isAbove, leadOnly: !fits, limit: height < wanted ? height : nil
        )
    }
}
