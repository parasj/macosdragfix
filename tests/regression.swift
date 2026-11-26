// Appended to the production source for access to internal behavior without
// creating another executable entry point or requiring Accessibility.
private func check(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
  if try !condition() { fatalError(message) }
}

let start = CGPoint(x: -100, y: 15)
let origin = CGPoint(x: -200, y: -40)
var g = Gesture<String>()
g.begin(start, id: 1)
g.arm("first", origin: origin, id: 1)
check(g.drag(CGPoint(x: -96, y: 15)) == nil, "threshold includes four points")
check(g.end(start) == nil, "click should never move")
g.arm("late", origin: origin, id: 1)
check(g.drag(.zero) == nil, "classification after release")
g.begin(start, id: 2)
g.arm("stale", origin: origin, id: 1)
check(g.drag(.zero) == nil, "new gesture rejects stale target")
g.arm("also late", origin: origin, id: 2)
check(g.drag(.zero) == nil, "native drag retains ownership")
g.begin(start, id: 3)
g.arm("second", origin: origin, id: 3)
let moved = g.drag(CGPoint(x: -90, y: 18))
check(moved?.0 == "second" && moved?.1 == CGPoint(x: -190, y: -37), "external display coordinates")
check(g.end(CGPoint(x: -85, y: 15))?.1 == CGPoint(x: -185, y: -40), "final position at release")
check(g.end(.zero) == nil, "only one final write")
let epoch = Generation()
let old = epoch.advance()
check(epoch.matches(old), "current move")
_ = epoch.advance()
check(!epoch.matches(old), "old queued work cancelled on reset")

let rules = parseConfig(defaultConfig)
let opts = try Options(["--band", "48", "-m", "ctrl+cmd"], env: ["MACOSDRAGFIX_BAND":"20"])
check(opts.band == 48 && opts.flags == [.maskControl, .maskCommand], "CLI precedence")
for flag in [["-x"], ["-y","-1"], ["--band","nan"], ["-m","typo"], ["--unknown"]] {
  check((try? Options(flag, env: [:])) == nil, "invalid option accepted")
}
let bounds = CGRect(x: -900, y: -20, width: 800, height: 600)
check(opts.contains(CGPoint(x: -810, y: 5), in: bounds, rule: rules.first), "empty title band")
check(!opts.contains(CGPoint(x: -899, y: 5), in: bounds, rule: nil), "resize corner")
check(!opts.contains(CGPoint(x: -800, y: -15), in: bounds, rule: nil), "top resize edge")
check(!opts.contains(CGPoint(x: -600, y: 5), in: bounds, rule: rules.first), "1Password exclusion")
func titleHit(_ roles: [String]) -> Int? {
  containingWindow(0, valid: { true }) { index in
    (roles[index], "", index + 1 < roles.count ? index + 1 : nil)
  }
}
check(titleHit(["AXGroup", "AXWebArea", "AXWindow"]) == 2, "Electron web title bar")
check(titleHit(["AXStaticText", "AXButton", "AXWebArea", "AXWindow"]) == nil, "label inside toolbar button")
check(titleHit(["AXStaticText", "AXGroup"]) == nil, "unresolved ancestry")

func scan(_ point: CGPoint, nodes: [Int]? = [1], tabBounds: CGRect? = CGRect(x: 0, y: 0, width: 150, height: 30),
          valid: Bool = true) -> Bool {
  chromeGap(0, point: point, valid: { valid }, roleOf: { $0 == 0 ? "AXWindow" : "AXRadioButton" },
            boundsOf: { _ in tabBounds }, childrenOf: { $0 == 0 ? nodes : [] })
}
let gap = CGPoint(x: 180, y: 20)
check(scan(gap), "empty Chrome tab-strip gap")
check(!scan(CGPoint(x: 70, y: 20)), "tab owns its drag")
check(!scan(gap, tabBounds: nil), "unmeasured control")
check(!scan(gap, nodes: nil), "failed AX read")
check(!scan(gap, nodes: Array(repeating: 1, count: 201)), "scan budget")
check(!scan(gap, valid: false), "expired query")

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let approval = BuildApproval(directory: directory)
defer { try? FileManager.default.removeItem(at: directory) }
check(!approval.allows("26B131"), "first run needs approval")
try approval.enable("26B131")
check(approval.allows("26B131"), "installed OS build")
check(!approval.allows("26B132"), "patch update disables")
check(!approval.allows(nil), "unknown build disables")
check(approval.read() == "26B131", "startup must not auto-approve")
try approval.enable("26B132")
check(approval.allows("26B132") && !approval.allows("26B131"), "explicit opt-in after update")
try "garbled".write(to: approval.file, atomically: true, encoding: .utf8)
check(!approval.allows("26B132"), "malformed approval disables")

let worker = LatestWorker("macosdragfix.tests")
let started = DispatchSemaphore(value: 0), finish = DispatchSemaphore(value: 0)
worker.submit { started.signal(); finish.wait() }
check(started.wait(timeout: .now() + 3) == .success, "worker start")
worker.submit { fatalError("superseded position applied") }
let done = DispatchSemaphore(value: 0)
worker.submit { done.signal() }
finish.signal()
check(done.wait(timeout: .now() + 3) == .success, "latest position applied")
print("Passed gesture, worker, configuration, Chrome hit-testing and OS approval regressions.")
