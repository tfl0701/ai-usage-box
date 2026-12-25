import AppKit
import UsageBoxCore

let arguments = Array(CommandLine.arguments.dropFirst())

switch CLI.action(for: arguments) {
case .help:
    print(CLI.usage)
    exit(0)
case .invalid(let message):
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(2)
case .print:
    exit(PrintCommand.run())
case .snapshotAll(let directory, let photo):
    SnapshotCommand.photoPath = photo   // 표본 장면 중 사진 바탕에 깔 그림의 경로
    exit(SnapshotCommand.runAll(directory: directory))
case .snapshot(let path, let source, let photo):
    SnapshotCommand.photoPath = photo
    exit(SnapshotCommand.run(path: path, source: source))
case .measure(let seconds):
    exit(MeasureCommand.run(seconds: seconds))
case .app:
    break
}

if AppInstance.alreadyRunning() {
    exit(0)   // 두 번 켜도 하나만
}

// delegate는 약한 참조라 전역으로 붙잡아 둔다.
let appDelegate = MainActor.assumeIsolated { AppDelegate() }

MainActor.assumeIsolated {
    let application = NSApplication.shared
    application.delegate = appDelegate
    application.setActivationPolicy(.accessory)
    application.run()
}
