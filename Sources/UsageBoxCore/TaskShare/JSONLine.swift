import Foundation

/// JSON 한 줄에서 **필요한 자리만** 찾아 읽는다.
///
/// 기록의 대부분은 대화 본문이다. 통째로 해석하면 본문이 문자열로 만들어지므로, 여기서는
/// 바이트를 훑어 값의 자리만 찾고 부른 쪽이 고른 값만 문자열이나 수로 바꾼다.
/// 짝이 안 맞거나 잘린 줄은 nil이다.
struct JSONLine {
    let bytes: UnsafePointer<UInt8>
    let count: Int

    init(_ buffer: UnsafeBufferPointer<UInt8>) {
        // 빈 버퍼는 주소가 없을 수 있다. count가 0이면 읽지 않는다.
        bytes = buffer.baseAddress ?? UnsafePointer(bitPattern: 1)!
        count = buffer.count
    }

    /// 값 하나의 자리.
    typealias Span = Range<Int>

    /// 줄 전체가 객체 하나일 때 그 칸들을 차례로 준다. 끝까지 온전하면 참.
    func eachMember(_ body: (_ key: Span, _ value: Span) -> Void) -> Bool {
        guard let end = eachMember(at: skipSpace(0), body) else { return false }
        return skipSpace(end) == count
    }

    /// 객체인 값의 칸들을 준다.
    @discardableResult
    func eachMember(in value: Span, _ body: (_ key: Span, _ value: Span) -> Void) -> Bool {
        eachMember(at: value.lowerBound, body) != nil
    }

    /// 열쇠가 이 이름인가. 열쇠의 자리는 따옴표를 뺀 안쪽이다.
    func matches(_ span: Span, _ name: StaticString) -> Bool {
        span.count == name.utf8CodeUnitCount
            && memcmp(bytes + span.lowerBound, name.utf8Start, span.count) == 0
    }

    /// 문자열 값이 이 글과 같은가.
    func isString(_ span: Span, _ text: StaticString) -> Bool {
        span.count >= 2 && bytes[span.lowerBound] == 0x22
            && matches(span.lowerBound + 1 ..< span.upperBound - 1, text)
    }

    /// 문자열로 바꾼다. 문자열이 아니면 nil.
    func string(_ span: Span) -> String? {
        guard span.count >= 2, bytes[span.lowerBound] == 0x22 else { return nil }
        let inside = UnsafeBufferPointer(start: bytes + span.lowerBound + 1, count: span.count - 2)
        if !inside.contains(0x5C) { return String(decoding: inside, as: UTF8.self) }
        let quoted = Data(bytes: bytes + span.lowerBound, count: span.count)
        return (try? JSONSerialization.jsonObject(with: quoted, options: .fragmentsAllowed)) as? String
    }

    /// 0 이상의 수로 바꾼다. 수가 아니거나 음수면 0. 토큰 수일 수 없을 만큼 큰 수도 깨진 값으로 보고 0.
    func number(_ span: Span) -> Double {
        var value = 0.0
        for i in span {
            let digit = bytes[i] &- 0x30
            guard digit <= 9 else { break }
            value = value * 10 + Double(digit)
            if value > 1e15 { return 0 }
        }
        return value
    }

    // MARK: - 훑기

    private func skipSpace(_ start: Int) -> Int {
        var i = start
        while i < count, bytes[i] == 0x20 || bytes[i] == 0x09 || bytes[i] == 0x0D || bytes[i] == 0x0A { i += 1 }
        return i
    }

    private func eachMember(at start: Int, _ body: (Span, Span) -> Void) -> Int? {
        guard start < count, bytes[start] == 0x7B else { return nil }   // {
        var i = skipSpace(start + 1)
        if i < count, bytes[i] == 0x7D { return i + 1 }                 // }
        while true {
            guard i < count, bytes[i] == 0x22, let keyEnd = skipString(i) else { return nil }
            let key = i + 1 ..< keyEnd - 1
            i = skipSpace(keyEnd)
            guard i < count, bytes[i] == 0x3A else { return nil }       // :
            i = skipSpace(i + 1)
            guard let end = skipValue(i) else { return nil }
            body(key, i ..< end)
            i = skipSpace(end)
            guard i < count else { return nil }
            if bytes[i] == 0x7D { return i + 1 }
            guard bytes[i] == 0x2C else { return nil }                  // ,
            i = skipSpace(i + 1)
        }
    }

