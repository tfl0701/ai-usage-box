// swift-tools-version: 6.0
import PackageDescription

// 외부 패키지 없음. 핵심(수집·파서·상태)과 앱(창·View)을 나눠 둔다.
let package = Package(
    name: "UsageBox",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "UsageBoxCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "UsageBoxApp",
            dependencies: ["UsageBoxCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // 두 시험이 함께 쓰는 도구. 앱에는 들어가지 않는다.
        .target(
            name: "TestSupport",
            path: "Tests/TestSupport",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "UsageBoxCoreTests",
            dependencies: ["UsageBoxCore", "TestSupport"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // 창을 화면에 올리지 않고 그리기·자리·창 동작을 시험한다.
        .testTarget(
            name: "UsageBoxAppTests",
            dependencies: ["UsageBoxApp", "UsageBoxCore", "TestSupport"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
