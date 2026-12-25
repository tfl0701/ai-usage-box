import UsageBoxCore

/// 박스에 그릴 모델을 받아 **옛 판이 새 판을 덮지 않게** 막는 문지기.
///
/// 화면은 «그 순간의 engine.currentModel()»만 그린다. 여러 곳에서(시계, 메뉴, 추가 창)
/// 모델을 보내고 그 사이에 `await`가 끼므로, 도착 차례가 뒤바뀔 수 있다.
/// 그래서 모델에 실린 개정 번호로 **더 옛 판만** 버린다.
/// 같은 번호는 그린다(명령 없이 시각만 다시 계산한 판도 반영돼야 하므로).
///
/// AppDelegate에서 떼어 냈다. 창을 화면에 올리지 않고 시험할 수 있게.
@MainActor
final class ModelPresenter {
    /// 마지막으로 그린 판 번호.
    private(set) var revision = -1
    /// 몇 번 그렸나(시험용).
    private(set) var drawCount = 0
    /// 실제로 그리는 곳.
    var draw: ((BoxModel) -> Void)?

    func present(_ model: BoxModel) {
        guard model.revision >= revision else { return }
        revision = model.revision
        drawCount += 1
        draw?(model)
    }
}
