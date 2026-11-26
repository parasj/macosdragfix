import AppKit
import ApplicationServices
import Foundation

let interactiveRoles: Set<String> = [
  "AXButton","AXMenuButton","AXPopUpButton","AXRadioButton","AXCheckBox",
  "AXTextField","AXTextArea","AXSlider","AXComboBox","AXLink","AXStepper",
  "AXDisclosureTriangle","AXSegmentedControl","AXSearchField","AXMenuItem",
  "AXTabButton","AXTab","AXPageTab","AXSwitch","AXColorWell","AXIncrementor",
  "AXScrollBar","AXSplitGroupHandle","AXSplitter","AXHandle","AXMenuBarItem"
]

struct ExcludeArea {
  var name = ""
  var x: CGFloat = 0
  var y: CGFloat = 0
  var width: CGFloat?
  var height: CGFloat?
  var right: CGFloat?
  var bottom: CGFloat?
  func contains(_ p: CGPoint, _ size: CGSize) -> Bool {
    let w = width ?? max(0, size.width - x - (right ?? 0))
    let h = height ?? max(0, size.height - y - (bottom ?? 0))
    return p.x >= x && p.y >= y && p.x < x + w && p.y < y + h
  }
}
struct AppRule {
  var name: String
  var bundle = ""
  var enabled = true
  var xoffset: CGFloat?
  var yoffset: CGFloat?
  var band: CGFloat?
  var exclude: [ExcludeArea] = []
}

let configPath = NSHomeDirectory() + "/.macosdragfix.yml"
let defaultConfig = """
# Per-app rules for macosdragfix. The key is the app name.
# bundle is optional; a window matches the name or the bundle id.
# Areas are points from the window's top-left.
# right / bottom measure from the opposite edges when width / height are omitted.
# band, xoffset, yoffset override the global values for that app.
# A button, field, or tab that Accessibility exposes is always left to the app.
# Edits apply on the next click.

"1Password":
  bundle: com.1password.1password
  exclude:
    - name: search
      x: 248
      y: 0
      right: 8
      height: 48

# Chrome tabs are measured from the live tab strip, so the empty
# title-bar area grows and shrinks with the open tabs. Add an exclude
# only for a control Accessibility does not report.
"""

func unquote(_ s: String) -> String {
  if s.count >= 2, let a = s.first, let b = s.last,
     (a == "\"" && b == "\"") || (a == "'" && b == "'") {
    return String(s.dropFirst().dropLast())
  }
  return s
}
func splitKV(_ s: String) -> (String, String)? {
  guard let i = s.firstIndex(of: ":") else { return nil }
  let k = String(s[..<i]).trimmingCharacters(in: .whitespaces)
  let v = String(s[s.index(after: i)...]).trimmingCharacters(in: .whitespaces)
  return k.isEmpty ? nil : (k, v)
}
func applyArea(_ area: inout ExcludeArea, _ k: String, _ v: String) {
  if k == "name" { area.name = unquote(v); return }
  guard let n = Double(v), n.isFinite, n >= 0 else { return }
  switch k {
  case "x": area.x = CGFloat(n)
  case "y": area.y = CGFloat(n)
  case "width": area.width = CGFloat(n)
  case "height": area.height = CGFloat(n)
  case "right": area.right = CGFloat(n)
  case "bottom": area.bottom = CGFloat(n)
  default: break
  }
}
func parseConfig(_ text: String) -> [AppRule] {
  var apps: [AppRule] = []
  var inExclude = false
  for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
    let line = String(raw)
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
    let indent = line.prefix { $0 == " " }.count
    if indent == 0 {
      inExclude = false
      var name = trimmed
      if name.hasSuffix(":") { name.removeLast() }
      name = unquote(name.trimmingCharacters(in: .whitespaces))
      if !name.isEmpty { apps.append(AppRule(name: name)) }
      continue
    }
    guard !apps.isEmpty else { continue }
    let i = apps.count - 1
    if indent == 2 && trimmed == "exclude:" { inExclude = true; continue }
    if indent == 2, let (k, v) = splitKV(trimmed) {
      inExclude = false
      switch k {
      case "bundle": apps[i].bundle = unquote(v)
      case "enabled":
        if let enabled = Bool(v.lowercased()) { apps[i].enabled = enabled }
      case "xoffset": if let n = Double(v), n.isFinite, n >= 0 { apps[i].xoffset = CGFloat(n) }
      case "yoffset": if let n = Double(v), n.isFinite, n >= 0 { apps[i].yoffset = CGFloat(n) }
      case "band": if let n = Double(v), n.isFinite, n >= 0 { apps[i].band = CGFloat(n) }
      default: break
      }
      continue
    }
    if inExclude && trimmed.hasPrefix("-") {
      var area = ExcludeArea()
      let rest = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
      if let (k, v) = splitKV(String(rest)) { applyArea(&area, k, v) }
      apps[i].exclude.append(area)
      continue
    }
    if inExclude, var area = apps[i].exclude.last, let (k, v) = splitKV(trimmed) {
      applyArea(&area, k, v)
      apps[i].exclude[apps[i].exclude.count - 1] = area
    }
  }
  return apps
}

