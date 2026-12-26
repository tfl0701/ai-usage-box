import Foundation

/// 종류별 토큰 수.
struct TokenCounts: Equatable {
    var input = 0.0
    var cacheWrite = 0.0
    /// `cacheWrite` 가운데 1시간짜리. 5분짜리보다 비싸다.
    var longCacheWrite = 0.0
    var cacheRead = 0.0
    var output = 0.0

    /// 칸마다 줄지 않은 만큼만 남긴 차이.
    func grown(since old: TokenCounts) -> TokenCounts {
        TokenCounts(
            input: max(0, input - old.input),
            cacheWrite: max(0, cacheWrite - old.cacheWrite),
            longCacheWrite: max(0, longCacheWrite - old.longCacheWrite),
            cacheRead: max(0, cacheRead - old.cacheRead),
            output: max(0, output - old.output)
        )
    }
}

/// 토큰을 서로 견줄 수 있는 양으로 바꾸는 가중치. 정상 입력 토큰 하나가 `scale`이다.
///
/// 한도가 실제로 무엇을 얼마로 세는지는 공개돼 있지 않다. 그래서 공개된 API 가격의
/// **비율**만 빌린 어림값이고, 금액이나 한도 사용률이 아니다.
struct TokenWeights: Equatable {
    var scale: Double
    var cacheRead: Double

    func amount(_ t: TokenCounts) -> Double {
        let shortWrite = max(0, t.cacheWrite - t.longCacheWrite)
        return scale * (t.input + 1.25 * shortWrite + 2 * min(t.longCacheWrite, t.cacheWrite)
                        + cacheRead * t.cacheRead + 5 * t.output)
    }

    static let codex = TokenWeights(scale: 1, cacheRead: 0.1)

    /// 입력 100만 토큰의 가격(달러)과 캐시 읽기의 배수. 앞에서부터 처음 맞는 것을 쓴다.
    /// https://platform.claude.com/docs/en/about-claude/pricing (2026-12-26 확인)
    private static let claudePrices: [(prefix: String, weights: TokenWeights)] = [
        ("claude-fable-5-2", .init(scale: 8, cacheRead: 0.025)),
        ("claude-fable-5-1", .init(scale: 10, cacheRead: 0.025)),
        ("claude-fable", .init(scale: 10, cacheRead: 0.1)),
        ("claude-mythos-5-2", .init(scale: 8, cacheRead: 0.025)),
        ("claude-mythos-5-1", .init(scale: 10, cacheRead: 0.025)),
        ("claude-mythos", .init(scale: 10, cacheRead: 0.1)),
        ("claude-opus-5-6", .init(scale: 4, cacheRead: 0.05)),
        ("claude-opus-5-5", .init(scale: 4, cacheRead: 0.05)),
        ("claude-sonnet-5-6", .init(scale: 2, cacheRead: 0.05)),
        ("claude-sonnet-5-5", .init(scale: 2, cacheRead: 0.05)),
        ("claude-sonnet-5", .init(scale: 2, cacheRead: 0.1)),
        ("claude-sonnet", .init(scale: 3, cacheRead: 0.1)),
        ("claude-haiku-5-5", .init(scale: 0.1, cacheRead: 0.1)),
        ("claude-haiku", .init(scale: 1, cacheRead: 0.1)),
    ]

    /// 표에 없는 모델은 오퍼스 5의 가격으로 본다.
    /// - Parameter prompt: 요청 하나의 프롬프트 토큰(입력, 캐시 쓰기, 캐시 읽기의 합).
    static func claude(model: String, prompt: Double) -> TokenWeights {
        var weights = claudePrices.first { model.hasPrefix($0.prefix) }?.weights ?? .init(scale: 5, cacheRead: 0.1)
        // 하이쿠 5.5는 프롬프트가 10만 토큰을 넘는 요청의 모든 가격이 5배다.
        if model.hasPrefix("claude-haiku-5-5"), prompt > 100_000 { weights.scale *= 5 }
        return weights
    }
}
