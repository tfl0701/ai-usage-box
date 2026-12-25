import XCTest
@testable import UsageBoxApp

/// 명령줄에서 무엇을 할지 정하는 부분. 실제 조회나 저장은 하지 않는다.
final class CLITests: XCTestCase {

    private func isInvalid(_ args: [String]) -> Bool {
        if case .invalid = CLI.action(for: args) { return true }
        return false
    }

    // MARK: - 안내한 쓰는 법

    /// 도움말의 «쓰는 법» 줄마다 하나씩. 도움말에 줄이 늘거나 바뀌면 시험이 실패해 여기도 고치게 한다.
    func test도움말의쓰는법이모두된다() {
        let 예: [(글: String, 인수: [String], 할일: CLI.Action)] = [
            ("사용량", [], .app),
            ("사용량 --print", ["--print"], .print),
            ("사용량 --snapshot <png> --live", ["--snapshot", "x.png", "--live"],
             .snapshot(path: "x.png", source: .live, photo: nil)),
            ("사용량 --snapshot <png> --scene <이름>", ["--snapshot", "x.png", "--scene", "hover"],
             .snapshot(path: "x.png", source: .scene("hover"), photo: nil)),
            ("사용량 --snapshot-all <폴더>", ["--snapshot-all", "d"], .snapshotAll(directory: "d", photo: nil)),
            ("… --photo <그림>", ["--snapshot-all", "d", "--photo", "p.png"],
             .snapshotAll(directory: "d", photo: "p.png")),
            ("사용량 --measure [초]", ["--measure", "0.5"], .measure(seconds: 0.5)),
            ("사용량 --help", ["--help"], .help),
        ]
        // 첫 줄은 제목이다. 쓰는 법과 설명은 두 칸 넘게 떨어져 있다.
        let 적힌것 = CLI.usage.split(separator: "\n").dropFirst().compactMap { line -> String? in
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("사용량") || text.hasPrefix("…") else { return nil }
            return text.components(separatedBy: "  ").first
        }
        XCTAssertEqual(적힌것, 예.map(\.글))
        for e in 예 { XCTAssertEqual(CLI.action(for: e.인수), e.할일, e.글) }
    }