// Only the classification queue accesses this cache.
final class Rules {
  private var modified: Date?
  private var rules = parseConfig(defaultConfig)

  func current() -> [AppRule] {
    let file = URL(fileURLWithPath: configPath)
    let stamp = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    if modified != stamp {
      if let text = try? String(contentsOf: file, encoding: .utf8) {
        rules = parseConfig(text)
        modified = stamp
      } else if stamp == nil {
        rules = parseConfig(defaultConfig)
        modified = nil
      }
    }
    return rules
  }
}

struct UsageError: Error, CustomStringConvertible {
  var description: String
  init(_ description: String) { self.description = description }
}

struct Options {
  var x: CGFloat = 10
  var y: CGFloat = 8
  var band: CGFloat = 34
  var flags: CGEventFlags = []
  var command = "run"

  init(_ args: [String], env: [String: String] = ProcessInfo.processInfo.environment) throws {
    var values = ["xoffset": env["MACOSDRAGFIX_XOFFSET"] ?? "10",
                  "yoffset": env["MACOSDRAGFIX_YOFFSET"] ?? "8",
                  "band": env["MACOSDRAGFIX_BAND"] ?? "34",
                  "mod": env["MACOSDRAGFIX_MOD"] ?? ""]
    let names = ["-x":"xoffset", "--xoffset":"xoffset", "-y":"yoffset", "--yoffset":"yoffset",
                 "-b":"band", "--band":"band", "-m":"mod", "--mod":"mod"]
    var it = args.makeIterator()
    while let arg = it.next() {
      if let key = names[arg], let value = it.next() {
        values[key] = value
      } else if ["--enable", "--status", "--dump-config", "--help", "--version", "--probe"].contains(arg), command == "run" {
        command = String(arg.dropFirst(2))
      } else {
        throw UsageError("unknown or incomplete option \(arg) (try --help)")
      }
    }
    func number(_ key: String) throws -> CGFloat {
      guard let value = Double(values[key] ?? ""), value.isFinite, value >= 0 else {
        throw UsageError("\(key) must be a finite, nonnegative number")
      }
      return CGFloat(value)
    }
    x = try number("xoffset")
    y = try number("yoffset")
    band = try number("band")
    if let mods = values["mod"], !mods.isEmpty {
      for token in mods.lowercased().components(separatedBy: "+") {
        switch token {
        case "ctrl", "control": flags.insert(.maskControl)
        case "cmd", "command": flags.insert(.maskCommand)
        case "opt", "alt", "option": flags.insert(.maskAlternate)
        case "shift": flags.insert(.maskShift)
        default: throw UsageError("unknown modifier '\(token)'")
        }
      }
    }
  }

  func admitsPress(flags pressed: CGEventFlags, clicks: Int64) -> Bool {
    // Control-click opens a contextual menu unless Control was explicitly configured.
    clicks <= 1 && pressed.contains(flags) && (!pressed.contains(.maskControl) || flags.contains(.maskControl))
  }

