import AppKit

// Scope cleanup to this checkout. Leave unrelated installs alone.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent(".build").resolvingSymlinksInPath()
let builds = ["DonoWall.app": "dev.donowall.prototype",
              "VerifyDonoWall.app": "dev.donowall.compactcheck"]
func instances() -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter { app in
        guard let url = app.bundleURL?.resolvingSymlinksInPath(),
              let id = app.bundleIdentifier else { return false }
        return url.deletingLastPathComponent().path == root.path && builds[url.lastPathComponent] == id
    }
}
func waitFor(_ condition: () -> Bool) {
    let end = Date().addingTimeInterval(7)
    while !condition() && Date() < end {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    guard condition() else {
        print("Window replacement timed out. No forced quits.")
        exit(1)
    }
}
if CommandLine.arguments.contains("--list") {
    print("Local instances:", instances().map { $0.processIdentifier })
    exit(0)
}
let main = root.appendingPathComponent("DonoWall.app")
guard FileManager.default.isExecutableFile(atPath: main.appendingPathComponent("Contents/MacOS/DonoWall").path) else { exit(1) }
for app in instances() { app.terminate() }
waitFor { instances().isEmpty }
// An installed release can share the bundle ID. After closing this checkout's
// instances, prevent Launch Services from redirecting us to that release.
let configuration = NSWorkspace.OpenConfiguration()
configuration.createsNewApplicationInstance = true
NSWorkspace.shared.openApplication(at: main, configuration: configuration) { _, error in
    if let error { print(error); exit(1) }
}
waitFor { instances().count == 1 && instances().first?.isFinishedLaunching == true }
print("Running one local DonoWall:", instances()[0].processIdentifier)