    func testREADME의명령이모두된다() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("README.md")
        let 명령 = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap { line -> [String]? in
            let words = line.prefix { $0 != "#" }.split(separator: " ").map(String.init)
            guard let first = words.first, first == "dist/사용량" || first.hasSuffix("/MacOS/UsageBox") else { return nil }
            return Array(words.dropFirst())
        }
        XCTAssertEqual(명령.map { CLI.action(for: $0) }, [
            .print,
            .snapshot(path: "그림.png", source: .live, photo: nil),
            .snapshot(path: "그림.png", source: .scene("no-icon"), photo: nil),
            .help,
            .print,
        ])
    }

    func test그밖에되는것() {
        XCTAssertEqual(CLI.action(for: ["-h"]), .help)
        XCTAssertEqual(CLI.action(for: ["--measure"]), .measure(seconds: 15))
        XCTAssertEqual(CLI.action(for: ["--measure", "0"]), .measure(seconds: 0))
        XCTAssertEqual(CLI.action(for: ["--scene", "hover", "--photo", "p.png", "--snapshot", "x.png"]),
                       .snapshot(path: "x.png", source: .scene("hover"), photo: "p.png"), "차례는 상관없다")
        XCTAssertEqual(CLI.action(for: ["--live", "--snapshot", "x.png"]),
                       .snapshot(path: "x.png", source: .live, photo: nil))
        // 파일 이름은 무엇이든 좋다. 이름으로 장면을 짐작하지 않는다.
        for name in ["my--scene.png", "scene=1.png", "no-icon", "내 – my-scene 그림.png"] {
            XCTAssertEqual(CLI.action(for: ["--snapshot", name, "--scene", "no-icon"]),
                           .snapshot(path: name, source: .scene("no-icon"), photo: nil))
        }
    }

    // MARK: - 앱 켜기

    func test맥이붙이는인수만있으면앱을켠다() {
        for args in [
            ["-psn_0_12345"],
            ["-NSDocumentRevisionsDebugMode", "YES"],
            ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"],
            ["-psn_0_1", "-NSQuitAlwaysKeepsWindows", "NO"],
        ] {
            XCTAssertEqual(CLI.action(for: args), .app, "\(args)")
        }
        for args in [
            ["-NSFoo"], ["-NSFoo", ""], ["-NSFoo", "--snapshot"], ["-NSFoo", "YES", "x"],
            ["-NSFoo", "YES", "--print"], ["-psn_0_1", "--snapshot", "x.png"], ["-psn"],
        ] {
            XCTAssertTrue(isInvalid(args), "\(args) → \(CLI.action(for: args))")
        }
    }

    // MARK: - 거절

    /// `--live`를 따로 적지 않으면 어떤 입력도 실제 사용량을 조회하지 않는다.
    /// 조회하면 표본인 줄 알고 공개할 그림에 실제 값이 남는다.
    func testLive가없으면실제조회로가지않는다() {
        let 장면쪽: [[String]] = [
            ["--scene"], ["--scene", ""], ["--scene", " "], ["--scene="], ["--scene=no-icon"], ["--scene:no-icon"],
            ["--scne", "no-icon"], ["--scenes", "no-icon"], ["--Scene", "no-icon"], ["--SCENE", "no-icon"],
            ["-scene", "no-icon"], ["-scene=no-icon"], ["-s", "no-icon"], ["---scene", "no-icon"],
            ["–scene", "no-icon"], ["—scene", "no-icon"], ["——scene", "no-icon"], ["−−scene", "no-icon"],
            ["—scene=no-icon"], ["-", "-scene", "no-icon"], ["--", "scene", "no-icon"], ["--", "--scene", "no-icon"],
            [" --scene", "no-icon"], ["--scene ", "no-icon"], ["--scene no-icon"], ["scene", "no-icon"],
            ["scene=no-icon"], ["no-icon"], ["--no-icon"], ["--scene", "--no-icon"], ["--scene", "—no-icon"],
            ["--scene", "no-icon", "hover"], ["--scene", "no", "icon"], ["--scene", "hover", "--scene", "no-icon"],
            ["--photo", "p.png"], ["--scene", "--photo", "p.png"],
        ]
        var 입력 = 장면쪽.flatMap { [["--snapshot", "x.png"] + $0, $0 + ["--snapshot", "x.png"], ["--snapshot"] + $0] }
        입력 += [
            ["--snapshot", "x.png--scene=no-icon"], ["--snapshot", "x.png --scene no-icon"],
            ["--snapshot", "x.png—scene=no-icon"], ["--snapshot=x.png", "--scene", "no-icon"],
            ["--snapshot", "x.png-scene=no-icon"], ["--snapshot", "bg-detail-dark"], ["--snapshot", "x.png"],
            // --live를 잘못 적은 것
            ["--snapshot", "x.png", "--live=1"], ["--snapshot", "x.png", "-live"], ["--snapshot", "x.png", "—live"],
            ["--snapshot", "x.png", "live"], ["--snapshot", "x.png", "--Live"], ["--snapshot", "x.png --live"],
            ["--snapshot", "x.png--live"], ["--snapshot", "x.png", " --live"], ["--snapshot", "--live"],
        ]
        // 옵션과 값을 넷까지 늘어놓는 모든 차례.
        let 낱말 = CLI.Option.allCases.filter { $0 != .live }.map(\.rawValue) + ["-h", "x.png", "no-icon", ""]
        var 늘어놓기: [[String]] = [[]]
        for _ in 0..<4 {
            늘어놓기 = 늘어놓기.flatMap { 앞 in 낱말.map { 앞 + [$0] } }
            입력 += 늘어놓기
        }
        for args in 입력 {
            if case .snapshot(_, .live, _) = CLI.action(for: args) {
                XCTFail("\(args): 실제 조회로 넘어간다")
            }
        }
        for tail in 장면쪽 {
            XCTAssertTrue(isInvalid(["--snapshot", "x.png"] + tail), "\(tail)")
        }
    }

    func test잘못적으면아무일도하지않는다() {
        for args in [
            // 값이 없거나 비었다
            ["--snapshot"], ["--snapshot", ""], ["--snapshot", "--scene", "hover"], ["--snapshot-all"],
            ["--snapshot-all", ""], ["--snapshot-all", "--photo", "p.png"], ["--snapshot-all", "d", "--photo"],
            ["--measure", ""], ["--measure", " "], [""],
            // 모르는 옵션, 등호, 남는 값
            ["--prnt"], ["-print"], ["—print"], ["--print=1"], ["--snapshot-all=d"], ["--measure=3"], ["--version"],
            ["print"], ["--print", "x"], ["--help", "x"], ["--measure", "3", "4"], ["--snapshot-all", "d", "e"],
            // 같은 옵션을 두 번
            ["--print", "--print"], ["--help", "-h"], ["--measure", "--measure"], ["--measure", "1", "--measure", "2"],
            ["--snapshot", "x.png", "--snapshot", "y.png"], ["--snapshot-all", "d", "--snapshot-all", "d"],
            ["--snapshot-all", "d", "--photo", "p", "--photo", "p"],
            // 함께 쓸 수 없다
            ["--print", "--snapshot", "x.png"], ["--print", "--measure"], ["--measure", "--print"],
            ["--print", "--help"], ["--snapshot", "x.png", "--snapshot-all", "d"], ["--snapshot", "x.png", "--measure"],
            ["--scene", "hover"], ["--photo", "p.png"], ["--scene", "hover", "--snapshot-all", "d"],
            ["--scene", "hover", "--print"], ["--photo", "p.png", "--measure"],
            ["--live"], ["--live", "--print"], ["--live", "--snapshot-all", "d"], ["--live", "--measure"],
            ["--snapshot", "x.png", "--live", "--live"], ["--snapshot", "x.png", "--live", "y"],
            ["--snapshot", "x.png", "--live", "--photo", "p.png"],
        ] {
            XCTAssertTrue(isInvalid(args), "\(args) → \(CLI.action(for: args))")
        }
    }

    func test그림에담을것을하나만고르게한다() {
        for args in [["--snapshot", "x.png"], ["--snapshot", "x.png", "--scene", "hover", "--live"]] {
            guard case .invalid(let text) = CLI.action(for: args) else {
                XCTFail("\(args)")
                continue
            }
            XCTAssertTrue(text.contains("--snapshot <png> --scene <이름>"), text)
            XCTAssertTrue(text.contains("--snapshot <png> --live"), text)
        }
    }

    func test등호로적으면고쳐쓰는법을알린다() {
        guard case .invalid(let text) = CLI.action(for: ["--snapshot", "x.png", "--scene=no-icon"]) else {
            return XCTFail("거절해야 한다")
        }
        XCTAssertTrue(text.contains("--scene 값"), text)
    }

    /// 끄려고 `--live=false`라고 적은 사람에게 실제 조회를 권하면 안 된다.
    func testLive에값을붙이면두쓰는법을뜻과함께보인다() {
        for arg in ["--live=false", "--live=0", "--live=1", "--live="] {
            for args in [[arg], ["--snapshot", "x.png", arg], ["--snapshot", "x.png", "--scene", "no-icon", arg]] {
                guard case .invalid(let text) = CLI.action(for: args) else {
                    XCTFail("\(args)")
                    continue
                }
                XCTAssertTrue(text.contains("--live에는 값을 붙이지 않습니다"), text)
                XCTAssertTrue(text.contains(CLI.snapshotNotice), text)
                XCTAssertFalse(text.contains("등호 없이"), text)
            }
        }
        XCTAssertTrue(CLI.snapshotNotice.contains("--scene no-icon"))
    }

    func test없는옵션은등호가있어도권하지않는다() {
        for arg in ["--foo=bar", "—scene=no-icon", "-scene=no-icon", "--Live=1"] {
            guard case .invalid(let text) = CLI.action(for: ["--snapshot", "x.png", arg]) else {
                XCTFail(arg)
                continue
            }
            XCTAssertTrue(text.hasPrefix("모르는 옵션입니다: \(arg)"), text)
            XCTAssertFalse(text.contains("예:"), text)
        }
    }

    func test머무는시간이말이안되면받지않는다() {
        for text in ["nan", "inf", "-inf", "-1", "1e300", "abc"] {
            XCTAssertTrue(isInvalid(["--measure", text]), text)
        }
    }
}