  func exclusion(at point: CGPoint, in frame: CGRect, rule: AppRule?) -> String? {
    if rule?.enabled == false { return "disabled by the per-app rule" }
    let dx = point.x - frame.minX, dy = point.y - frame.minY
    let edge = rule?.xoffset ?? x
    let top = rule?.yoffset ?? y, bottom = min(frame.height, rule?.band ?? band)
    guard dx >= edge && dx <= frame.width - edge && dy >= top && dy <= bottom else {
      return "outside the title band or inside the resize margin (x=\(dx), y=\(dy), band=\(top)…\(bottom))"
    }
    if let area = rule?.exclude.first(where: { $0.contains(CGPoint(x: dx, y: dy), frame.size) }) {
      return "inside exclusion '\(area.name.isEmpty ? "unnamed" : area.name)'"
    }
    return nil
  }
}

func logMessage(_ message: String) {
  FileHandle.standardError.write(Data("macosdragfix: \(message)\n".utf8))
}

struct BuildApproval {
  let file: URL
  init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/macosdragfix")) {
    file = directory.appendingPathComponent("enabled-build")
  }
  func read() -> String? {
    (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  func allows(_ build: String?) -> Bool {
    guard let build, !build.isEmpty else { return false }
    return read() == build
  }
  func enable(_ build: String?) throws {
    guard let build, !build.isEmpty else { throw UsageError("unable to read kern.osversion") }
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (build + "\n").write(to: file, atomically: true, encoding: .utf8)
  }
}

func currentBuild() -> String? {
  var buffer = [CChar](repeating: 0, count: 128)
  var size = buffer.count
  guard sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0, size > 1 else { return nil }
  return String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

// A worker can have one request in flight and one waiting. New input replaces
// the waiting request. The lock is never held over Accessibility IPC.
final class LatestWorker: @unchecked Sendable {
  let queue: DispatchQueue
  private let lock = NSLock()
  private var pending: (@Sendable () -> Void)?
  private var running = false

  init(_ label: String) { queue = DispatchQueue(label: label, qos: .userInteractive) }

  func submit(_ work: @escaping @Sendable () -> Void) {
    let start = lock.withLock {
      pending = work
      if running { return false }
      running = true
      return true
    }
    if start { queue.async { self.drain() } }
  }
  private func drain() {
    while true {
      let work = lock.withLock {
        let next = pending
        pending = nil
        if next == nil { running = false }
        return next
      }
      guard let work else { return }
      work()
    }
  }
}

final class Generation: @unchecked Sendable {
  private let lock = NSLock()
  private var value: UInt64 = 0
  func advance() -> UInt64 { lock.withLock { value &+= 1; return value } }
  func matches(_ id: UInt64) -> Bool { lock.withLock { id == value } }
}

// All gesture transitions occur on the main run loop. A native drag that
// crossed the threshold before classification keeps ownership until mouse-up.
struct Gesture<Window> {
  var id: UInt64 = 0
  private var down: CGPoint?
  private var target: (Window, CGPoint)?
  private(set) var moving = false

  mutating func begin(_ point: CGPoint, id: UInt64) {
    self = Self()
    self.id = id
    down = point
  }
  mutating func arm(_ window: Window, origin: CGPoint, id: UInt64) {
    if self.id == id && down != nil { target = (window, origin) }
  }
  mutating func drag(_ point: CGPoint) -> (Window, CGPoint)? {
    guard let down else { return nil }
    let dx = point.x - down.x, dy = point.y - down.y
    guard moving || abs(dx) + abs(dy) > 4 else { return nil }
    guard let (window, origin) = target else { self.down = nil; return nil }
    moving = true
    return (window, CGPoint(x: origin.x + dx, y: origin.y + dy))
  }
  mutating func end(_ point: CGPoint) -> (Window, CGPoint)? {
    let last = moving ? drag(point) : nil
    self = Self()
    return last
  }
}

private func attributes(_ element: AXUIElement, _ names: [String]) -> [AnyObject]? {
  var results: CFArray?
  guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &results) == .success,
        let values = results as? [AnyObject], values.count == names.count else { return nil }
  return values
}

private func geometry<T>(_ value: CFTypeRef?, _ type: AXValueType, _ initial: T) -> T? {
  guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
  let ax = value as! AXValue
  var result = initial
  guard AXValueGetType(ax) == type,
        withUnsafeMutablePointer(to: &result, { AXValueGetValue(ax, type, $0) }) else { return nil }
  return result
}

// An optional AX attribute can be genuinely absent, or it can have failed
// partway through a batch. Only an absent value may use a default.
private func absent(_ value: CFTypeRef) -> Bool {
  if CFGetTypeID(value) == CFNullGetTypeID() { return true }
  let error = geometry(value, .axError, AXError.success)
  return error == .attributeUnsupported || error == .noValue
}

private func decodedSubrole(_ value: CFTypeRef) -> String? {
  (value as? String) ?? (absent(value) ? "" : nil)
}

private func windowFrame(_ w: AXUIElement) -> CGRect? {
  guard let values = attributes(w, [kAXPositionAttribute, kAXSizeAttribute]) else { return nil }
  return rectangle(values[0], values[1])
}
private func rectangle(_ point: CFTypeRef, _ size: CFTypeRef) -> CGRect? {
  guard let p = geometry(point, .cgPoint, CGPoint.zero), let s = geometry(size, .cgSize, CGSize.zero),
        p.x.isFinite, p.y.isFinite, s.width.isFinite, s.height.isFinite, s.width > 0, s.height > 0 else { return nil }
  return CGRect(origin: p, size: s)
}

private func move(_ w: AXUIElement, to point: CGPoint) -> Bool {
  var p = point
  guard let value = AXValueCreate(.cgPoint, &p) else { return false }
  return AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, value) == .success
}

