import AppKit
import SwiftUI
import UsageBoxCore

/// «다른 AI 추가» 창의 모양. 값과 검사는 AddAIModel·AddAIDraft가 한다.
struct AddAIView: View {
    @ObservedObject var model: AddAIModel
    @FocusState private var focus: ProbeField?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: AddAIMetrics.rowGap) {
                    nameRow
                    markRow
                    commandRow
                    commandNote
                    resultTable
                    meaningRow
                    resultArea
                }
                .padding(.horizontal, AddAIMetrics.bodyPaddingX)
                .padding(.vertical, AddAIMetrics.bodyPaddingY)
            }
            footer
        }
        .background(AddAIColor.background)
        .foregroundStyle(AddAIColor.ink)
        .onAppear { focus = .name }
    }

    // MARK: - 입력 줄

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .frame(width: AddAIMetrics.labelWidth, alignment: .leading)
    }

    private func field(
        _ text: Binding<String>, width: CGFloat = AddAIMetrics.fieldWidth,
        which: ProbeField, mono: Bool = false, hint: String = ""
    ) -> some View {
        TextField(hint, text: text)
            .textFieldStyle(.plain)
            .font(mono ? .system(size: 13, design: .monospaced) : .system(size: 14))
            .padding(.horizontal, 8)
            .frame(width: width, height: AddAIMetrics.fieldHeight)
            .background(
                RoundedRectangle(cornerRadius: AddAIMetrics.fieldRadius)
                    .fill(Color.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: AddAIMetrics.fieldRadius)
                            .stroke(
                                model.badField == which ? AddAIColor.badField : AddAIColor.fieldBorder,
                                lineWidth: 1
                            )
                    )
            )
            .focused($focus, equals: which)
            .disabled(model.state.isRunning)
    }

    private var nameRow: some View {
        HStack(spacing: AddAIMetrics.labelGap) {
            label("이름")
            field($model.draft.name, which: .name, hint: "예: 나래")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("이름")
    }

    private var markRow: some View {
        HStack(spacing: AddAIMetrics.labelGap) {
            label("마크")
            HStack(spacing: 8) {
                // 이름 첫 글자를 제안값으로 함께 보인다.
                field(
                    Binding(get: { model.draft.effectiveLetter }, set: { model.editLetter($0) }),
                    width: AddAIMetrics.letterFieldWidth, which: .letter, hint: "글자"
                )
                markPreview
                Text("한 글자 또는")
                    .font(.system(size: 13))
                    .foregroundStyle(AddAIColor.help)
                Button("맥에서 앱 선택…") { model.chooseApp() }
                    .disabled(model.state.isRunning)
                if let appName = model.appName {
                    Text(appName)
                        .font(.system(size: 13))
                        .foregroundStyle(AddAIColor.help)
                        .lineLimit(1)
                }
            }
        }
    }

    /// 고른 앱의 아이콘, 없으면 글자 타일.
    private var markPreview: some View {
        Group {
            if let path = model.draft.appPath,
               let icon = ProviderMark.appIcon(for: UsageItem(
                   id: "preview", name: model.draft.trimmedName,
                   letter: model.draft.previewLetter, appPath: path)) {
                Image(nsImage: icon).resizable()
            } else {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(hex: 0x405164))
                    .overlay(
                        Text(model.draft.previewLetter)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                    )
            }
        }
        .frame(width: AddAIMetrics.previewSide, height: AddAIMetrics.previewSide)
        .accessibilityLabel("마크 미리보기")
    }

    private var commandRow: some View {
        HStack(spacing: AddAIMetrics.labelGap) {
            label("조회 명령")
            field($model.draft.command, which: .command, mono: true, hint: "사용량을 알려 주는 명령")
        }
    }

    private var commandNote: some View {
        Text("직접 확인한 명령만 입력하세요. 비밀번호나 열쇠는 넣지 마세요.")
            .font(.system(size: 13))
            .foregroundStyle(AddAIColor.help)
            .padding(.leading, AddAIMetrics.labelWidth + AddAIMetrics.labelGap)
    }

    // MARK: - 결과에서

    private var resultTable: some View {
        VStack(alignment: .leading, spacing: AddAIMetrics.tableRowGap) {
            HStack(spacing: AddAIMetrics.tableColumnGap) {
                label("결과에서")
                Text("비율(%) 자리")
                    .font(.system(size: 13)).foregroundStyle(AddAIColor.help)
                    .frame(width: AddAIMetrics.percentColumn, alignment: .leading)
                Text("초기화 시각 자리 · 선택")
                    .font(.system(size: 13)).foregroundStyle(AddAIColor.help)
                    .frame(width: AddAIMetrics.resetColumn, alignment: .leading)
            }
            pathRow(
                "주간", percent: $model.draft.weeklyPercentPath, reset: $model.draft.weeklyResetPath,
                percentField: .weeklyPercent, resetField: .weeklyReset,
                percentHint: "예: week.left", resetHint: "예: week.reset"
            )
            pathRow(
                "5시간 선택", percent: $model.draft.fiveHourPercentPath,
                reset: $model.draft.fiveHourResetPath,
                percentField: .fiveHourPercent, resetField: .fiveHourReset,
                percentHint: "예: short.left", resetHint: "예: short.reset"
            )
        }
    }

    private func pathRow(
        _ title: String, percent: Binding<String>, reset: Binding<String>,
        percentField: ProbeField, resetField: ProbeField,
        percentHint: String, resetHint: String
    ) -> some View {
        HStack(spacing: AddAIMetrics.tableColumnGap) {
            label(title)
            field(percent, width: AddAIMetrics.percentColumn, which: percentField,
                  mono: true, hint: percentHint)
                .accessibilityLabel("\(title) 비율 자리")
            field(reset, width: AddAIMetrics.resetColumn, which: resetField,
                  mono: true, hint: resetHint)
                .accessibilityLabel("\(title) 초기화 시각 자리")
        }
    }

    private var meaningRow: some View {
        HStack(spacing: AddAIMetrics.labelGap) {
            label("비율의 뜻")
            Picker("", selection: $model.draft.meaning) {
                Text("쓴 양").tag(PercentMeaning.used)
                Text("남은 양").tag(PercentMeaning.remaining)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .horizontalRadioGroupLayout()
            .disabled(model.state.isRunning)
        }
    }

    // MARK: - 결과 영역

    private var resultArea: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: glyph)
                .font(.system(size: AddAIMetrics.resultGlyph))
                .foregroundStyle(glyphColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(resultTitle)
                    .font(.system(size: 14, weight: .bold))
                Text(resultDetail)
                    .font(.system(size: 13))
                    .foregroundStyle(AddAIColor.help)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AddAIMetrics.resultPaddingX)
        .padding(.vertical, 10)
        .frame(width: AddAIMetrics.resultWidth, alignment: .leading)
        .frame(minHeight: AddAIMetrics.resultHeight)
        .background(
            RoundedRectangle(cornerRadius: AddAIMetrics.resultRadius).fill(resultBackground)
        )
        .accessibilityElement(children: .combine)
    }

    private var glyph: String {
        switch model.state {
        case .idle: return "ellipsis.circle.fill"
        case .running: return "clock.fill"
        case .success: return "checkmark.circle.fill"
        case .failure: return "exclamationmark.circle.fill"
        }
    }

    private var glyphColor: Color {
        switch model.state {
        case .idle, .running: return Color(hex: 0x8A9AAE)
        case .success: return Color(hex: 0x1E9E6A)
        case .failure: return AddAIColor.badField
        }
    }

    private var resultTitle: String {
        switch model.state {
        case .idle: return "시험 전"
        case .running: return "조회 중…"
        case .success(let t, _), .failure(let t, _, _): return t
        }
    }

    private var resultDetail: String {
        switch model.state {
        case .idle: return "명령을 한 번 실행하면 여기에 사용량이 표시됩니다."
        case .running: return "결과를 기다리는 중입니다."
        case .success(_, let d), .failure(_, let d, _): return d
        }
    }

    private var resultBackground: Color {
        switch model.state {
        case .idle, .running: return AddAIColor.resultIdle
        case .success: return AddAIColor.resultGood
        case .failure: return AddAIColor.resultBad
        }
    }

    // MARK: - 아래 버튼 줄

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(AddAIColor.fieldBorder)
                .frame(height: AddAIMetrics.footerRule)
            if let notice = model.limitNotice {
                Text(notice)
                    .font(.system(size: 12))
                    .foregroundStyle(AddAIColor.help)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, AddAIMetrics.bodyPaddingX)
                    .padding(.top, AddAIMetrics.footerPaddingY)
            }
            HStack(spacing: AddAIMetrics.buttonGap) {
                Button(model.testButtonTitle) { model.test() }
                    .disabled(model.state.isRunning)
                Spacer()
                Button("취소") { model.cancel() }
                Button(model.saveButtonTitle) { model.save() }
                    .buttonStyle(PrimaryButtonStyle(enabled: model.state.canSave))
                    .disabled(!model.state.canSave)
                    .keyboardShortcut(model.state.canSave ? .defaultAction : .init("\u{1F}"))
            }
            .frame(height: AddAIMetrics.buttonHeight)
            .padding(.horizontal, AddAIMetrics.bodyPaddingX)
            .padding(.vertical, AddAIMetrics.footerPaddingY)
        }
    }
}

/// 활성 기본 버튼은 #1265D9에 흰 글자.
struct PrimaryButtonStyle: ButtonStyle {
    let enabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14))
            .foregroundStyle(enabled ? Color.white : AddAIColor.help)
            .padding(.horizontal, 14)
            .frame(height: AddAIMetrics.buttonHeight)
            .background(
                RoundedRectangle(cornerRadius: AddAIMetrics.fieldRadius)
                    .fill(enabled ? AddAIColor.primaryButton : Color(hex: 0xE3E8EF))
                    .opacity(configuration.isPressed ? 0.8 : 1)
            )
    }
}
