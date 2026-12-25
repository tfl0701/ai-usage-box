import SwiftUI
import UsageBoxCore

/// «배경 조절» 창의 본문. 모델만 받는다(그림 저장에서도 그대로 쓴다).
struct BackgroundView: View {
    @ObservedObject var model: BackgroundModel
    /// «완료»를 눌렀을 때. 그림 저장에서는 비워 둔다.
    var onDone: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            title
            Divider().overlay(BackgroundColor.rule)

            VStack(alignment: .leading, spacing: BackgroundMetrics.itemGap) {
                item(
                    name: "투명도",
                    readout: model.transparencyReadout,
                    left: "불투명",
                    right: "거의 투명",
                    // 잠겨도 손잡이는 저장한 자리에 둔다.
                    value: Double(model.settings.transparency),
                    range: BackgroundSettings.transparencyRange,
                    locked: model.reduceTransparency,
                    set: { model.setTransparency(Int($0.rounded())) }
                )
                item(
                    name: "밝기",
                    readout: model.brightnessReadout,
                    left: "어둡게",
                    right: "밝게",
                    value: Double(model.settings.brightness),
                    range: BackgroundSettings.brightnessRange,
                    locked: false,
                    set: { model.setBrightness(Int($0.rounded())) }
                )
                Text(model.hint)
                    .font(.system(size: BackgroundMetrics.hintFontSize))
                    .foregroundStyle(BackgroundColor.hint)
                    .lineSpacing(BackgroundMetrics.hintLineHeight - BackgroundMetrics.hintFontSize)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: BackgroundMetrics.sliderWidth, alignment: .leading)
            }
            .padding(.horizontal, BackgroundMetrics.bodySidePadding)
            .padding(.vertical, BackgroundMetrics.bodyVerticalPadding)

            Divider().overlay(BackgroundColor.rule)
            buttons
        }
        .frame(width: BackgroundMetrics.width)
        .background(BackgroundColor.surface)
        .font(.system(size: BackgroundMetrics.bodyFontSize))
        .foregroundStyle(BackgroundColor.ink)
    }

    private var title: some View {
        Text("배경 조절")
            .font(.system(size: BackgroundMetrics.titleFontSize, weight: .bold))
            .foregroundStyle(BackgroundColor.ink)
            .frame(width: BackgroundMetrics.width, height: BackgroundMetrics.titleHeight)
    }

    /// 한 줄: 항목명·백분율 + 슬라이더 + 양 끝 설명.
    private func item(
        name: String, readout: String, left: String, right: String,
        value: Double, range: ClosedRange<Int>, locked: Bool,
        set: @escaping (Double) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).fontWeight(.semibold)
                Spacer()
                Text(readout)
                    .fontWeight(.semibold)
                    .foregroundStyle(BackgroundColor.value)
                    .monospacedDigit()
            }
            .frame(width: BackgroundMetrics.sliderWidth)

            StepSlider(
                value: value,
                range: range,
                step: BackgroundSettings.step,
                locked: locked,
                label: name,
                readout: readout,
                set: set
            )
            .frame(width: BackgroundMetrics.sliderWidth, height: BackgroundMetrics.sliderHeight)

            HStack {
                Text(left)
                Spacer()
                Text(right)
            }
            .font(.system(size: BackgroundMetrics.captionFontSize))
            .foregroundStyle(BackgroundColor.caption)
            .frame(width: BackgroundMetrics.sliderWidth)
        }
        // 드래그 중에도 애니메이션 없이 바로 반영한다.
        .animation(nil, value: value)
    }

    private var buttons: some View {
        HStack {
            Button("기본값으로") { model.restoreDefaults() }
                .buttonStyle(BackgroundButtonStyle(filled: false))
            Spacer()
            Button("완료") { onDone?() }
                .buttonStyle(BackgroundButtonStyle(filled: true))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, BackgroundMetrics.buttonRowSidePadding)
        .padding(.vertical, BackgroundMetrics.buttonRowVerticalPadding)
    }
}

struct BackgroundButtonStyle: ButtonStyle {
    var filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: BackgroundMetrics.bodyFontSize, weight: filled ? .semibold : .regular))
            .foregroundStyle(filled ? Color.white : BackgroundColor.ink)
            .padding(.horizontal, 14)
            .frame(height: BackgroundMetrics.buttonHeight)
            .background(
                RoundedRectangle(cornerRadius: BackgroundMetrics.buttonRadius)
                    .fill(filled ? BackgroundColor.primary : Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: BackgroundMetrics.buttonRadius)
                    .stroke(filled ? Color.clear : BackgroundColor.rule, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// 눈금 없는 시스템 슬라이더. 채워진 막대로 보이면서
/// 화살표 한 번에 한 단계(5%p)씩 움직인다.
struct StepSlider: NSViewRepresentable {
    var value: Double
    var range: ClosedRange<Int>
    var step: Int
    var locked: Bool
    var label: String
    var readout: String
    var set: (Double) -> Void

    func makeNSView(context: Context) -> NSSlider {
        let slider = ArrowStepSlider()
        slider.target = context.coordinator
        slider.action = #selector(Coordinator.changed(_:))
        slider.isContinuous = true
        slider.numberOfTickMarks = 0
        slider.sliderType = .linear
        slider.controlSize = .regular
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.set = set
        context.coordinator.step = Double(step)
        (slider as? ArrowStepSlider)?.step = Double(step)
        slider.minValue = Double(range.lowerBound)
        slider.maxValue = Double(range.upperBound)
        slider.isEnabled = !locked
        if slider.doubleValue != value { slider.doubleValue = value }
        slider.setAccessibilityLabel(label)
        slider.setAccessibilityValueDescription(readout)
    }

    func makeCoordinator() -> Coordinator { Coordinator(set: set, step: Double(step)) }

    final class Coordinator: NSObject {
        var set: (Double) -> Void
        var step: Double

        init(set: @escaping (Double) -> Void, step: Double) {
            self.set = set
            self.step = step
        }

        /// 끄는 동안에도 손잡이를 **단계 위에** 올려 놓는다.
        /// 전에는 손잡이만 아무 데나 서고 숫자는 반올림돼, 둘이 어긋나 보였다.
        @objc func changed(_ sender: NSSlider) {
            let snapped = (sender.doubleValue / step).rounded() * step
            let clamped = min(max(snapped, sender.minValue), sender.maxValue)
            if sender.doubleValue != clamped { sender.doubleValue = clamped }
            set(clamped)
        }
    }
}

/// 화살표 키를 한 단계로 받는 슬라이더.
final class ArrowStepSlider: NSSlider {
    var step: Double = 5

    override func keyDown(with event: NSEvent) {
        let move: Double
        switch event.keyCode {
        case 123, 125: move = -step     // ←, ↓
        case 124, 126: move = step      // →, ↑
        default:
            super.keyDown(with: event)
            return
        }
        let next = min(max(doubleValue + move, minValue), maxValue)
        guard next != doubleValue else { return }
        doubleValue = next
        sendAction(action, to: target)
    }
}