// One tracker per press. All mutation and AX readback occur on the serial
// writer. Compare in logical points to allow rounding on scaled displays.
final class ReleaseRecovery: @unchecked Sendable {
  private let start: CGRect
  private(set) var witnessedMove = false
  private(set) var finished = false
  private(set) var sampledDrag = false

  init(start: CGRect) { self.start = start }
  static func applies(to bundle: String, isChrome: Bool) -> Bool {
    isChrome || bundle == "com.tinyspeck.slackmacgap"
  }
  private func near(_ a: CGPoint, _ b: CGPoint) -> Bool {
    abs(a.x - b.x) <= 1 && abs(a.y - b.y) <= 1
  }
  private func originalSize(_ frame: CGRect) -> Bool {
    abs(frame.width - start.width) <= 1 && abs(frame.height - start.height) <= 1
  }
  func observeWrite(to requested: CGPoint, actual: CGRect?) {
    sampledDrag = true
    if let actual, originalSize(actual), !near(requested, start.origin), near(actual.origin, requested) {
      witnessedMove = true
    }
  }
  func shouldRepair(drop: CGPoint, actual: CGRect?) -> Bool {
    guard !finished else { return false }
    guard let actual, originalSize(actual), !near(drop, start.origin) else {
      finished = true
      return false
    }
    if near(actual.origin, drop) {
      witnessedMove = true
      return false
    }
    finished = true
    return witnessedMove && near(actual.origin, start.origin)
  }
}

struct Target: @unchecked Sendable {
  let window: AXUIElement
  let origin: CGPoint
  let recovery: ReleaseRecovery?
}

private func ancestry(_ element: AXUIElement) -> (String, String, AXUIElement?)? {
  // One IPC per ancestor matters when the user starts moving immediately.
  guard let values = attributes(element, [kAXRoleAttribute, kAXSubroleAttribute, kAXParentAttribute]),
        let role = values[0] as? String, let subrole = decodedSubrole(values[1]) else { return nil }
  let parent: AXUIElement?
  if CFGetTypeID(values[2]) == AXUIElementGetTypeID() { parent = (values[2] as! AXUIElement) }
  else { parent = nil }
  return (role, subrole, parent)
}

func containingWindow<Node>(_ start: Node, valid: () -> Bool, ancestryOf: (Node) -> (String, String, Node?)?) -> Node? {
  var node = start
  for _ in 0..<24 {
    guard valid(), let (role, subrole, parent) = ancestryOf(node),
          !interactiveRoles.contains(role), !interactiveRoles.contains(subrole) else { return nil }
    if role == kAXWindowRole { return node }
    // Electron can put the entire title bar in an AXWebArea. Keep walking to
    // the window so empty headers work and controls nested inside still win.
    guard let parent else { return nil }
    node = parent
  }
  return nil
}