    /// 여는 따옴표에서 시작해 닫는 따옴표 다음 자리를 준다.
    private func skipString(_ start: Int) -> Int? {
        var i = start + 1
        while i < count, let hit = memchr(bytes + i, 0x22, count - i) {
            let quote = UnsafeRawPointer(hit) - UnsafeRawPointer(bytes)
            // 바로 앞의 역사선이 홀수면 글 속의 따옴표다.
            var back = quote
            while back > i, bytes[back - 1] == 0x5C { back -= 1 }
            i = quote + 1
            if (quote - back) % 2 == 0 { return i }
        }
        return nil
    }

    /// 값 하나를 건너뛴다. 깊이를 세기만 하므로 아무리 겹쳐 있어도 쌓이지 않는다.
    private func skipValue(_ start: Int) -> Int? {
        guard start < count else { return nil }
        if bytes[start] == 0x22 { return skipString(start) }
        var i = start
        guard bytes[i] == 0x7B || bytes[i] == 0x5B else {
            while i < count {
                let c = bytes[i]
                if c == 0x2C || c == 0x7D || c == 0x5D || c <= 0x20 { break }
                i += 1
            }
            return i > start ? i : nil
        }
        var depth = 0
        while i < count {
            switch bytes[i] {
            case 0x22:
                guard let end = skipString(i) else { return nil }
                i = end
                continue
            case 0x7B, 0x5B: depth += 1
            case 0x7D, 0x5D:
                depth -= 1
                if depth == 0 { return i + 1 }
            default: break
            }
            i += 1
        }
        return nil
    }
}

enum LogTime {
    /// `2026-03-14T10:20:30.123Z`와 `+09:00` 꼴을 1970년부터의 초로. 다른 꼴이면 nil.
    static func seconds(_ text: String) -> TimeInterval? {
        let c = Array(text.utf8)
        func digits(_ at: Int, _ n: Int) -> Int? {
            guard at + n <= c.count else { return nil }
            var v = 0
            for b in c[at ..< at + n] {
                guard b >= 0x30, b <= 0x39 else { return nil }
                v = v * 10 + Int(b - 0x30)
            }
            return v
        }
        guard c.count >= 20, c[4] == 0x2D, c[7] == 0x2D, c[10] == 0x54, c[13] == 0x3A, c[16] == 0x3A,
              let y = digits(0, 4), let mo = digits(5, 2), let d = digits(8, 2),
              let h = digits(11, 2), let mi = digits(14, 2), let s = digits(17, 2),
              (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, s <= 60 else { return nil }
        var i = 19
        var fraction = 0.0
        if c[i] == 0x2E {
            i += 1
            var unit = 0.1
            while let digit = digits(i, 1) { fraction += Double(digit) * unit; unit /= 10; i += 1 }
        }
        var offset = 0
        guard i < c.count else { return nil }
        if c[i] == 0x2B || c[i] == 0x2D {
            guard let oh = digits(i + 1, 2), i + 3 < c.count, let om = digits(c[i + 3] == 0x3A ? i + 4 : i + 3, 2)
            else { return nil }
            offset = (oh * 60 + om) * (c[i] == 0x2B ? 60 : -60)
        } else if c[i] != 0x5A {
            return nil
        }
        // 그레고리력 날짜를 1970년부터의 날수로.
        let year = mo <= 2 ? y - 1 : y
        let era = year / 400, yoe = year - era * 400
        let doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let days = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
        return Double(days * 86_400 + h * 3_600 + mi * 60 + s - offset) + fraction
    }
}