// Scan only branches that could contain this pointer. No geometry survives
// a click, a tab layout change, a display change, or a switch of windows.
private func children(_ node: AXUIElement, limit: Int) -> [AXUIElement]? {
  var raw: CFArray?
  // Ask for one extra child to distinguish a complete list from a truncated one.
  let error = AXUIElementCopyAttributeValues(node, kAXChildrenAttribute as CFString, 0, limit + 1, &raw)
  if error == .noValue || error == .attributeUnsupported { return [] }
  if error == .illegalArgument {
    // Some providers reject index zero on an empty child array.
    var count = 0
    if AXUIElementGetAttributeValueCount(node, kAXChildrenAttribute as CFString, &count) == .success, count == 0 {
      return []
    }
  }
  guard error == .success else { return nil }
  return raw as? [AXUIElement]
}

struct ChromeNode {
  let role: String
  let subrole: String
  let bounds: CGRect?

  init(role: String, subrole: String, bounds: CGRect?) {
    self.role = role
    self.subrole = subrole
    self.bounds = bounds
  }
  init?(_ node: AXUIElement) {
    guard let values = attributes(node, [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute]),
          let role = values[0] as? String, let subrole = decodedSubrole(values[1]) else { return nil }
    self.init(role: role, subrole: subrole, bounds: rectangle(values[2], values[3]))
  }
}

enum ChromeZone { case gap, control, unknown }

func chromeZone<Node>(_ window: Node, point: CGPoint, valid: () -> Bool,
                      inspect: (Node) -> ChromeNode?, childrenOf: (Node, Int) -> [Node]?) -> ChromeZone {
  var nodes = [(window, 0)]
  var remaining = 200
  while let (node, depth) = nodes.popLast() {
    guard valid(), depth <= 16 else { return .unknown }
    remaining -= 1
    if depth > 0 {
      guard let info = inspect(node) else { return .unknown }
      if let bounds = info.bounds, !bounds.insetBy(dx: -2, dy: -2).contains(point) { continue }
      if interactiveRoles.contains(info.role) || interactiveRoles.contains(info.subrole) || info.role == "AXWebArea" {
        return info.bounds == nil ? .unknown : .control
      }
    }
    let capacity = remaining - nodes.count
    guard valid(), let children = childrenOf(node, capacity), children.count <= capacity else { return .unknown }
    nodes.append(contentsOf: children.map { ($0, depth + 1) })
  }
  return valid() ? .gap : .unknown
}

enum HitDecision {
  case draggable(Target)
  case native(String)

  var explanation: String {
    switch self {
    case .draggable: return "Eligible title band"
    case .native(let reason): return "Native handling: " + reason
    }
  }
}

final class Classifier: @unchecked Sendable {
  // Confined to the classification worker.
  private let rules = Rules()
  private let system = AXUIElementCreateSystemWide()
  private let options: Options
  init(_ options: Options) {
    self.options = options
    AXUIElementSetMessagingTimeout(system, 0.12)
  }
  static let budget = DispatchTimeInterval.milliseconds(220)

  func classify(at p: CGPoint, valid: () -> Bool) -> HitDecision {
    var hit: AXUIElement?
    guard valid(), AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &hit) == .success,
          let hit else { return .native("no accessible element at the pointer") }
    guard let window = containingWindow(hit, valid: valid, ancestryOf: ancestry) else {
      return .native("interactive control or incomplete window ancestry")
    }
    var pid: pid_t = 0
    guard AXUIElementGetPid(window, &pid) == .success, let app = NSRunningApplication(processIdentifier: pid) else {
      return .native("could not identify the owning app")
    }
    let bundle = app.bundleIdentifier ?? "", name = app.localizedName ?? ""
    let rule = rules.current().first {
      (!$0.bundle.isEmpty && $0.bundle.caseInsensitiveCompare(bundle) == .orderedSame)
        || $0.name.caseInsensitiveCompare(name) == .orderedSame
    }
    guard valid(), let values = attributes(window, [kAXPositionAttribute, kAXSizeAttribute, "AXFullScreen"]),
          let bounds = rectangle(values[0], values[1]) else { return .native("unavailable window geometry") }
    if let reason = options.exclusion(at: p, in: bounds, rule: rule) { return .native(reason) }
    if let fullScreen = values[2] as? Bool {
      if fullScreen { return .native("full-screen window") }
    } else if !absent(values[2]) { return .native("could not check full-screen state") }
    var settable = DarwinBoolean(false)
    guard valid(), AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &settable) == .success,
          settable.boolValue else { return .native("window position is unavailable or read-only") }
    let chrome = bundle == "com.google.Chrome" || bundle.hasPrefix("com.google.Chrome.") || name == "Google Chrome"
    if chrome {
      switch chromeZone(window, point: p, valid: valid, inspect: ChromeNode.init, childrenOf: children) {
      case .control: return .native("Chrome control or page content")
      case .unknown: return .native("incomplete Chrome accessibility scan")
      case .gap: break
      }
    }
    guard valid() else { return .native("classification expired") }
    let recovery = ReleaseRecovery.applies(to: bundle, isChrome: chrome) ? ReleaseRecovery(start: bounds) : nil
    return .draggable(Target(window: window, origin: bounds.origin, recovery: recovery))
  }
}

@MainActor
final class Runtime {
  let options: Options
  let classifier: Classifier
  let reader = LatestWorker("macosdragfix.classify")
  let writer = LatestWorker("macosdragfix.move")
  let generation = Generation()
  var gesture = Gesture<Target>()
  var tap: CFMachPort?

  init(_ options: Options) {
    self.options = options
    classifier = Classifier(options)
  }
  func reset() {
    _ = generation.advance()
    gesture = Gesture()
  }
  func recoverTap() {
    reset()
    if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
  }
  func send(_ target: Target, _ p: CGPoint, _ id: UInt64, final: Bool) {
    let submitted = DispatchTime.now()
    writer.submit { [generation, writer] in
      guard generation.matches(id) else { return }
      guard move(target.window, to: p) else {
        DispatchQueue.main.async { if self.generation.matches(id) { self.reset() } }
        return
      }
      guard let recovery = target.recovery, generation.matches(id) else { return }
      // A reset can beat the first post-release read. Take one sample during
      // the drag so that a real move is still distinguishable from a refused one.
      if !recovery.sampledDrag || final {
        recovery.observeWrite(to: p, actual: windowFrame(target.window))
      }
      guard final else { return }
      for delay in [40, 120, 240] {
        writer.queue.asyncAfter(deadline: submitted + .milliseconds(delay)) {
          guard generation.matches(id), !recovery.finished, .now() < submitted + .milliseconds(350) else { return }
          let observed = windowFrame(target.window)
          if recovery.shouldRepair(drop: p, actual: observed), generation.matches(id),
             .now() < submitted + .milliseconds(350) {
            _ = move(target.window, to: p)
          }
        }
      }
    }
  }
  func consume(_ type: CGEventType, at point: CGPoint, flags: CGEventFlags, clicks: Int64) -> Bool {
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
      recoverTap()
    case .leftMouseDown:
      let id = generation.advance()
      gesture = Gesture()
      guard options.admitsPress(flags: flags, clicks: clicks) else { break }
      gesture.begin(point, id: id)
      let deadline = DispatchTime.now() + Classifier.budget
      reader.submit { [generation, classifier] in
        guard case .draggable(let target) = classifier.classify(at: point, valid: { generation.matches(id) && .now() < deadline }) else { return }
        DispatchQueue.main.async {
          if .now() < deadline { self.gesture.arm(target, origin: target.origin, id: id) }
        }
      }
    case .leftMouseDragged:
      if let (target, p) = gesture.drag(point) {
        send(target, p, gesture.id, final: false)
        return true
      }
    case .leftMouseUp:
      let id = gesture.id
      if let (target, p) = gesture.end(point) { send(target, p, id, final: true) }
      else { reset() }
    default: break
    }
    return false
  }
  func run() throws {
    let mask = [CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseUp].reduce(UInt64(0)) { $0 | (1 << $1.rawValue) }
    let callback: CGEventTapCallBack = { _, type, event, context in
      // The tap's only source is explicitly attached to the main run loop.
      guard let context else { return Unmanaged.passUnretained(event) }
      let runtime = Unmanaged<Runtime>.fromOpaque(context).takeUnretainedValue()
      let point = event.location, flags = event.flags
      let clicks = event.getIntegerValueField(.mouseEventClickState)
      let consumed = MainActor.assumeIsolated { runtime.consume(type, at: point, flags: flags, clicks: clicks) }
      return consumed ? nil : Unmanaged.passUnretained(event)
    }
    guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
      throw UsageError("could not create mouse event tap. Check Accessibility for this executable")
    }
    tap = port
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    let watchdog = DispatchSource.makeTimerSource(queue: .main)
    watchdog.schedule(deadline: .now() + 2, repeating: 2)
    watchdog.setEventHandler { [self] in
      if let tap, !CGEvent.tapIsEnabled(tap: tap) { recoverTap() }
    }
    let approvalTimer = DispatchSource.makeTimerSource(queue: .main)
    approvalTimer.schedule(deadline: .now() + 30, repeating: 30)
    approvalTimer.setEventHandler {
      if !BuildApproval().allows(currentBuild()) {
        self.reset()
        CGEvent.tapEnable(tap: port, enable: false)
        CFRunLoopStop(CFRunLoopGetMain())
      }
    }
    approvalTimer.resume()
    watchdog.resume()
    logMessage("active, xoffset=\(options.x) yoffset=\(options.y) band=\(options.band), config=\(configPath)")
    withExtendedLifetime((self, watchdog, approvalTimer)) { CFRunLoopRun() }
    watchdog.cancel()
    approvalTimer.cancel()
  }
}

#if !TESTING
do {
  let options = try Options(Array(CommandLine.arguments.dropFirst()))
  let build = currentBuild(), approval = BuildApproval()
  switch options.command {
  case "help":
    print("""
    macosdragfix [--xoffset/-x N] [--yoffset/-y N] [--band/-b N] [--mod/-m ctrl+cmd]
    --enable       Approve this macOS build. Run again without options to start.
    --status       Show build approval and Accessibility status.
    --probe        After three seconds, explain the title-band hit test at the pointer.
    --dump-config  Show effective per-app rules.
    --version      Show the program version.
    """)
  case "version": print("macosdragfix 1.1.1")
  case "probe":
    guard AXIsProcessTrusted() else { throw UsageError("probe requires existing Accessibility access for this executable") }
    logMessage("Place the pointer over the spot to inspect. Sampling in three seconds.")
    Thread.sleep(forTimeInterval: 3)
    guard let point = CGEvent(source: nil)?.location else { throw UsageError("cannot sample pointer location") }
    let classifier = Classifier(options)
    let start = DispatchTime.now(), deadline = start + Classifier.budget
    let decision = classifier.classify(at: point, valid: { .now() < deadline })
    let end = DispatchTime.now()
    let ms = Double(end.uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
    let reason = end < deadline ? decision.explanation : "Native handling: classification exceeded 220 ms"
    print(String(format: "%@ (%.1f ms)", reason, ms))
  case "enable":
    try approval.enable(build)
    print("Enabled for macOS build \(build ?? "unknown").")
  case "status":
    print("Current macOS build: \(build ?? "unknown")\nApproved build: \(approval.read() ?? "none")\nWorkaround: \(approval.allows(build) ? "enabled for this build" : "disabled")\nAccessibility: \(AXIsProcessTrusted() ? "granted" : "not granted")")
  case "dump-config":
    for rule in Rules().current() {
      print("\(rule.name) bundle=\(rule.bundle.isEmpty ? "-" : rule.bundle) exclude=[\(rule.exclude.map(\.name).joined(separator: ", "))]\(rule.enabled ? "" : " disabled")")
    }
  default:
    guard approval.allows(build) else {
      logMessage("disabled for macOS build \(build ?? "unknown"). If native dragging still fails, run dragfixctl enable.")
      exit(0)
    }
    // Foreground runs and the login service must never install competing taps.
    let lockPath = approval.file.deletingLastPathComponent().appendingPathComponent("instance.lock").path
    let descriptor = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw UsageError("cannot open the instance lock") }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      if errno == EWOULDBLOCK { logMessage("another copy is already running"); exit(0) }
      throw UsageError("cannot lock the running instance")
    }
    if !FileManager.default.fileExists(atPath: configPath) {
      try Data(defaultConfig.utf8).write(to: URL(fileURLWithPath: configPath), options: .withoutOverwriting)
    }
    if !AXIsProcessTrusted() {
      _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
      logMessage("grant Accessibility to this binary, then run dragfixctl enable or restart the foreground process")
      exit(0)
    }
    try Runtime(options).run()
  }
} catch {
  logMessage(String(describing: error))
  exit(1)
}
#endif
