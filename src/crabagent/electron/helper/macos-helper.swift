// CrabAgent macOS computer-use helper (M0/M1).
// One-shot invocation: Electron writes a request JSON file (mode 0600), passes
// `--request-file <path> --secret <per-launch nonce>`; the helper validates the secret,
// executes one allowlisted command, prints one JSON response to stdout, and exits.
// Never spawns subprocesses or executes shell commands. Input commands (click/type/key/
// scroll) require the target app to be frontmost, allowlisted, and the session unlocked;
// they stay behind explicit per-task opt-in on the Electron side (M1).

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Darwin
import Foundation
import ScreenCaptureKit
import Vision

enum HelperError: Error, CustomStringConvertible {
    case badUsage(String)
    case badSecret
    case badRequest(String)
    case unknownCommand(String)
    case notImplemented(String)
    case permissionDenied(String)
    case preconditionFailed(String)

    var description: String {
        switch self {
        case .badUsage(let detail): return "usage: \(detail)"
        case .badSecret: return "bad secret"
        case .badRequest(let detail): return "bad request: \(detail)"
        case .unknownCommand(let name): return "unknown command: \(name)"
        case .notImplemented(let what): return "not implemented: \(what)"
        case .permissionDenied(let what): return "permission denied: \(what)"
        case .preconditionFailed(let what): return "precondition failed: \(what)"
        }
    }
}

let maxRequestBytes = 256 * 1024
let maxAxNodes = 300
// Chrome-sized apps exceed the display budget, but press-signature uniqueness only
// needs cheap attribute reads, so the press scan may walk deeper than the snapshot.
let maxPressScanNodes = 1600
let maxAxDepth = 8
let maxValueChars = 120
// Magic tag written into CGEvent.eventSourceUserData on every AI-synthesized event so
// the passive CGEventTap monitor can distinguish physical human input from AI actions.
let crabEventMagic: Int64 = 0x4352_4142_5F41_4901

func tagSyntheticEvent(_ event: CGEvent?) {
    event?.setIntegerValueField(.eventSourceUserData, value: crabEventMagic)
}

// MARK: - permissions

func preflightAccessibility() -> Bool {
    // Prompt-free check; requesting prompts is a user-driven settings action, not helper's job.
    return AXIsProcessTrusted()
}

func preflightScreenRecording() -> Bool {
    return CGPreflightScreenCaptureAccess()
}

func permissionsPayload() -> [String: Any] {
    let v = ProcessInfo.processInfo.operatingSystemVersion
    return [
        "accessibility": preflightAccessibility(),
        "screenRecording": preflightScreenRecording(),
        "secureInput": IsSecureEventInputEnabled(),
        "sessionLocked": !sessionUnlocked(),
        "curtainActive": CurtainController.shared.isActive,
        "bundleId": Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName,
        "osVersion": "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)",
    ]
}

// MARK: - window listing

func windowEntries() -> [[String: Any]] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var out: [[String: Any]] = []
    for entry in list.prefix(64) {
        guard let windowId = entry[kCGWindowNumber as String] as? Int,
              let pid = entry[kCGWindowOwnerPID as String] as? Int else { continue }
        let layer = entry[kCGWindowLayer as String] as? Int ?? 0
        guard layer == 0 else { continue } // normal windows only
        let owner = entry[kCGWindowOwnerName as String] as? String ?? ""
        let name = entry[kCGWindowName as String] as? String ?? ""
        let boundsRaw = entry[kCGWindowBounds as String] as? [String: Any] ?? [:]
        let bounds: [String: Any] = [
            "x": boundsRaw["X"] ?? 0, "y": boundsRaw["Y"] ?? 0,
            "width": boundsRaw["Width"] ?? 0, "height": boundsRaw["Height"] ?? 0,
        ]
        var bundleId = ""
        if let app = NSRunningApplication(processIdentifier: pid_t(pid)) {
            bundleId = app.bundleIdentifier ?? ""
        }
        out.append([
            "windowId": windowId, "pid": pid, "bundleId": bundleId,
            "owner": owner, "title": name, "bounds": bounds,
        ])
    }
    return out
}

func windowsPayload() -> [String: Any] {
    return ["windows": windowEntries()]
}

// MARK: - AX observation (M1)

func axString(_ element: AXUIElement, _ attribute: String) -> String? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
    return value as? String
}

func axFrame(_ element: AXUIElement) -> [String: Int]? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value) == .success,
          let position = value,
          AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success,
          let size = value else { return nil }
    var point = CGPoint(); var dims = CGSize()
    let positionValue = position as! AXValue
    let sizeValue = size as! AXValue
    AXValueGetValue(positionValue, .cgPoint, &point)
    AXValueGetValue(sizeValue, .cgSize, &dims)
    return ["x": Int(point.x), "y": Int(point.y), "width": Int(dims.width), "height": Int(dims.height)]
}

func axChildren(_ element: AXUIElement) -> [AXUIElement] {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
          let children = value as? [AXUIElement] else { return [] }
    return children
}

// Bounded AX tree traversal; the press scan uses a larger budget than the snapshot.
func walkAX(_ root: AXUIElement, budget: Int = maxAxNodes, depthLimit: Int = maxAxDepth, visit: (AXUIElement) -> Void) -> Bool {
    var budget = budget
    var truncated = false
    func walk(_ element: AXUIElement, _ depth: Int) {
        guard budget > 0, depth <= depthLimit else { truncated = true; return }
        budget -= 1
        visit(element)
        for child in axChildren(element) {
            if budget == 0 { truncated = true; break }
            walk(child, depth + 1)
        }
    }
    walk(root, 0)
    return truncated
}

func pressSignature(_ element: AXUIElement) -> [String: String]? {
    guard let role = axString(element, kAXRoleAttribute) else { return nil }
    let identifier = axString(element, kAXIdentifierAttribute) ?? ""
    let title = axString(element, kAXTitleAttribute) ?? ""
    let label = axString(element, kAXDescriptionAttribute) ?? ""
    guard !identifier.isEmpty || !title.isEmpty || !label.isEmpty,
          [role, identifier, title, label].allSatisfy({ $0.utf8.count <= 512 }) else { return nil }
    return ["role": role, "identifier": identifier, "title": title, "label": label,
            "subrole": axString(element, kAXSubroleAttribute) ?? ""]
}

func canPress(_ element: AXUIElement) -> Bool {
    var enabled: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabled) == .success,
          enabled as? Bool == true else { return false }
    var actions: CFArray?
    return AXUIElementCopyActionNames(element, &actions) == .success
        && (actions as? [String])?.contains(kAXPressAction) == true
}

func axNode(_ element: AXUIElement) -> [String: Any] {
    var node: [String: Any] = [:]
    if let role = axString(element, kAXRoleAttribute) { node["role"] = role }
    if let subrole = axString(element, kAXSubroleAttribute) { node["subrole"] = subrole }
    if let title = axString(element, kAXTitleAttribute), !title.isEmpty {
        node["title"] = String(title.prefix(maxValueChars))
    }
    if let label = axString(element, kAXDescriptionAttribute), !label.isEmpty {
        node["label"] = String(label.prefix(maxValueChars))
    }
    if let value = axString(element, kAXValueAttribute), !value.isEmpty {
        node["value"] = String(value.prefix(maxValueChars))
    }
    var focusedValue: CFTypeRef?
    if AXUIElementCopyAttributeValue(element, kAXFocusedAttribute as CFString, &focusedValue) == .success {
        node["focused"] = (focusedValue as? Bool) ?? false
    }
    if let frame = axFrame(element) { node["frame"] = frame }
    return node
}

// Match an AX window element to the CGWindowID by comparing position+size with the
// CGWindowList bounds (avoids private _AXUIElementGetWindow).
func axWindowElement(pid: Int, windowId: Int) -> (element: AXUIElement, frame: [String: Int])? {
    guard let entry = windowEntries().first(where: { $0["windowId"] as? Int == windowId }),
          entry["pid"] as? Int == pid, let bounds = entry["bounds"] as? [String: Any],
          let width = bounds["width"] as? Int, width > 0 else { return nil }
    let appElement = AXUIElementCreateApplication(pid_t(pid))
    let matches = axChildren(appElement).compactMap { window -> (AXUIElement, [String: Int])? in
        guard axString(window, kAXRoleAttribute) == "AXWindow", let frame = axFrame(window),
              frame["width"] == width, frame["height"] == bounds["height"] as? Int,
              frame["x"] == bounds["x"] as? Int, frame["y"] == bounds["y"] as? Int else { return nil }
        return (window, frame)
    }
    return matches.count == 1 ? matches[0] : nil
}

func observePayload(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard preflightAccessibility() else {
        return .failure(.permissionDenied("accessibility not granted"))
    }
    guard let windowId = request["windowId"] as? Int, let pid = request["pid"] as? Int else {
        return .failure(.badRequest("windowId and pid are required"))
    }
    guard let matched = axWindowElement(pid: pid, windowId: windowId) else {
        return .failure(.preconditionFailed("window not found or AX frame mismatch"))
    }
    var nodes: [[String: Any]] = []
    var signatures: [[String: String]?] = []
    var counts: [[String: String]: Int] = [:]
    // Uniqueness counts only pressable candidates: a title shared with a static
    // text or container must not invalidate a pressable button. Refs are issued
    // even when the scan truncates: observe and press walk the same deterministic
    // prefix, and the press side re-resolves uniqueness before acting.
    let truncated = walkAX(matched.element, budget: maxPressScanNodes, depthLimit: request["navOwner"] == nil ? maxAxDepth : 32, visit: { element in
        nodes.append(request["navOwner"] == nil ? axNode(element) : navNode(element, axNode(element)))
        let pressable = canPress(element)
        let signature = pressable ? pressSignature(element) : nil
        if pressable, let signature { counts[signature, default: 0] += 1 }
        signatures.append(signature)
    })
    for (index, signature) in signatures.enumerated() {
        if let signature, counts[signature] == 1 {
            nodes[index]["_pressSignature"] = signature
        }
    }
    return .success([
        "backend": "macos-ax", "windowId": windowId, "pid": pid,
        "windowFrame": matched.frame, "nodes": nodes, "truncated": truncated,
    ])
}

func performPressElement(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard preflightAccessibility() else { return .failure(.permissionDenied("accessibility not granted")) }
    guard let windowId = request["windowId"] as? Int, let pid = request["pid"] as? Int,
          let signature = request["signature"] as? [String: String] else {
        return .failure(.badRequest("windowId, pid and signature are required"))
    }
    let backgroundMode = (request["background"] as? Bool) == true && (request["command"] as? String != "nav_commit")
    if backgroundMode {
        if case .failure(let error) = backgroundInputPreconditions(request, windowId: windowId, pid: pid) {
            return .failure(error)
        }
    } else {
        if case .failure(let error) = inputPreconditions(request) { return .failure(error) }
    }
    guard let matched = axWindowElement(pid: pid, windowId: windowId) else {
        return .failure(.preconditionFailed("STALE_OBSERVATION: target window not uniquely resolved"))
    }
    var matches: [AXUIElement] = []
    let incompleteScan = walkAX(matched.element, budget: maxPressScanNodes, depthLimit: request["navOwner"] == nil ? maxAxDepth : 32, visit: { element in
        if pressSignature(element) == signature { matches.append(element) }
    })
    guard (!incompleteScan || request["command"] as? String != "nav_commit"), matches.count == 1, let target = matches.first, canPress(target) else {
        return .failure(.preconditionFailed("STALE_OBSERVATION: element unavailable or ambiguous"))
    }
    if backgroundMode {
        if case .failure(let error) = backgroundInputPreconditions(request, windowId: windowId, pid: pid) {
            return .failure(error)
        }
    } else {
        if case .failure(let error) = inputPreconditions(request) { return .failure(error) }
        let app = AXUIElementCreateApplication(pid_t(pid))
        var focusedWindow: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
              let focusedWindow, CFEqual(focusedWindow, matched.element) else {
            return .failure(.preconditionFailed("STALE_OBSERVATION: target window does not have focus"))
        }
    }
    if request["command"] as? String == "nav_commit" {
        guard let f=NavStore.shared.get(request), let bounds=axFrame(target),
              matched.frame == request["expectedFrame"] as? [String:Int],
              f.index.nodes.contains(where: { $0["_pressSignature"] as? [String:String] == signature && $0["frame"] as? [String:Int] == bounds }),
              let x=bounds["x"],let y=bounds["y"],let w=bounds["width"],let h=bounds["height"],
              navVisible(windowId, CGPoint(x:x+w/2,y:y+h/2)), !TakeoverState.shared.isTriggered,
              TakeoverMonitor.shared.available, !IsSecureEventInputEnabled(), sessionUnlocked(),
              NavStore.shared.active(f) else { return .failure(.preconditionFailed("STALE_OBSERVATION")) }
    }
    let result = AXUIElementPerformAction(target, kAXPressAction as CFString)
    guard result == .success else {
        if backgroundMode {
            return .failure(.preconditionFailed("BACKGROUND_AX_UNSUPPORTED: AXPress returned \(result.rawValue) in background; retry with foreground activation"))
        }
        return .failure(.preconditionFailed("OUTCOME_UNKNOWN: AXPress returned \(result.rawValue); observe before retrying"))
    }
    return .success(["pressed": true, "background": backgroundMode])
}

func performSetValue(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard preflightAccessibility() else { return .failure(.permissionDenied("accessibility not granted")) }
    guard let windowId = request["windowId"] as? Int, let pid = request["pid"] as? Int,
          let signature = request["signature"] as? [String: String],
          let text = request["value"] as? String, text.utf8.count <= 10_000 else {
        return .failure(.badRequest("windowId, pid, signature and value (<=10000 bytes) are required"))
    }
    let backgroundMode = (request["background"] as? Bool) ?? true
    if backgroundMode {
        if case .failure(let error) = backgroundInputPreconditions(request, windowId: windowId, pid: pid) {
            return .failure(error)
        }
    } else {
        if case .failure(let error) = inputPreconditions(request) { return .failure(error) }
    }
    guard let matched = axWindowElement(pid: pid, windowId: windowId) else {
        return .failure(.preconditionFailed("STALE_OBSERVATION: target window not uniquely resolved"))
    }
    var matches: [AXUIElement] = []
    _ = walkAX(matched.element, budget: maxPressScanNodes, depthLimit: maxAxDepth, visit: { element in
        if pressSignature(element) == signature { matches.append(element) }
    })
    guard matches.count == 1, let target = matches.first else {
        return .failure(.preconditionFailed("STALE_OBSERVATION: element unavailable or ambiguous"))
    }
    var settable: DarwinBoolean = false
    guard AXUIElementIsAttributeSettable(target, kAXValueAttribute as CFString, &settable) == .success, settable.boolValue else {
        return .failure(.preconditionFailed("BACKGROUND_AX_UNSUPPORTED: element value attribute is not directly settable"))
    }
    let err = AXUIElementSetAttributeValue(target, kAXValueAttribute as CFString, text as CFTypeRef)
    guard err == .success else {
        return .failure(.preconditionFailed("BACKGROUND_AX_UNSUPPORTED: AXSetValue returned \(err.rawValue)"))
    }
    return .success(["set": true, "length": text.count, "background": backgroundMode])
}

// Thread-safe NDJSON stdout writer shared between one-shot, daemon responses, and async events.
let stdoutLock = NSLock()
func respond(_ payload: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: payload),
          let line = String(data: data, encoding: .utf8) else { return }
    stdoutLock.lock()
    defer { stdoutLock.unlock() }
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

// Shared takeover state (wired to CGEventTap in daemon mode for mouse-move / double-Esc abort).
final class TakeoverState: @unchecked Sendable {
    static let shared = TakeoverState()
    private let lock = NSLock()
    private var armed = false
    private var triggered = false
    private var reason = ""
    private var lastSyntheticTime: Double = 0
    private var anchorPoint: CGPoint? = nil
    private var lastEscTime: Double = 0
    private var isDaemonMode = false

    var isDaemon: Bool { lock.lock(); defer { lock.unlock() }; return isDaemonMode }
    var isArmed: Bool { lock.lock(); defer { lock.unlock() }; return armed }
    var isTriggered: Bool { lock.lock(); defer { lock.unlock() }; return triggered }
    var triggerReason: String { lock.lock(); defer { lock.unlock() }; return reason }

    func setDaemonMode(_ enabled: Bool) {
        lock.lock()
        isDaemonMode = enabled
        lock.unlock()
    }

    func noteSyntheticEvent(at point: CGPoint? = nil) {
        lock.lock()
        lastSyntheticTime = ProcessInfo.processInfo.systemUptime
        if let point { anchorPoint = point }
        lock.unlock()
    }

    func isRecentSyntheticMouseMove(at point: CGPoint, threshold: Double = 12.0) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastSyntheticTime < 0.09 {
            anchorPoint = point
            return true
        }
        guard let anchor = anchorPoint else {
            anchorPoint = point
            return true
        }
        return hypot(point.x - anchor.x, point.y - anchor.y) < threshold
    }

    func arm() {
        lock.lock()
        armed = true
        triggered = false
        reason = ""
        anchorPoint = nil
        lock.unlock()
    }

    func disarm() {
        lock.lock()
        armed = false
        anchorPoint = nil
        lock.unlock()
    }

    func reset() {
        lock.lock()
        triggered = false
        reason = ""
        anchorPoint = nil
        lock.unlock()
    }

    func trigger(_ why: String) -> Bool {
        lock.lock()
        let wasArmed = armed
        let already = triggered
        if wasArmed && !already {
            triggered = true
            reason = why
            armed = false
        }
        lock.unlock()
        return wasArmed && !already
    }

    func handlePhysicalMouseMove(_ point: CGPoint) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard armed && !triggered else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        // Ignore OS-coalesced mouseMoved notifications right after an AI-synthesized move.
        if now - lastSyntheticTime < 0.09 {
            anchorPoint = point
            return false
        }
        guard let anchor = anchorPoint else {
            anchorPoint = point
            return false
        }
        if hypot(point.x - anchor.x, point.y - anchor.y) >= 32.0 {
            triggered = true
            reason = "mouse_move"
            armed = false
            return true
        }
        return false
    }

    func handlePhysicalClick() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard armed && !triggered else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastSyntheticTime < 0.09 { return false }
        triggered = true
        reason = "mouse_click"
        armed = false
        return true
    }

    func handlePhysicalEsc() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        let isDouble = (now - lastEscTime) <= 0.65
        lastEscTime = now
        if isDouble && !triggered {
            triggered = true
            reason = "double_esc"
            armed = false
            return true
        }
        return false
    }
}

// MARK: - Transparent click-through HUD overlay (daemon mode)

struct OverlayAnnotation {
    let kind: String // "box" | "circle" | "highlight" | "text" | "card"
    let rect: CGRect // top-left global screen points
    let label: String
    let title: String
    let body: String
    let bullets: [String]
    let footer: String
    let colorName: String
}

func overlayPalette(_ name: String) -> (stroke: NSColor, fill: NSColor, badge: NSColor, footerBg: NSColor, footerText: NSColor) {
    switch name.lowercased() {
    case "orange", "amber", "warn", "warning":
        return (
            NSColor(calibratedRed: 0.92, green: 0.35, blue: 0.05, alpha: 0.92),
            NSColor(calibratedRed: 0.98, green: 0.45, blue: 0.09, alpha: 0.09),
            NSColor(calibratedRed: 0.85, green: 0.30, blue: 0.04, alpha: 0.94),
            NSColor(calibratedRed: 1.0, green: 0.95, blue: 0.88, alpha: 0.95),
            NSColor(calibratedRed: 0.68, green: 0.24, blue: 0.03, alpha: 1.0)
        )
    case "green", "success":
        return (
            NSColor(calibratedRed: 0.09, green: 0.64, blue: 0.29, alpha: 0.92),
            NSColor(calibratedRed: 0.13, green: 0.77, blue: 0.37, alpha: 0.09),
            NSColor(calibratedRed: 0.08, green: 0.52, blue: 0.24, alpha: 0.94),
            NSColor(calibratedRed: 0.91, green: 0.99, blue: 0.94, alpha: 0.95),
            NSColor(calibratedRed: 0.07, green: 0.42, blue: 0.19, alpha: 1.0)
        )
    case "red", "danger", "error":
        return (
            NSColor(calibratedRed: 0.86, green: 0.15, blue: 0.15, alpha: 0.92),
            NSColor(calibratedRed: 0.94, green: 0.27, blue: 0.27, alpha: 0.09),
            NSColor(calibratedRed: 0.75, green: 0.11, blue: 0.11, alpha: 0.94),
            NSColor(calibratedRed: 1.0, green: 0.93, blue: 0.93, alpha: 0.95),
            NSColor(calibratedRed: 0.65, green: 0.10, blue: 0.10, alpha: 1.0)
        )
    case "purple", "violet":
        return (
            NSColor(calibratedRed: 0.49, green: 0.23, blue: 0.93, alpha: 0.92),
            NSColor(calibratedRed: 0.55, green: 0.36, blue: 0.96, alpha: 0.09),
            NSColor(calibratedRed: 0.43, green: 0.16, blue: 0.85, alpha: 0.94),
            NSColor(calibratedRed: 0.95, green: 0.92, blue: 1.0, alpha: 0.95),
            NSColor(calibratedRed: 0.36, green: 0.13, blue: 0.71, alpha: 1.0)
        )
    case "neutral", "gray", "slate":
        return (
            NSColor(calibratedRed: 0.28, green: 0.33, blue: 0.41, alpha: 0.90),
            NSColor(calibratedRed: 0.39, green: 0.45, blue: 0.55, alpha: 0.08),
            NSColor(calibratedRed: 0.15, green: 0.19, blue: 0.25, alpha: 0.92),
            NSColor(calibratedRed: 0.95, green: 0.96, blue: 0.98, alpha: 0.96),
            NSColor(calibratedRed: 0.20, green: 0.25, blue: 0.33, alpha: 1.0)
        )
    default: // blue
        return (
            NSColor(calibratedRed: 0.15, green: 0.39, blue: 0.92, alpha: 0.90),
            NSColor(calibratedRed: 0.23, green: 0.51, blue: 0.96, alpha: 0.08),
            NSColor(calibratedRed: 0.11, green: 0.31, blue: 0.85, alpha: 0.92),
            NSColor(calibratedRed: 0.93, green: 0.96, blue: 1.0, alpha: 0.96),
            NSColor(calibratedRed: 0.12, green: 0.25, blue: 0.69, alpha: 1.0)
        )
    }
}

final class OverlayCanvasView: NSView {
    var screenOriginCG: CGPoint = .zero
    var borderRect: CGRect? = nil
    var borderBanner: String = ""
    var ripplePoint: CGPoint? = nil
    var rippleLabel: String = ""
    var annotations: [OverlayAnnotation] = []

    override var isFlipped: Bool { true }

    private func localPoint(_ cgPt: CGPoint) -> CGPoint {
        CGPoint(x: cgPt.x - screenOriginCG.x, y: cgPt.y - screenOriginCG.y)
    }

    private func localRect(_ cgRect: CGRect) -> CGRect {
        CGRect(x: cgRect.origin.x - screenOriginCG.x, y: cgRect.origin.y - screenOriginCG.y,
               width: cgRect.width, height: cgRect.height)
    }

    private func measureText(_ text: String, font: NSFont, color: NSColor, width: CGFloat, lineSpacing: CGFloat = 3.5) -> (NSAttributedString, CGFloat) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.lineBreakMode = .byWordWrapping
        let attr = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style,
        ])
        let rect = attr.boundingRect(with: CGSize(width: max(40, width), height: 2000),
                                     options: [.usesLineFragmentOrigin, .usesFontLeading])
        return (attr, ceil(rect.height))
    }

    private func drawSummaryCard(_ item: OverlayAnnotation, in rawRect: CGRect) {
        let palette = overlayPalette(item.colorName)
        let cardW = max(220, min(440, rawRect.width >= 160 ? rawRect.width : 304))
        let padX: CGFloat = 16
        let padTop: CGFloat = 15
        let padBottom: CGFloat = 12
        let innerW = cardW - padX * 2

        let titleText = !item.title.isEmpty ? item.title : item.label
        let titleFont = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        let bodyFont = NSFont.systemFont(ofSize: 12.0, weight: .regular)
        let footerFont = NSFont.systemFont(ofSize: 11.0, weight: .medium)
        let hintFont = NSFont.systemFont(ofSize: 9.5, weight: .regular)

        let titleColor = NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.16, alpha: 1.0)
        let bodyColor = NSColor(calibratedRed: 0.18, green: 0.23, blue: 0.31, alpha: 1.0)
        let hintColor = NSColor(calibratedRed: 0.55, green: 0.60, blue: 0.68, alpha: 0.9)

        var yCursor: CGFloat = padTop + 3 // 3pt top accent bar
        var titleBlock: (NSAttributedString, CGFloat)? = nil
        if !titleText.isEmpty {
            let m = measureText(titleText, font: titleFont, color: titleColor, width: innerW - 14, lineSpacing: 2.5)
            titleBlock = m
            yCursor += m.1 + 10
        }

        var bodyBlock: (NSAttributedString, CGFloat)? = nil
        if !item.body.isEmpty {
            let m = measureText(item.body, font: bodyFont, color: bodyColor, width: innerW, lineSpacing: 4.0)
            bodyBlock = m
            yCursor += m.1 + (item.bullets.isEmpty ? 8 : 10)
        }

        var bulletBlocks: [(NSAttributedString, CGFloat)] = []
        for bullet in item.bullets {
            let m = measureText(bullet, font: bodyFont, color: bodyColor, width: innerW - 14, lineSpacing: 3.5)
            bulletBlocks.append(m)
            yCursor += m.1 + 6
        }
        if !bulletBlocks.isEmpty { yCursor += 4 }

        var footerBlock: (NSAttributedString, CGFloat)? = nil
        if !item.footer.isEmpty {
            let m = measureText(item.footer, font: footerFont, color: palette.footerText, width: innerW - 18, lineSpacing: 2.5)
            footerBlock = m
            yCursor += m.1 + 14 + 6
        }

        yCursor += 14 + padBottom // bottom hint row
        let cardH = max(84, yCursor)

        // Clamp cleanly inside canvas bounds with 14pt margin so card is never cut off.
        let maxX = max(14, bounds.width - cardW - 14)
        let maxY = max(14, bounds.height - cardH - 14)
        let cx = max(14, min(maxX, rawRect.origin.x))
        let cy = max(14, min(maxY, rawRect.origin.y))
        let cardRect = CGRect(x: cx, y: cy, width: cardW, height: cardH)

        // Soft floating shadow + frosted surface.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: 0.16)
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -5)
        shadow.set()
        let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: 12, yRadius: 12)
        NSColor(calibratedRed: 0.99, green: 0.99, blue: 1.0, alpha: 0.96).setFill()
        bgPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Top accent bar clipped inside rounded card.
        NSGraphicsContext.saveGraphicsState()
        bgPath.addClip()
        palette.stroke.setFill()
        NSBezierPath(rect: CGRect(x: cardRect.minX, y: cardRect.minY, width: cardRect.width, height: 3.5)).fill()
        NSGraphicsContext.restoreGraphicsState()

        // Crisp hairline border.
        NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.11).setStroke()
        bgPath.lineWidth = 1.0
        bgPath.stroke()

        // Render content top-to-bottom.
        var curY = cardRect.minY + padTop + 3
        if let tb = titleBlock {
            let dotRect = CGRect(x: cardRect.minX + padX, y: curY + 5, width: 7, height: 7)
            palette.stroke.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            tb.0.draw(in: CGRect(x: cardRect.minX + padX + 13, y: curY, width: innerW - 13, height: tb.1 + 4))
            curY += tb.1 + 7
            NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.07).setFill()
            NSBezierPath(rect: CGRect(x: cardRect.minX + padX, y: curY, width: innerW, height: 1)).fill()
            curY += 8
        }

        if let bb = bodyBlock {
            bb.0.draw(in: CGRect(x: cardRect.minX + padX, y: curY, width: innerW, height: bb.1 + 4))
            curY += bb.1 + (bulletBlocks.isEmpty ? 8 : 10)
        }

        for b in bulletBlocks {
            let dot = CGRect(x: cardRect.minX + padX + 2, y: curY + 5.5, width: 5, height: 5)
            palette.stroke.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: dot).fill()
            b.0.draw(in: CGRect(x: cardRect.minX + padX + 14, y: curY, width: innerW - 14, height: b.1 + 4))
            curY += b.1 + 6
        }
        if !bulletBlocks.isEmpty { curY += 2 }

        if let fb = footerBlock {
            let fRect = CGRect(x: cardRect.minX + padX, y: curY, width: innerW, height: fb.1 + 12)
            palette.footerBg.setFill()
            NSBezierPath(roundedRect: fRect, xRadius: 7, yRadius: 7).fill()
            fb.0.draw(in: CGRect(x: fRect.minX + 9, y: fRect.minY + 6, width: innerW - 18, height: fb.1 + 4))
            curY = fRect.maxY + 6
        }

        let hint = "双击 Esc 清除" as NSString
        let hAttrs: [NSAttributedString.Key: Any] = [.font: hintFont, .foregroundColor: hintColor]
        let hSize = hint.size(withAttributes: hAttrs)
        hint.draw(at: CGPoint(x: cardRect.maxX - padX - hSize.width, y: cardRect.maxY - padBottom - hSize.height + 2), withAttributes: hAttrs)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        if let b = borderRect {
            let r = localRect(b)
            let glow = NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.16, alpha: 0.25)
            glow.setStroke()
            let outer = NSBezierPath(roundedRect: r.insetBy(dx: -2, dy: -2), xRadius: 10, yRadius: 10)
            outer.lineWidth = 6
            outer.stroke()

            let accent = NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.16, alpha: 0.88)
            accent.setStroke()
            let inner = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
            inner.lineWidth = 2.5
            inner.stroke()

            if !borderBanner.isEmpty {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: NSColor.white,
                ]
                let ns = borderBanner as NSString
                let sz = ns.size(withAttributes: attrs)
                let pillW = sz.width + 18
                let pillH = sz.height + 8
                let pillRect = CGRect(x: r.midX - pillW / 2, y: max(6, r.minY + 6), width: pillW, height: pillH)
                NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 0.86).setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: pillH / 2, yRadius: pillH / 2).fill()
                accent.setStroke()
                let pillStroke = NSBezierPath(roundedRect: pillRect, xRadius: pillH / 2, yRadius: pillH / 2)
                pillStroke.lineWidth = 1
                pillStroke.stroke()
                ns.draw(at: CGPoint(x: pillRect.minX + 9, y: pillRect.minY + 4), withAttributes: attrs)
            }
        }

        if let rp = ripplePoint {
            let p = localPoint(rp)
            let radius: CGFloat = 18
            let ringRect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
            NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.12, alpha: 0.22).setFill()
            NSBezierPath(ovalIn: ringRect).fill()
            NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.12, alpha: 0.95).setStroke()
            let ring = NSBezierPath(ovalIn: ringRect)
            ring.lineWidth = 2.5
            ring.stroke()

            let dot = CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)
            NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.12, alpha: 1.0).setFill()
            NSBezierPath(ovalIn: dot).fill()

            if !rippleLabel.isEmpty {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                    .foregroundColor: NSColor.white,
                ]
                let ns = rippleLabel as NSString
                let sz = ns.size(withAttributes: attrs)
                let box = CGRect(x: p.x + 14, y: p.y - sz.height / 2 - 3, width: sz.width + 12, height: sz.height + 6)
                NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.12, alpha: 0.92).setFill()
                NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
                ns.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 3), withAttributes: attrs)
            }
        }

        // Track drawn boxes and badges for smart collision avoidance.
        var placedBadges: [CGRect] = []
        var drawnBoxes: [CGRect] = []

        // First pass: draw boxes/circles/highlights, collecting shapes.
        for item in annotations where item.kind != "card" && item.kind != "text" {
            let r = localRect(item.rect)
            let palette = overlayPalette(item.colorName)
            drawnBoxes.append(r)
            if item.kind == "circle" {
                let path = NSBezierPath(ovalIn: r)
                palette.fill.setFill()
                path.fill()
                palette.stroke.setStroke()
                path.lineWidth = 2.2
                path.stroke()
            } else if item.kind == "highlight" {
                let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
                palette.stroke.withAlphaComponent(0.18).setFill()
                path.fill()
                // Crisp bottom accent underline
                let line = NSBezierPath()
                line.move(to: CGPoint(x: r.minX + 2, y: r.maxY))
                line.line(to: CGPoint(x: r.maxX - 2, y: r.maxY))
                palette.stroke.setStroke()
                line.lineWidth = 2.5
                line.stroke()
            } else { // "box"
                let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
                palette.fill.setFill()
                path.fill()
                palette.stroke.setStroke()
                path.lineWidth = 2.0
                path.stroke()
            }
        }

        // Second pass: draw non-overlapping compact label badges for boxes/circles/highlights.
        for item in annotations where item.kind != "card" && item.kind != "text" && !item.label.isEmpty {
            let r = localRect(item.rect)
            let palette = overlayPalette(item.colorName)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let ns = item.label as NSString
            let sz = ns.size(withAttributes: attrs)
            let pw = sz.width + 18
            let ph = sz.height + 6

            // Candidate slots in priority order: above-left, above-right, right-side, bottom-right, bottom-left.
            let candidates: [CGRect] = [
                CGRect(x: r.minX, y: r.minY - ph - 4, width: pw, height: ph),
                CGRect(x: r.maxX - pw, y: r.minY - ph - 4, width: pw, height: ph),
                CGRect(x: r.maxX + 6, y: r.minY, width: pw, height: ph),
                CGRect(x: r.maxX - pw, y: r.maxY + 4, width: pw, height: ph),
                CGRect(x: r.minX, y: r.maxY + 4, width: pw, height: ph),
            ]
            var chosen = candidates[0]
            for cand in candidates {
                let clamped = CGRect(
                    x: max(6, min(bounds.width - pw - 6, cand.origin.x)),
                    y: max(6, min(bounds.height - ph - 6, cand.origin.y)),
                    width: pw, height: ph
                )
                let hitsBadge = placedBadges.contains(where: { $0.insetBy(dx: -2, dy: -2).intersects(clamped) })
                let hitsOtherBox = drawnBoxes.contains(where: { $0 != r && $0.intersects(clamped) })
                if !hitsBadge && !hitsOtherBox {
                    chosen = clamped
                    break
                }
            }
            // Final clamp + vertical nudge if still overlapping an existing badge.
            chosen.origin.x = max(6, min(bounds.width - pw - 6, chosen.origin.x))
            chosen.origin.y = max(6, min(bounds.height - ph - 6, chosen.origin.y))
            var tries = 0
            while placedBadges.contains(where: { $0.insetBy(dx: -2, dy: -2).intersects(chosen) }) && tries < 6 {
                chosen.origin.y = max(6, chosen.origin.y - ph - 3)
                tries += 1
            }
            placedBadges.append(chosen)

            // Sleek dark translucent pill with colored status dot (clean & readable on any background).
            NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.15, alpha: 0.88).setFill()
            NSBezierPath(roundedRect: chosen, xRadius: 5, yRadius: 5).fill()
            palette.stroke.setFill()
            NSBezierPath(ovalIn: CGRect(x: chosen.minX + 6, y: chosen.midY - 3, width: 6, height: 6)).fill()
            ns.draw(at: CGPoint(x: chosen.minX + 15, y: chosen.minY + 3), withAttributes: attrs)
        }

        // Third pass: draw standalone wrapped text callouts and full summary cards.
        for item in annotations {
            let r = localRect(item.rect)
            if item.kind == "card" {
                drawSummaryCard(item, in: r)
            } else if item.kind == "text" {
                let text = !item.body.isEmpty ? item.body : (!item.title.isEmpty ? item.title : item.label)
                if text.isEmpty { continue }
                let palette = overlayPalette(item.colorName)
                let maxW = max(160, min(340, r.width >= 120 ? r.width : 260))
                let font = NSFont.systemFont(ofSize: 12, weight: .medium)
                let (attr, h) = measureText(text, font: font, color: NSColor(calibratedRed: 0.09, green: 0.12, blue: 0.18, alpha: 1.0), width: maxW - 22, lineSpacing: 3)
                let w = min(maxW, ceil(attr.size().width) + 24)
                let box = CGRect(
                    x: max(10, min(bounds.width - w - 10, r.minX)),
                    y: max(10, min(bounds.height - h - 22, r.minY)),
                    width: w, height: h + 14
                )
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.12)
                shadow.shadowBlurRadius = 10
                shadow.shadowOffset = NSSize(width: 0, height: -3)
                shadow.set()
                NSColor(calibratedRed: 0.99, green: 0.99, blue: 1.0, alpha: 0.95).setFill()
                NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
                NSGraphicsContext.restoreGraphicsState()
                palette.stroke.withAlphaComponent(0.75).setStroke()
                let stroke = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
                stroke.lineWidth = 1.2
                stroke.stroke()
                attr.draw(in: CGRect(x: box.minX + 11, y: box.minY + 7, width: w - 22, height: h + 4))
            }
        }
    }
}

final class NoConstrainOverlayWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }
}

final class OverlayController: @unchecked Sendable {
    static let shared = OverlayController()
    private struct ScreenPane {
        let window: NSWindow
        let view: OverlayCanvasView
        var cgFrame: CGRect
    }
    private var panes: [ScreenPane] = []
    private var currentBorderRect: CGRect? = nil
    private var currentBorderBanner: String = ""
    private var currentRipplePoint: CGPoint? = nil
    private var currentRippleLabel: String = ""
    private var currentAnnotations: [OverlayAnnotation] = []
    private var borderClearWork: DispatchWorkItem?
    private var rippleClearWork: DispatchWorkItem?
    private var annotateClearWork: DispatchWorkItem?

    private func screenSpecs() -> [(appKitFrame: CGRect, cgFrame: CGRect)] {
        let displays = NSScreen.screens
        guard let primary = displays.first else {
            let b = CGDisplayBounds(CGMainDisplayID())
            return [(b, b)]
        }
        let primaryH = primary.frame.height
        return displays.map { screen in
            let f = screen.frame
            let cg = CGRect(x: f.origin.x, y: primaryH - f.origin.y - f.height, width: f.width, height: f.height)
            return (f, cg)
        }
    }

    // Maintain one borderless, non-constrained NSWindow per physical NSScreen so multi-monitor
    // setups with differing Retina scales and macOS "Displays have separate Spaces" render with
    // exact 1:1 coordinate fidelity and never get clipped or shifted below the menu bar.
    private func ensurePanesOnMain() {
        let specs = screenSpecs()
        if panes.count == specs.count {
            var matched = true
            for i in 0..<specs.count {
                if panes[i].window.frame != specs[i].appKitFrame || panes[i].cgFrame != specs[i].cgFrame {
                    matched = false
                    break
                }
            }
            if matched { return }
        }
        for pane in panes { pane.window.orderOut(nil) }
        panes = specs.map { spec in
            let win = NoConstrainOverlayWindow(
                contentRect: spec.appKitFrame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.ignoresMouseEvents = true
            win.level = .floating
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
            let view = OverlayCanvasView(frame: NSRect(origin: .zero, size: spec.appKitFrame.size))
            view.screenOriginCG = spec.cgFrame.origin
            win.contentView = view
            return ScreenPane(window: win, view: view, cgFrame: spec.cgFrame)
        }
    }

    private func syncVisibilityOnMain() {
        ensurePanesOnMain()
        for pane in panes {
            let cg = pane.cgFrame
            let view = pane.view
            if let b = currentBorderRect, b.intersects(cg) {
                view.borderRect = b
                view.borderBanner = currentBorderBanner
            } else {
                view.borderRect = nil
                view.borderBanner = ""
            }
            if let rp = currentRipplePoint, cg.contains(rp) {
                view.ripplePoint = rp
                view.rippleLabel = currentRippleLabel
            } else {
                view.ripplePoint = nil
                view.rippleLabel = ""
            }
            view.annotations = currentAnnotations.filter { item in
                if item.kind == "card" || item.kind == "text" {
                    // Render cards/callouts strictly on the display containing their anchor point.
                    return cg.contains(item.rect.origin) || (cg.intersects(item.rect) && !panes.contains(where: { $0.cgFrame.contains(item.rect.origin) }))
                }
                return item.rect.intersects(cg)
            }
            let hasContent = view.borderRect != nil || view.ripplePoint != nil || !view.annotations.isEmpty
            if hasContent {
                view.needsDisplay = true
                pane.window.orderFrontRegardless()
            } else {
                pane.window.orderOut(nil)
            }
        }
    }

    func showBorder(rect: CGRect, banner: String = "CrabAgent 控制中 · 移动鼠标或双击 Esc 接管", ttlSeconds: Double = 15.0) {
        guard TakeoverState.shared.isDaemon, !CurtainController.shared.isActive else { return }
        DispatchQueue.main.async {
            self.currentBorderRect = rect
            self.currentBorderBanner = banner
            self.syncVisibilityOnMain()
            self.borderClearWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.currentBorderRect = nil
                self?.currentBorderBanner = ""
                self?.syncVisibilityOnMain()
            }
            self.borderClearWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(1.0, min(60.0, ttlSeconds)), execute: work)
        }
    }

    func showRipple(at point: CGPoint, label: String = "", durationSeconds: Double = 0.35) {
        guard TakeoverState.shared.isDaemon, !CurtainController.shared.isActive else { return }
        DispatchQueue.main.async {
            self.currentRipplePoint = point
            self.currentRippleLabel = label
            self.syncVisibilityOnMain()
            self.rippleClearWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.currentRipplePoint = nil
                self?.currentRippleLabel = ""
                self?.syncVisibilityOnMain()
            }
            self.rippleClearWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.15, min(2.0, durationSeconds)), execute: work)
        }
    }

    func showAnnotations(_ items: [OverlayAnnotation], ttlSeconds: Double = 15.0) {
        guard TakeoverState.shared.isDaemon, !CurtainController.shared.isActive else { return }
        DispatchQueue.main.async {
            self.currentAnnotations = items
            self.syncVisibilityOnMain()
            self.annotateClearWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.currentAnnotations = []
                self?.syncVisibilityOnMain()
            }
            self.annotateClearWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(1.0, min(120.0, ttlSeconds)), execute: work)
        }
    }

    func clearAll() {
        guard TakeoverState.shared.isDaemon else { return }
        DispatchQueue.main.async {
            self.borderClearWork?.cancel()
            self.rippleClearWork?.cancel()
            self.annotateClearWork?.cancel()
            self.currentBorderRect = nil
            self.currentBorderBanner = ""
            self.currentRipplePoint = nil
            self.currentRippleLabel = ""
            self.currentAnnotations = []
            self.syncVisibilityOnMain()
        }
    }
}

// MARK: - Privacy Curtain (M2): opaque multi-display shield + active .defaultTap input guard + instant lock

let curtainDeniedBundles: Set<String> = [
    "com.apple.Terminal",
    "com.googlecode.iterm2",
    "dev.warp.Warp-Stable",
    "net.kovidgoyal.kitty",
    "org.alacritty",
    "com.apple.systempreferences",
    "com.apple.keychainaccess",
    "com.crabagent.desktop",
]

func lockScreenImmediately() -> Bool {
    typealias SACLockScreenFn = @convention(c) () -> Void
    if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY) {
        defer { dlclose(handle) }
        if let sym = dlsym(handle, "SACLockScreenImmediate") {
            let fn = unsafeBitCast(sym, to: SACLockScreenFn.self)
            fn()
            return true
        }
    }
    // Fallback: synthesize Ctrl+Cmd+Q (system Lock Screen shortcut).
    if let down = CGEvent(keyboardEventSource: nil, virtualKey: UInt16(kVK_ANSI_Q), keyDown: true),
       let up = CGEvent(keyboardEventSource: nil, virtualKey: UInt16(kVK_ANSI_Q), keyDown: false) {
        down.flags = [.maskControl, .maskCommand]
        up.flags = [.maskControl, .maskCommand]
        tagSyntheticEvent(down)
        tagSyntheticEvent(up)
        down.post(tap: .cghidEventTap)
        usleep(20_000)
        up.post(tap: .cghidEventTap)
        return true
    }
    return false
}

final class CurtainCanvasView: NSView {
    var headline: String = "CrabAgent 正在隐私挂机执行任务"
    var subtitle: String = "触碰任意按键或移动鼠标将立即中止任务并锁定 Mac"
    var statusText: String = ""

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.045, green: 0.055, blue: 0.075, alpha: 1.0).setFill()
        bounds.fill()

        let cx = bounds.midX
        let cy = bounds.midY

        let badgeSize: CGFloat = 56
        let badgeRect = NSRect(x: cx - badgeSize / 2, y: cy + 54, width: badgeSize, height: badgeSize)
        let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: 16, yRadius: 16)
        NSColor(calibratedRed: 0.14, green: 0.22, blue: 0.36, alpha: 0.9).setFill()
        badgePath.fill()
        NSColor(calibratedRed: 0.36, green: 0.58, blue: 0.96, alpha: 0.45).setStroke()
        badgePath.lineWidth = 1.5
        badgePath.stroke()

        let iconParagraph = NSMutableParagraphStyle()
        iconParagraph.alignment = .center
        let iconAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 28, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: iconParagraph,
        ]
        NSString(string: "🦀").draw(in: NSRect(x: badgeRect.minX, y: badgeRect.minY + 11, width: badgeSize, height: 36), withAttributes: iconAttrs)

        let titleParagraph = NSMutableParagraphStyle()
        titleParagraph.alignment = .center
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: NSColor(calibratedWhite: 0.95, alpha: 1.0),
            .paragraphStyle: titleParagraph,
        ]
        NSString(string: headline).draw(in: NSRect(x: cx - 340, y: cy + 6, width: 680, height: 34), withAttributes: titleAttrs)

        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .regular),
            .foregroundColor: NSColor(calibratedWhite: 0.65, alpha: 1.0),
            .paragraphStyle: titleParagraph,
        ]
        NSString(string: subtitle).draw(in: NSRect(x: cx - 360, y: cy - 28, width: 720, height: 24), withAttributes: subAttrs)

        if !statusText.isEmpty {
            let statusAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor(calibratedWhite: 0.50, alpha: 1.0),
                .paragraphStyle: titleParagraph,
            ]
            NSString(string: statusText).draw(in: NSRect(x: cx - 260, y: cy - 64, width: 520, height: 22), withAttributes: statusAttrs)
        }
    }
}

final class CurtainController: @unchecked Sendable {
    static let shared = CurtainController()

    private let lock = NSLock()
    private var activeFlag = false
    private var lockingFlag = false
    private var startedAtEpochMs: Int64 = 0
    private var expiresAtEpochMs: Int64 = 0
    private var lastTrippedReason: String = ""
    private var customSubtitle: String = ""
    private var windows: [(window: NSWindow, view: CurtainCanvasView)] = []
    private var guardTap: CFMachPort?
    private var guardSource: CFRunLoopSource?
    private var screenObserver: NSObjectProtocol?
    private var tickTimer: Timer?
    private var lockWaitTimer: Timer?
    private var hideWorkItem: DispatchWorkItem?

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeFlag
    }

    var isLockingInProgress: Bool {
        lock.lock()
        defer { lock.unlock() }
        return lockingFlag
    }

    func statusPayload() -> [String: Any] {
        lock.lock()
        let active = activeFlag
        let started = startedAtEpochMs
        let expires = expiresAtEpochMs
        let reason = lastTrippedReason
        let screenCount = windows.count
        lock.unlock()
        var out: [String: Any] = [
            "active": active,
            "screens": screenCount,
            "trippedReason": reason,
        ]
        if active {
            out["startedAt"] = started
            out["expiresAt"] = expires
            out["remainingSeconds"] = max(0, Int((expires - Int64(Date().timeIntervalSince1970 * 1000)) / 1000))
        }
        return out
    }

    func enter(ttlSeconds: Int, subtitle: String?) -> Result<[String: Any], HelperError> {
        guard TakeoverState.shared.isDaemon else {
            return .failure(.preconditionFailed("curtain requires daemon mode"))
        }
        guard preflightAccessibility() else {
            return .failure(.permissionDenied("accessibility not granted"))
        }
        guard sessionUnlocked() else {
            return .failure(.preconditionFailed("session is locked"))
        }
        let clampedTtl = max(60, min(8 * 3600, ttlSeconds))
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let expMs = nowMs + Int64(clampedTtl) * 1000

        var startResult: Result<[String: Any], HelperError> = .failure(.preconditionFailed("curtain setup failed"))
        let runOnMain = {
            self.cancelPendingLockCleanupOnMain()
            if !self.installActiveTapOnMain() {
                startResult = .failure(.preconditionFailed("failed to install active input guard tap"))
                return
            }
            self.lock.lock()
            self.activeFlag = true
            self.lockingFlag = false
            self.startedAtEpochMs = nowMs
            self.expiresAtEpochMs = expMs
            self.lastTrippedReason = ""
            self.customSubtitle = (subtitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            self.lock.unlock()

            OverlayController.shared.clearAll()
            self.rebuildWindowsOnMain()
            self.startTickTimerOnMain()
            if self.screenObserver == nil {
                self.screenObserver = NotificationCenter.default.addObserver(
                    forName: NSApplication.didChangeScreenParametersNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    guard let self, self.isActive else { return }
                    self.rebuildWindowsOnMain()
                }
            }
            startResult = .success(["curtain": self.statusPayload()])
        }
        if Thread.isMainThread {
            runOnMain()
        } else {
            DispatchQueue.main.sync(execute: runOnMain)
        }
        return startResult
    }

    func exit(lockScreen: Bool) -> [String: Any] {
        let wasActive = deactivateState(reason: lockScreen ? "manual_lock" : "manual_exit", beginLocking: lockScreen)
        let finishOnMain = {
            if lockScreen {
                // Keep the curtain covering the screen and the active tap swallowing input
                // until macOS confirms the session is actually locked (zero desktop flash).
                self.startLockAndWaitForCompletionOnMain()
            } else {
                self.cancelPendingLockCleanupOnMain()
                self.teardownGuardAndTimersOnMain()
                self.hideWindowsOnMain()
            }
        }
        if Thread.isMainThread {
            finishOnMain()
        } else {
            DispatchQueue.main.sync(execute: finishOnMain)
        }
        return ["exited": true, "wasActive": wasActive, "locked": lockScreen, "curtain": statusPayload()]
    }

    func handleExternalLock() {
        lock.lock()
        let wasActive = activeFlag
        let wasLocking = lockingFlag
        activeFlag = false
        if wasActive { lastTrippedReason = "external_lock" }
        lock.unlock()

        guard wasActive || wasLocking else { return }
        if wasActive {
            respond([
                "event": "curtain_tripped",
                "reason": "external_lock",
                "ts": Int(Date().timeIntervalSince1970 * 1000),
            ])
        }
        DispatchQueue.main.async {
            // macOS just reported screenIsLocked: wait a brief buffer so loginwindow finishes
            // compositing over all displays, then hide the curtain behind the lock screen.
            self.schedulePostLockTeardownOnMain(delay: 0.25)
        }
    }

    fileprivate func tripAndLock(reason: String) {
        let wasActive = deactivateState(reason: reason, beginLocking: true)
        guard wasActive else { return }
        _ = TakeoverState.shared.trigger("curtain_\(reason)")
        NavStore.shared.invalidate()
        respond([
            "event": "curtain_tripped",
            "reason": reason,
            "ts": Int(Date().timeIntervalSince1970 * 1000),
        ])
        DispatchQueue.main.async {
            self.startLockAndWaitForCompletionOnMain()
        }
    }

    private func deactivateState(reason: String, beginLocking: Bool = false) -> Bool {
        lock.lock()
        let was = activeFlag
        activeFlag = false
        if beginLocking && (was || !windows.isEmpty) {
            lockingFlag = true
        } else if !beginLocking {
            lockingFlag = false
        }
        if was { lastTrippedReason = reason }
        lock.unlock()
        return was
    }

    private func cancelPendingLockCleanupOnMain() {
        lockWaitTimer?.invalidate()
        lockWaitTimer = nil
        hideWorkItem?.cancel()
        hideWorkItem = nil
        lock.lock()
        lockingFlag = false
        lock.unlock()
    }

    private func schedulePostLockTeardownOnMain(delay: Double) {
        lockWaitTimer?.invalidate()
        lockWaitTimer = nil
        hideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stillActive = self.activeFlag
            self.lockingFlag = false
            self.lock.unlock()
            guard !stillActive else { return }
            self.teardownGuardAndTimersOnMain()
            self.hideWindowsOnMain()
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func startLockAndWaitForCompletionOnMain() {
        tickTimer?.invalidate()
        tickTimer = nil
        lockWaitTimer?.invalidate()
        lockWaitTimer = nil
        hideWorkItem?.cancel()
        hideWorkItem = nil

        for item in windows {
            item.view.headline = "正在锁定 Mac…"
            item.view.subtitle = "已中止自动化任务，请使用 Touch ID 或密码解锁"
            item.view.statusText = ""
            item.view.needsDisplay = true
        }

        _ = lockScreenImmediately()

        let deadline = ProcessInfo.processInfo.systemUptime + 4.0
        lockWaitTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if !sessionUnlocked() {
                timer.invalidate()
                self.lockWaitTimer = nil
                self.schedulePostLockTeardownOnMain(delay: 0.25)
            } else if ProcessInfo.processInfo.systemUptime >= deadline {
                // Safety ceiling: never strand the curtain forever if OS lock failed.
                timer.invalidate()
                self.lockWaitTimer = nil
                self.schedulePostLockTeardownOnMain(delay: 0.0)
            }
        }
    }

    private func installActiveTapOnMain() -> Bool {
        if let existing = guardTap {
            CGEvent.tapEnable(tap: existing, enable: true)
            return true
        }
        let watchedEvents: [CGEventType] = [
            .mouseMoved, .leftMouseDown, .leftMouseUp,
            .rightMouseDown, .rightMouseUp, .otherMouseDown,
            .leftMouseDragged, .scrollWheel,
            .keyDown, .keyUp, .flagsChanged,
        ]
        let mask: CGEventMask = watchedEvents.reduce(0) { $0 | (CGEventMask(1) << $1.rawValue) }

        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if CurtainController.shared.isActive {
                    CurtainController.shared.tripAndLock(reason: "tap_disabled")
                }
                return Unmanaged.passUnretained(event)
            }
            let active = CurtainController.shared.isActive
            let locking = CurtainController.shared.isLockingInProgress
            guard active || locking else {
                return Unmanaged.passUnretained(event)
            }
            if event.getIntegerValueField(.eventSourceUserData) == crabEventMagic {
                return Unmanaged.passUnretained(event)
            }
            if locking {
                // Keep swallowing all physical input while the OS lock screen finishes covering the display.
                return nil
            }
            if type == .mouseMoved && TakeoverState.shared.isRecentSyntheticMouseMove(at: event.location, threshold: 12.0) {
                return Unmanaged.passUnretained(event)
            }
            // Swallow any physical user/bystander input completely (zero leak to underlying windows)
            // and trigger immediate native macOS Lock Screen.
            CurtainController.shared.tripAndLock(reason: "physical_input")
            return nil
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) else { return false }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guardTap = tap
        guardSource = src
        return true
    }

    private func teardownGuardAndTimersOnMain() {
        tickTimer?.invalidate()
        tickTimer = nil
        if let tap = guardTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let src = guardSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
        }
        guardSource = nil
        guardTap = nil
    }

    private func startTickTimerOnMain() {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, self.isActive else { return }
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            self.lock.lock()
            let exp = self.expiresAtEpochMs
            let started = self.startedAtEpochMs
            self.lock.unlock()
            if nowMs >= exp {
                self.tripAndLock(reason: "timeout")
                return
            }
            let elapsed = max(0, Int((nowMs - started) / 1000))
            let remaining = max(0, Int((exp - nowMs) / 1000))
            let status = String(
                format: "已挂机 %02d:%02d  ·  自动锁屏倒计时 %02d:%02d",
                elapsed / 60, elapsed % 60, remaining / 60, remaining % 60
            )
            for item in self.windows {
                item.view.statusText = status
                item.view.needsDisplay = true
            }
        }
    }

    private func rebuildWindowsOnMain() {
        hideWindowsOnMain()
        lock.lock()
        let sub = customSubtitle
        lock.unlock()
        for screen in NSScreen.screens {
            let f = screen.frame
            let win = NoConstrainOverlayWindow(
                contentRect: f,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = true
            win.backgroundColor = NSColor(calibratedRed: 0.045, green: 0.055, blue: 0.075, alpha: 1.0)
            win.hasShadow = false
            win.ignoresMouseEvents = true
            win.sharingType = .none
            win.level = .screenSaver
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
            let view = CurtainCanvasView(frame: NSRect(origin: .zero, size: f.size))
            if !sub.isEmpty { view.subtitle = sub }
            win.contentView = view
            win.orderFrontRegardless()
            windows.append((window: win, view: view))
        }
    }

    private func hideWindowsOnMain() {
        for item in windows {
            item.window.orderOut(nil)
        }
        windows.removeAll()
    }
}

// MARK: - Passive CGEventTap monitor for physical mouse takeover & double-Esc emergency stop

final class TakeoverMonitor: @unchecked Sendable {
    static let shared = TakeoverMonitor()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var available: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    func startIfPossible() {
        guard tap == nil, preflightAccessibility() else { return }
        let mask: CGEventMask =
            (1 << CGEventType.mouseMoved.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.scrollWheel.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let machPort = TakeoverMonitor.shared.tap {
                    CGEvent.tapEnable(tap: machPort, enable: true)
                }
                return Unmanaged.passUnretained(event)
            }
            // Ignore every AI-synthesized CGEvent tagged with our magic marker.
            if event.getIntegerValueField(.eventSourceUserData) == crabEventMagic {
                return Unmanaged.passUnretained(event)
            }
            var firedReason: String? = nil
            switch type {
            case .mouseMoved:
                if TakeoverState.shared.handlePhysicalMouseMove(event.location) {
                    firedReason = "mouse_move"
                }
            case .leftMouseDown, .rightMouseDown:
                if TakeoverState.shared.handlePhysicalClick() {
                    firedReason = "mouse_click"
                }
            case .keyDown:
                if event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape) {
                    if TakeoverState.shared.handlePhysicalEsc() {
                        firedReason = "double_esc"
                    }
                }
            default:
                break
            }
            if type == .leftMouseDown || type == .rightMouseDown || type == .keyDown || type == .scrollWheel || firedReason != nil {
                NavStore.shared.invalidate()
            }
            if let reason = firedReason {
                OverlayController.shared.clearAll()
                respond([
                    "event": "user_takeover",
                    "reason": reason,
                    "ts": Int(Date().timeIntervalSince1970 * 1000),
                ])
            }
            return Unmanaged.passUnretained(event)
        }
        guard let machPort = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) else { return }
        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, machPort, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: machPort, enable: true)
        tap = machPort
        source = runLoopSource
    }
}

func showWindowBorderIfKnown(_ request: [String: Any], status: String = "") {
    guard TakeoverState.shared.isDaemon,
          let windowId = request["windowId"] as? Int,
          let entry = windowEntries().first(where: { $0["windowId"] as? Int == windowId }),
          let bounds = entry["bounds"] as? [String: Any],
          let bx = bounds["x"] as? Int, let by = bounds["y"] as? Int,
          let bw = bounds["width"] as? Int, let bh = bounds["height"] as? Int,
          bw > 0, bh > 0 else { return }
    let owner = (entry["owner"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let appPrefix = owner.isEmpty ? "CrabAgent 控制中" : "CrabAgent 控制 \(owner)"
    let banner = status.isEmpty
        ? "\(appPrefix) · 移动鼠标或双击 Esc 接管"
        : "\(appPrefix) · \(status) · 移动鼠标或双击 Esc 接管"
    OverlayController.shared.showBorder(rect: CGRect(x: bx, y: by, width: bw, height: bh), banner: banner)
}

// Resolve (x, y) in "global" (default), "window" (window-relative pts), or "normalized" (0..1000).
func resolvePoint(_ request: [String: Any], xKey: String = "x", yKey: String = "y") -> Result<CGPoint, HelperError> {
    guard case .success(let rawX) = intField(request, xKey),
          case .success(let rawY) = intField(request, yKey) else {
        return .failure(.badRequest("\(xKey) and \(yKey) are required"))
    }
    let space = (request["coordSpace"] as? String ?? request["coord_space"] as? String ?? "global").lowercased()
    if space == "global" || space.isEmpty {
        return .success(CGPoint(x: rawX, y: rawY))
    }
    guard let windowId = request["windowId"] as? Int,
          let entry = windowEntries().first(where: { $0["windowId"] as? Int == windowId }),
          let bounds = entry["bounds"] as? [String: Any],
          let bx = bounds["x"] as? Int, let by = bounds["y"] as? Int,
          let bw = bounds["width"] as? Int, let bh = bounds["height"] as? Int,
          bw > 0, bh > 0 else {
        return .failure(.preconditionFailed("STALE_OBSERVATION: cannot resolve \(space) coordinates without target window bounds"))
    }
    if space == "window" {
        return .success(CGPoint(x: bx + rawX, y: by + rawY))
    }
    if space == "normalized" {
        let clampedX = max(0, min(1000, rawX))
        let clampedY = max(0, min(1000, rawY))
        let gx = bx + Int(round(Double(clampedX) / 1000.0 * Double(bw)))
        let gy = by + Int(round(Double(clampedY) / 1000.0 * Double(bh)))
        return .success(CGPoint(x: gx, y: gy))
    }
    return .failure(.badRequest("unsupported coordSpace: \(space)"))
}

// Draw crisp Set-of-Mark (SoM) bounding boxes and numbered badges onto a captured window image.
func drawSomBadges(onto cgImage: CGImage, badges: [(index: Int, rect: CGRect)]) -> CGImage {
    guard !badges.isEmpty else { return cgImage }
    let width = cgImage.width
    let height = cgImage.height
    guard let colorSpace = cgImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil, width: width, height: height,
              bitsPerComponent: 8, bytesPerRow: 0,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else { return cgImage }
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

    // Flip to top-left origin so window-relative coordinates draw naturally.
    ctx.saveGState()
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)

    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
    let prevCtx = NSGraphicsContext.current
    NSGraphicsContext.current = nsCtx
    defer {
        NSGraphicsContext.current = prevCtx
        ctx.restoreGState()
    }

    let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white,
    ]
    let strokeColor = NSColor(calibratedRed: 1.0, green: 0.35, blue: 0.12, alpha: 0.72)
    let fillColor = NSColor(calibratedRed: 1.0, green: 0.35, blue: 0.12, alpha: 0.94)

    var placed: [CGPoint] = []
    for item in badges {
        let r = item.rect.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard r.width >= 6, r.height >= 6 else { continue }
        let bx = max(0, min(CGFloat(width - 22), r.origin.x))
        let by = max(0, min(CGFloat(height - 15), r.origin.y))
        if placed.contains(where: { abs($0.x - bx) < 16 && abs($0.y - by) < 14 }) { continue }
        placed.append(CGPoint(x: bx, y: by))

        strokeColor.setStroke()
        let boxPath = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
        boxPath.lineWidth = 1.0
        boxPath.stroke()

        let text = "\(item.index)" as NSString
        let size = text.size(withAttributes: attrs)
        let pill = CGRect(x: bx, y: by, width: max(14, ceil(size.width) + 6), height: ceil(size.height) + 2)
        fillColor.setFill()
        NSBezierPath(roundedRect: pill, xRadius: 2, yRadius: 2).fill()
        text.draw(at: CGPoint(x: pill.origin.x + 3, y: pill.origin.y + 1), withAttributes: attrs)
    }

    return ctx.makeImage() ?? cgImage
}

let interactiveAxRoles: Set<String> = [
    "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXSearchField", "AXPopUpButton",
    "AXMenuButton", "AXCheckBox", "AXRadioButton", "AXComboBox", "AXTab", "AXMenuItem",
    "AXDisclosureTriangle", "AXIncrementor", "AXSlider", "AXSegmentedControl", "AXCell", "AXRow",
]

// Fused visual observation: AX tree + Set-of-Mark numbered overlay + ScreenCaptureKit JPEG in one call.
func observeVisualPayload(_ request: [String: Any]) async -> Result<[String: Any], HelperError> {
    guard preflightScreenRecording() else {
        return .failure(.permissionDenied("screen recording not granted"))
    }
    if !sessionUnlocked() {
        return .failure(.preconditionFailed("session is locked"))
    }
    guard let windowId = request["windowId"] as? Int else {
        return .failure(.badRequest("windowId is required"))
    }
    let withSom = (request["som"] as? Bool) ?? true
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let cgWindowId = CGWindowID(exactly: windowId),
              let scWindow = content.windows.first(where: { $0.windowID == cgWindowId }),
              let pid = scWindow.owningApplication?.processID else {
            return .failure(.preconditionFailed("window not found in shareable content"))
        }
        let frame = scWindow.frame
        let winX = Int(frame.origin.x)
        let winY = Int(frame.origin.y)
        let winW = max(1, Int(frame.width))
        let winH = max(1, Int(frame.height))

        // Best-effort AX walk (degrades gracefully if AX permission missing or app exposes no tree).
        var nodes: [[String: Any]] = []
        var somBadges: [(index: Int, rect: CGRect)] = []
        var truncated = false
        if preflightAccessibility(), let matched = axWindowElement(pid: Int(pid), windowId: windowId) {
            var rawNodes: [[String: Any]] = []
            var signatures: [[String: String]?] = []
            var counts: [[String: String]: Int] = [:]
            truncated = walkAX(matched.element, budget: maxPressScanNodes, depthLimit: request["navOwner"] == nil ? maxAxDepth : 32, visit: { element in
                rawNodes.append(request["navOwner"] == nil ? axNode(element) : navNode(element, axNode(element)))
                let pressable = canPress(element)
                let signature = pressable ? pressSignature(element) : nil
                if pressable, let signature { counts[signature, default: 0] += 1 }
                signatures.append(signature)
            })
            var somIdx = 1
            for (idx, var node) in rawNodes.enumerated() {
                if let signature = signatures[idx], counts[signature] == 1 {
                    node["_pressSignature"] = signature
                }
                let role = node["role"] as? String ?? ""
                let hasText = (node["title"] as? String)?.isEmpty == false
                    || (node["label"] as? String)?.isEmpty == false
                    || (node["value"] as? String)?.isEmpty == false
                let isInteractive = interactiveAxRoles.contains(role) || node["_pressSignature"] != nil
                if let nf = node["frame"] as? [String: Int],
                   let nx = nf["x"], let ny = nf["y"], let nw = nf["width"], let nh = nf["height"],
                   nw >= 6, nh >= 6 {
                    let rx = nx - winX
                    let ry = ny - winY
                    if rx + nw > 0 && rx < winW && ry + nh > 0 && ry < winH {
                        node["relativeFrame"] = ["x": rx, "y": ry, "width": nw, "height": nh]
                        node["center"] = ["x": rx + nw / 2, "y": ry + nh / 2]
                        if withSom && isInteractive && somIdx <= 80 {
                            node["som_index"] = somIdx
                            somBadges.append((index: somIdx, rect: CGRect(x: rx, y: ry, width: nw, height: nh)))
                            somIdx += 1
                        }
                    }
                }
                if request["navOwner"] != nil || isInteractive || hasText || nodes.count < 120 {
                    nodes.append(node)
                }
            }
        }

        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        config.ignoreShadowsSingleWindow = true
        config.width = winW
        config.height = winH
        config.scalesToFit = true
        config.capturesAudio = false
        config.showsCursor = false // Cursor motion alone must not invalidate a visual checkpoint.
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let rect = CGRect(origin: .zero, size: CGSize(width: image.width, height: image.height))
        guard var cgImage = image.cropping(to: rect) else {
            return .failure(.preconditionFailed("capture crop failed"))
        }
        if withSom && !somBadges.isEmpty {
            cgImage = drawSomBadges(onto: cgImage, badges: somBadges)
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.72]),
              jpeg.count <= 2_000_000 else {
            return .failure(.preconditionFailed("capture exceeds size limit"))
        }
        return .success(saveNav(request, [
            "backend": "macos-visual",
            "windowId": windowId,
            "pid": Int(pid),
            "width": cgImage.width,
            "height": cgImage.height,
            "windowFrame": ["x": winX, "y": winY, "width": winW, "height": winH],
            "somCount": somBadges.count,
            "nodes": nodes,
            "truncated": truncated,
            "mime": "image/jpeg",
            "dataUrl": "data:image/jpeg;base64,\(jpeg.base64EncodedString())",
        ], image:image))
    } catch {
        return .failure(.preconditionFailed("visual observe failed: \(error.localizedDescription)"))
    }
}

// MARK: - window capture (M1, ScreenCaptureKit)

func capturePayload(_ request: [String: Any]) async -> Result<[String: Any], HelperError> {
    guard preflightScreenRecording() else {
        return .failure(.permissionDenied("screen recording not granted"))
    }
    if !sessionUnlocked() {
        return .failure(.preconditionFailed("session is locked"))
    }
    guard let windowId = request["windowId"] as? Int else {
        return .failure(.badRequest("windowId is required"))
    }
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let cgWindowId = CGWindowID(exactly: windowId),
              let scWindow = content.windows.first(where: { $0.windowID == cgWindowId }),
              let pid = scWindow.owningApplication?.processID else {
            return .failure(.preconditionFailed("window not found in shareable content"))
        }
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        // 1 image pixel == 1 window point. Unset width/height made ScreenCaptureKit
        // return an arbitrary canvas (e.g. 1920x1080 with the window letterboxed into
        // it), so image pixels could not be mapped to click coordinates. Capturing at
        // the window's point size makes conversion exact: global = windowFrame.origin + pixel.
        let frame = scWindow.frame
        config.width = max(1, Int(frame.width))
        config.height = max(1, Int(frame.height))
        config.ignoreShadowsSingleWindow = true
        config.scalesToFit = true
        config.capturesAudio = false
        config.showsCursor = false // Cursor motion alone must not invalidate a visual checkpoint.
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let rect = CGRect(origin: .zero, size: CGSize(width: image.width, height: image.height))
        guard let cgImage = image.cropping(to: rect) else {
            return .failure(.preconditionFailed("capture crop failed"))
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.7]),
              jpeg.count <= 2_000_000 else {
            return .failure(.preconditionFailed("capture exceeds size limit"))
        }
        return .success(saveNav(request, [
            "windowId": windowId,
            "pid": Int(pid),
            "width": cgImage.width, "height": cgImage.height,
            "windowFrame": [
                "x": Int(frame.origin.x), "y": Int(frame.origin.y),
                "width": Int(frame.width), "height": Int(frame.height),
            ],
            "mime": "image/jpeg", "dataUrl": "data:image/jpeg;base64,\(jpeg.base64EncodedString())",
        ], image:image))
    } catch {
        return .failure(.preconditionFailed("capture failed: \(error.localizedDescription)"))
    }
}

// MARK: - input (M1, opt-in; foreground allowlisted apps only)

func cfBool(_ value: Any?) -> Bool? {
    if let b = value as? Bool { return b }
    if let n = value as? NSNumber { return n.boolValue }
    return nil
}

func sessionUnlocked() -> Bool {
    // CGSessionCopyCurrentDictionary reports two distinct session states:
    // - kCGSSessionOnConsoleKey: false/missing when switched out via Fast User Switching or headless SSH.
    // - CGSSessionScreenIsLocked: true when the local console is at the lock screen / screensaver password prompt
    //   (note: kCGSSessionOnConsoleKey often remains true while locally locked).
    guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
    guard cfBool(session["kCGSSessionOnConsoleKey"]) == true else { return false }
    if cfBool(session["CGSSessionScreenIsLocked"]) == true { return false }
    return true
}

func backgroundInputPreconditions(_ request: [String: Any], windowId: Int, pid: Int) -> Result<Void, HelperError> {
    if IsSecureEventInputEnabled() {
        return .failure(.preconditionFailed("secure input is active"))
    }
    if !sessionUnlocked() {
        return .failure(.preconditionFailed("session is locked"))
    }
    guard let allowlist = request["allowlist"] as? [String], !allowlist.isEmpty else {
        return .failure(.preconditionFailed("empty app allowlist"))
    }
    let entry = windowEntries().first(where: { $0["windowId"] as? Int == windowId })
    if let entry, entry["pid"] as? Int != pid {
        return .failure(.preconditionFailed("STALE_OBSERVATION: target window PID changed"))
    }
    var bundleId = entry?["bundleId"] as? String ?? ""
    if bundleId.isEmpty, let app = NSRunningApplication(processIdentifier: pid_t(pid)) {
        bundleId = app.bundleIdentifier ?? ""
    }
    guard !bundleId.isEmpty else {
        return .failure(.preconditionFailed("STALE_OBSERVATION: target app not running"))
    }
    if CurtainController.shared.isActive && curtainDeniedBundles.contains(bundleId) {
        return .failure(.preconditionFailed("CURTAIN_APP_DENIED: \(bundleId) is blocked while Privacy Curtain is active"))
    }
    if !allowlist.contains(bundleId) {
        return .failure(.preconditionFailed("APP_NOT_ALLOWLISTED: \(bundleId)"))
    }
    return .success(())
}

func inputPreconditions(_ request: [String: Any]) -> Result<Void, HelperError> {
    if IsSecureEventInputEnabled() {
        return .failure(.preconditionFailed("secure input is active"))
    }
    if !sessionUnlocked() {
        return .failure(.preconditionFailed("session is locked"))
    }
    guard let allowlist = request["allowlist"] as? [String], !allowlist.isEmpty else {
        return .failure(.preconditionFailed("empty app allowlist"))
    }
    guard let front = NSWorkspace.shared.frontmostApplication, let bundleId = front.bundleIdentifier else {
        return .failure(.preconditionFailed("no frontmost application"))
    }
    if let windowId = request["windowId"] as? Int {
        let entry = windowEntries().first(where: { $0["windowId"] as? Int == windowId })
        if let pid = request["pid"] as? Int, let entry, entry["pid"] as? Int != pid {
            return .failure(.preconditionFailed("STALE_OBSERVATION: target window PID changed"))
        }
        if entry?["pid"] as? Int != Int(front.processIdentifier) || entry?["bundleId"] as? String != bundleId {
            // Soft failure with the target bundle so the caller can auto-activate and
            // retry once instead of bouncing the agent through a manual
            // activate → capture → click cycle. Resolve the bundle from the window
            // entry; if the window is off-screen (miniaturized), fall back to pid.
            var target = entry?["bundleId"] as? String ?? ""
            if target.isEmpty, let pid = request["pid"] as? Int,
               let app = NSRunningApplication(processIdentifier: pid_t(pid)) {
                target = app.bundleIdentifier ?? ""
            }
            return .failure(.preconditionFailed("WINDOW_NOT_FRONTMOST: \(target)"))
        }
    }
    if CurtainController.shared.isActive && curtainDeniedBundles.contains(bundleId) {
        return .failure(.preconditionFailed("CURTAIN_APP_DENIED: \(bundleId) is blocked while Privacy Curtain is active"))
    }
    if !allowlist.contains(bundleId) {
        // Soft refusal: Python surfaces an allow-confirmation to the user; on approval the
        // bundle is added to the allowlist and the action is retried once.
        return .failure(.preconditionFailed("APP_NOT_ALLOWLISTED: \(bundleId)"))
    }
    return .success(())
}

func intField(_ request: [String: Any], _ key: String) -> Result<Int, HelperError> {
    guard let value = request[key] as? Int else { return .failure(.badRequest("\(key) is required")) }
    return .success(value)
}

// Explicit surface activation: part of the design (switching surfaces needs explicit
// activation), gated like input — opt-in + allowlist.
// Un-minimize an app's windows via the accessibility API. windowEntries() only sees
// on-screen windows, so an app whose only window is minimized (or parked on another
// Space) looks "windowless" and activation used to give up. Flipping AXMinimized
// restores the window into the current Space.
func restoreMinimizedWindows(pidValue: Int) -> Bool {
    let appElement = AXUIElementCreateApplication(pid_t(pidValue))
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
          let axWindows = value as? [AXUIElement] else { return false }
    var restored = false
    for window in axWindows {
        var minimizedValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimizedValue) == .success,
           (minimizedValue as? Bool) == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            restored = true
        }
    }
    return restored
}

func performActivate(_ request: [String: Any]) async -> Result<[String: Any], HelperError> {
    guard let bundleId = request["bundleId"] as? String, !bundleId.isEmpty else {
        return .failure(.badRequest("bundleId is required"))
    }
    // Activation is the *entry* to the foreground, so the gate here is: opt-in handled by
    // the caller dispatch, and the TARGET app must be allowlisted (not the current
    // frontmost, which by definition is not the target yet).
    guard let allowlist = request["allowlist"] as? [String] else {
        return .failure(.badRequest("allowlist is required"))
    }
    if CurtainController.shared.isActive && curtainDeniedBundles.contains(bundleId) {
        return .failure(.preconditionFailed("CURTAIN_APP_DENIED: \(bundleId) is blocked while Privacy Curtain is active"))
    }
    if !allowlist.contains(bundleId) {
        // Soft refusal: Python surfaces an allow-confirmation; approval adds the bundle.
        return .failure(.preconditionFailed("APP_NOT_ALLOWLISTED: \(bundleId)"))
    }
    if IsSecureEventInputEnabled() { return .failure(.preconditionFailed("secure input is active")) }
    if !sessionUnlocked() { return .failure(.preconditionFailed("session is locked")) }
    var app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first
    if app == nil {
        // Not running yet: launch it, then activate. The allowlist gate already covered
        // the user's consent for this bundle.
        guard let appUrl = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            return .failure(.preconditionFailed("app not installed: \(bundleId)"))
        }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: appUrl, configuration: NSWorkspace.OpenConfiguration())
        } catch {
            return .failure(.preconditionFailed("could not launch app: \(error.localizedDescription)"))
        }
        for _ in 0..<50 {
            usleep(100_000)
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first {
                app = running
                break
            }
        }
        guard app != nil else { return .failure(.preconditionFailed("app launched but not registered: \(bundleId)")) }
    }
    let pidValue = Int(app!.processIdentifier)
    func isTargetFrontmost() -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid_t(pidValue)
    }

    // macOS 14+ Cooperative Activation often makes bare `app.activate(options: [])` return false
    // when invoked from an `.accessory` background daemon. Use a reliable 3-tier activation path:
    // 1) NSRunningApplication.activate (ignoring other apps)
    // 2) Accessibility kAXFrontmostAttribute + kAXRaiseAction (TCC-privileged)
    // 3) LaunchServices NSWorkspace.openApplication(activates: true) (Dock-click equivalent)
    if !isTargetFrontmost() {
        _ = app!.activate(options: [.activateAllWindows])
        for _ in 0..<5 {
            if isTargetFrontmost() { break }
            usleep(30_000)
        }
    }
    if !isTargetFrontmost() && preflightAccessibility() {
        let appElement = AXUIElementCreateApplication(pid_t(pidValue))
        AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        var axWins: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &axWins) == .success,
           let list = axWins as? [AXUIElement], let firstWin = list.first {
            AXUIElementSetAttributeValue(firstWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementPerformAction(firstWin, kAXRaiseAction as CFString)
        }
        for _ in 0..<6 {
            if isTargetFrontmost() { break }
            usleep(35_000)
        }
    }
    if !isTargetFrontmost(), let appUrl = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
        let openCfg = NSWorkspace.OpenConfiguration()
        openCfg.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: appUrl, configuration: openCfg)
        for _ in 0..<10 {
            if isTargetFrontmost() { break }
            usleep(40_000)
        }
    }
    guard isTargetFrontmost() else {
        return .failure(.preconditionFailed("activation refused"))
    }
    var windowsNow = windowEntries().filter { $0["pid"] as? Int == pidValue }
    if windowsNow.isEmpty {
        // Minimized/off-Space windows are invisible to windowEntries(): restore them
        // via AX before resorting to synthesizing Cmd+N.
        for _ in 0..<3 {
            if restoreMinimizedWindows(pidValue: pidValue) { break }
            usleep(200_000)
        }
        windowsNow = windowEntries().filter { $0["pid"] as? Int == pidValue }
    }
    if windowsNow.isEmpty {
        // Truly windowless (user closed the last window; apps like WeChat keep
        // running in the background with zero AX windows): send a reopen Apple
        // event — the same thing a Dock-icon click does — to ask the app to
        // re-create its main window. openApplication on a running app is exactly
        // that reopen; it does not spawn a second instance.
        if let appUrl = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            _ = try? await NSWorkspace.shared.openApplication(at: appUrl, configuration: NSWorkspace.OpenConfiguration())
        }
        for _ in 0..<10 {
            usleep(200_000)
            windowsNow = windowEntries().filter { $0["pid"] as? Int == pidValue }
            if !windowsNow.isEmpty { break }
        }
    }
    if windowsNow.isEmpty {
        // Last resort: synthesize the platform-convention Cmd+N to create a window.
        for _ in 0..<6 {
            usleep(200_000)
            windowsNow = windowEntries().filter { $0["pid"] as? Int == pidValue }
            if !windowsNow.isEmpty { break }
        }
        if windowsNow.isEmpty {
            if case .success(let (flags, baseKey)) = parseKeyCombo("cmd+n") {
                postKey(keyCodes[baseKey]!, flags: flags)
                for _ in 0..<10 {
                    usleep(200_000)
                    windowsNow = windowEntries().filter { $0["pid"] as? Int == pidValue }
                    if !windowsNow.isEmpty { break }
                }
            }
        }
    }
    let windowIdValue = windowsNow.first?["windowId"] as? Int
    var response: [String: Any] = ["activated": bundleId, "launched": true, "windowCreated": !windowsNow.isEmpty]
    if let windowIdValue = windowIdValue { response["windowId"] = windowIdValue }
    return .success(response)
}

// Post one mouse move event so hover states and cursor-dependent controls react properly.
func postMouseMove(_ point: CGPoint, button: CGMouseButton = .left) {
    TakeoverState.shared.noteSyntheticEvent(at: point)
    let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: button)
    tagSyntheticEvent(event)
    event?.post(tap: .cghidEventTap)
    usleep(12_000)
}

// Post one mouse down/up pair. clickState matters for double-click recognition
// (1 = first click, 2 = second click of a double click).
func postMouseButton(_ point: CGPoint, down: CGEventType, up: CGEventType,
                     button: CGMouseButton, clickState: Int64) {
    for type in [down, up] {
        TakeoverState.shared.noteSyntheticEvent(at: point)
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        tagSyntheticEvent(event)
        event?.setIntegerValueField(.mouseEventClickState, value: clickState)
        event?.post(tap: .cghidEventTap)
        usleep(20_000)
    }
}

func parseMouseButton(_ request: [String: Any]) -> Result<CGMouseButton, HelperError> {
    switch request["button"] as? String {
    case nil, "", "left": return .success(.left)
    case "right": return .success(.right)
    case "middle": return .success(.center)
    case .some(let other): return .failure(.badRequest("unsupported button: \(other)"))
    }
}

func performClick(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard case .success(let point) = resolvePoint(request) else {
        if case .failure(let err) = resolvePoint(request) { return .failure(err) }
        return .failure(.badRequest("x and y are required"))
    }
    guard case .success(let button) = parseMouseButton(request) else {
        return .failure(.badRequest("unsupported button"))
    }
    switch inputPreconditions(request) {
    case .success: break
    case .failure(let error): return .failure(error)
    }
    let statusText = request["_hudStatus"] as? String ?? (button == .right ? "正在右键点击" : "正在点击")
    showWindowBorderIfKnown(request, status: statusText)
    OverlayController.shared.showRipple(at: point, label: button == .right ? "右键" : "点击")
    postMouseMove(point, button: button)
    postMouseButton(point, down: button == .left ? .leftMouseDown : button == .right ? .rightMouseDown : .otherMouseDown,
                    up: button == .left ? .leftMouseUp : button == .right ? .rightMouseUp : .otherMouseUp,
                    button: button, clickState: 1)
    return .success(["clicked": ["x": Int(point.x), "y": Int(point.y)]])
}

func performDoubleClick(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard case .success(let point) = resolvePoint(request) else {
        if case .failure(let err) = resolvePoint(request) { return .failure(err) }
        return .failure(.badRequest("x and y are required"))
    }
    switch inputPreconditions(request) {
    case .success: break
    case .failure(let error): return .failure(error)
    }
    showWindowBorderIfKnown(request, status: request["_hudStatus"] as? String ?? "正在双击")
    OverlayController.shared.showRipple(at: point, label: "双击")
    postMouseMove(point, button: .left)
    // Two down/up pairs with clickState 1 then 2, well inside the system double-click interval.
    postMouseButton(point, down: .leftMouseDown, up: .leftMouseUp, button: .left, clickState: 1)
    postMouseButton(point, down: .leftMouseDown, up: .leftMouseUp, button: .left, clickState: 2)
    return .success(["doubleClicked": ["x": Int(point.x), "y": Int(point.y)]])
}

func performMove(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard case .success(let point) = resolvePoint(request) else {
        if case .failure(let err) = resolvePoint(request) { return .failure(err) }
        return .failure(.badRequest("x and y are required"))
    }
    switch inputPreconditions(request) {
    case .success: break
    case .failure(let error): return .failure(error)
    }
    postMouseMove(point, button: .left)
    return .success(["moved": ["x": Int(point.x), "y": Int(point.y)]])
}

func performDrag(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard case .success(let start) = resolvePoint(request, xKey: "x", yKey: "y"),
          case .success(let end) = resolvePoint(request, xKey: "x2", yKey: "y2") else {
        return .failure(.badRequest("x, y, x2 and y2 are required"))
    }
    guard case .success(let button) = parseMouseButton(request) else {
        return .failure(.badRequest("unsupported button"))
    }
    switch inputPreconditions(request) {
    case .success: break
    case .failure(let error): return .failure(error)
    }
    showWindowBorderIfKnown(request, status: request["_hudStatus"] as? String ?? "正在拖拽")
    OverlayController.shared.showRipple(at: start, label: "拖拽")
    let down: CGEventType = button == .left ? .leftMouseDown : button == .right ? .rightMouseDown : .otherMouseDown
    let drag: CGEventType = button == .left ? .leftMouseDragged : button == .right ? .rightMouseDragged : .otherMouseDragged
    let up: CGEventType = button == .left ? .leftMouseUp : button == .right ? .rightMouseUp : .otherMouseUp
    // Move onto the target first, press, then interpolate dragged points so apps
    // that sample intermediate positions (selection, sliders, canvas drawing) see a
    // natural path, and release at the destination.
    postMouseMove(start, button: button)
    let downEvent = CGEvent(mouseEventSource: nil, mouseType: down, mouseCursorPosition: start, mouseButton: button)
    tagSyntheticEvent(downEvent)
    downEvent?.setIntegerValueField(.mouseEventClickState, value: 1)
    downEvent?.post(tap: .cghidEventTap)
    usleep(40_000)
    let distance = hypot(end.x - start.x, end.y - start.y)
    let steps = max(8, min(120, Int(distance / 15)))
    for i in 1...steps {
        let t = Double(i) / Double(steps)
        let point = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        let event = CGEvent(mouseEventSource: nil, mouseType: drag, mouseCursorPosition: point, mouseButton: button)
        tagSyntheticEvent(event)
        event?.setIntegerValueField(.mouseEventClickState, value: 1)
        event?.post(tap: .cghidEventTap)
        usleep(12_000)
    }
    let upEvent = CGEvent(mouseEventSource: nil, mouseType: up, mouseCursorPosition: end, mouseButton: button)
    tagSyntheticEvent(upEvent)
    upEvent?.setIntegerValueField(.mouseEventClickState, value: 1)
    upEvent?.post(tap: .cghidEventTap)
    usleep(25_000)
    return .success(["dragged": ["from": ["x": Int(start.x), "y": Int(start.y)], "to": ["x": Int(end.x), "y": Int(end.y)], "steps": steps]])
}

// Fast clipboard paste with lossless save/restore for CJK, emoji, and longer text.
// Avoids IME interception and 10x+ slowdown from per-code-unit CGEvent keystrokes.
func pasteWithClipboardRestore(_ text: String) -> Bool {
    let pb = NSPasteboard.general
    var savedItems: [[NSPasteboard.PasteboardType: Data]] = []
    if let items = pb.pasteboardItems {
        for item in items {
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            if !dict.isEmpty { savedItems.append(dict) }
        }
    }
    pb.clearContents()
    guard pb.setString(text, forType: .string) else { return false }
    let afterSetCount = pb.changeCount
    postKey(keyCodes["v"]!, flags: .maskCommand)
    // Wait briefly for the frontmost app to read the pasteboard before restoring.
    usleep(90_000)
    if pb.changeCount == afterSetCount {
        pb.clearContents()
        if !savedItems.isEmpty {
            let restored: [NSPasteboardItem] = savedItems.map { dict in
                let item = NSPasteboardItem()
                for (type, data) in dict { item.setData(data, forType: type) }
                return item
            }
            pb.writeObjects(restored)
        }
    }
    return true
}

func performType(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard let text = request["text"] as? String, !text.isEmpty, text.utf8.count <= 10_000 else {
        return .failure(.badRequest("text is required (<=10000 bytes)"))
    }
    switch inputPreconditions(request) {
    case .success: break
    case .failure(let error): return .failure(error)
    }
    showWindowBorderIfKnown(request, status: request["_hudStatus"] as? String ?? "正在输入文本")
    let method = (request["method"] as? String ?? "auto").lowercased()
    let hasNonAscii = text.unicodeScalars.contains(where: { !$0.isASCII })
    let usePaste = method == "paste" || (method != "keystroke" && (hasNonAscii || text.utf8.count > 8))
    if usePaste && pasteWithClipboardRestore(text) {
        return .success(["typed": text.count, "method": "clipboard_paste"])
    }
    // Convert to UTF-16 code units once; surrogates post as two separate events.
    let units = Array(text.utf16)
    for unit in units {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)
        tagSyntheticEvent(event)
        event?.keyboardSetUnicodeString(stringLength: 1, unicodeString: [UniChar(unit)])
        event?.post(tap: .cghidEventTap)
        let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
        tagSyntheticEvent(up)
        up?.keyboardSetUnicodeString(stringLength: 1, unicodeString: [UniChar(unit)])
        up?.post(tap: .cghidEventTap)
        usleep(3_000)
    }
    return .success(["typed": text.count, "method": "keystroke"])
}

let keyCodes: [String: UInt16] = [
    "return": 36, "enter": 36, "escape": 53, "tab": 48, "space": 49, "delete": 51,
    "up": 126, "down": 125, "left": 123, "right": 124,
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
    "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
    "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
    "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25,
]

// The parent keeps stdin open during a hold; EOF cancels even if the parent dies.
func gameParentDisconnected() -> Bool {
    var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN | POLLHUP), revents: 0)
    return poll(&descriptor, 1, 0) > 0 && descriptor.revents != 0
}

func gameWindowFocused(_ windowId: Int, _ pid: Int) -> Bool {
    guard preflightAccessibility(),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid_t(pid),
          let entry = windowEntries().first(where: { $0["windowId"] as? Int == windowId && $0["pid"] as? Int == pid }),
          let bounds = entry["bounds"] as? [String: Int] else { return false }
    var value: CFTypeRef?
    let app = AXUIElementCreateApplication(pid_t(pid))
    guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
          let value = value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
    let focused = unsafeBitCast(value, to: AXUIElement.self)
    guard let frame = axFrame(focused), frame == bounds else { return false }
    // Geometry is not an identity when two windows overlap exactly.
    return windowEntries().filter { ($0["pid"] as? Int) == pid && ($0["bounds"] as? [String: Int]) == bounds }.count == 1
}

func performGameHold(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard let keys = request["keys"] as? [String], (1...4).contains(keys.count),
          Set(keys).count == keys.count,
          let duration = request["duration_ms"] as? Int, (1...1000).contains(duration),
          let windowId = request["windowId"] as? Int, let pid = request["pid"] as? Int, pid > 0 else {
        return .failure(.badRequest("invalid game hold"))
    }
    func code(_ key: String) -> UInt16? {
        if key.hasPrefix("Key"), key.count == 4 { return keyCodes[String(key.suffix(1)).lowercased()] }
        if key.hasPrefix("Digit"), key.count == 6 { return keyCodes[String(key.suffix(1))] }
        let names = ["ArrowUp": "up", "ArrowDown": "down", "ArrowLeft": "left", "ArrowRight": "right", "Space": "space"]
        return names[key].flatMap { keyCodes[$0] }
    }
    guard keys.allSatisfy({ key in
        key.range(of: "^(Key[A-Z]|Digit[0-9]|ArrowUp|ArrowDown|ArrowLeft|ArrowRight|Space)$", options: .regularExpression) != nil && code(key) != nil
    }) else { return .failure(.badRequest("unsupported game key")) }
    guard case .success = inputPreconditions(request), gameWindowFocused(windowId, pid) else {
        return .failure(.preconditionFailed("target window not focused or input unavailable"))
    }
    // Preallocate releases before posting any down event.
    var events: [(CGEvent, CGEvent)] = []
    for key in keys {
        guard let virtualKey = code(key),
              let down = CGEvent(keyboardEventSource: nil, virtualKey: virtualKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: virtualKey, keyDown: false) else {
            return .failure(.preconditionFailed("cannot create keyboard events"))
        }
        tagSyntheticEvent(down)
        tagSyntheticEvent(up)
        events.append((down, up))
    }
    let parent = getppid()
    let deadline = ProcessInfo.processInfo.systemUptime + Double(duration) / 1000
    var pressed = 0
    var failure: String?
    func valid() -> Bool {
        !gameParentDisconnected() && getppid() == parent && parent != 1 &&
        (try? inputPreconditions(request).get()) != nil && gameWindowFocused(windowId, pid)
    }
    for (down, _) in events {
        guard valid(), ProcessInfo.processInfo.systemUptime < deadline else { failure = "cancelled or focus lost"; break }
        pressed += 1
        down.post(tap: .cghidEventTap)
    }
    while failure == nil && ProcessInfo.processInfo.systemUptime < deadline {
        if !valid() { failure = "cancelled or focus lost"; break }
        usleep(10000)
    }
    for index in (0..<pressed).reversed() { events[index].1.post(tap: .cghidEventTap) }
    if let failure = failure { return .failure(.preconditionFailed("game hold \(failure); key-up attempted")) }
    return .success(["held": keys, "duration_ms": duration, "released": true])
}

// Execute the whole plan in one helper so cancellation and focus checks span waits.
func performGamePlan(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard let rawSteps = request["steps"] as? [[String: Any]], (1...8).contains(rawSteps.count),
          let windowId = request["windowId"] as? Int, windowId > 0,
          let pid = request["pid"] as? Int, pid > 0 else {
        return .failure(.badRequest("invalid game plan"))
    }
    struct Step {
        let kind: String
        let duration: Int
        let events: [(CGEvent, CGEvent)]
    }
    var steps: [Step] = []
    var total = 0
    let names = ["ArrowUp": "up", "ArrowDown": "down", "ArrowLeft": "left", "ArrowRight": "right", "Space": "space"]
    for raw in rawSteps {
        guard let kind = raw["type"] as? String, kind == "wait" || kind == "hold_keys",
              let number = raw["duration_ms"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == Double(number.intValue), (1...1000).contains(number.intValue) else {
            return .failure(.badRequest("invalid game plan step"))
        }
        let allowed: Set<String> = kind == "wait" ? ["type", "duration_ms"] : ["type", "duration_ms", "keys"]
        guard Set(raw.keys).isSubset(of: allowed) else { return .failure(.badRequest("unexpected game plan field")) }
        total += number.intValue
        guard total <= 2000 else { return .failure(.badRequest("game plan exceeds 2000 ms")) }
        var events: [(CGEvent, CGEvent)] = []
        if kind == "hold_keys" {
            guard let keys = raw["keys"] as? [String], (1...4).contains(keys.count), Set(keys).count == keys.count else {
                return .failure(.badRequest("invalid game keys"))
            }
            for key in keys {
                guard key.range(of: "^(Key[A-Z]|Digit[0-9]|ArrowUp|ArrowDown|ArrowLeft|ArrowRight|Space)$", options: .regularExpression) != nil else {
                    return .failure(.badRequest("unsupported game key"))
                }
                let name = key.hasPrefix("Key") ? String(key.suffix(1)).lowercased() :
                    key.hasPrefix("Digit") ? String(key.suffix(1)) : names[key] ?? ""
                guard let code = keyCodes[name],
                      let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
                      let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else {
                    return .failure(.preconditionFailed("cannot create keyboard events"))
                }
                tagSyntheticEvent(down)
                tagSyntheticEvent(up)
                events.append((down, up))
            }
        }
        steps.append(Step(kind: kind, duration: number.intValue, events: events))
    }
    guard case .success = inputPreconditions(request), gameWindowFocused(windowId, pid) else {
        return .failure(.preconditionFailed("target window not focused or input unavailable"))
    }
    let parent = getppid()
    let deadline = ProcessInfo.processInfo.systemUptime + 2.0
    var completed = 0
    func valid() -> Bool {
        !gameParentDisconnected() && getppid() == parent && parent != 1 &&
        (try? inputPreconditions(request).get()) != nil && gameWindowFocused(windowId, pid)
    }
    for step in steps {
        let start = ProcessInfo.processInfo.systemUptime
        if !valid() || ProcessInfo.processInfo.systemUptime >= deadline {
            return .success(["ok": false, "error": "game plan cancelled, focus lost or deadline exceeded", "completed_steps": completed])
        }
        let requestedEnd = start + Double(step.duration) / 1000
        let stepDeadline = min(deadline, requestedEnd)
        var pressed = 0
        var failed = false
        for (down, _) in step.events {
            if !valid() || ProcessInfo.processInfo.systemUptime >= stepDeadline { failed = true; break }
            pressed += 1
            down.post(tap: .cghidEventTap)
        }
        while !failed && ProcessInfo.processInfo.systemUptime < stepDeadline {
            if !valid() { failed = true; break }
            usleep(10000)
        }
        for index in (0..<pressed).reversed() { step.events[index].1.post(tap: .cghidEventTap) }
        if failed || requestedEnd > deadline || !valid() {
            return .success(["ok": false, "error": "game plan cancelled, focus lost or deadline exceeded; key-up attempted", "completed_steps": completed])
        }
        completed += 1
    }
    return .success(["completed_steps": completed, "released": true])
}

// Parse "key" or "mod+key" (cmd/ctrl/alt/shift). Denies combos that escape the allowlisted
// surface or destroy it: Cmd+Tab (app switcher) and Cmd+Q (quit).
func parseKeyCombo(_ raw: String) -> Result<(CGEventFlags, String), HelperError> {
    let parts = raw.lowercased().split(separator: "+").map(String.init)
    guard let last = parts.last, keyCodes[last] != nil else {
        return .failure(.badRequest("unsupported key: \(raw)"))
    }
    var flags: CGEventFlags = []
    for mod in parts.dropLast() {
        switch mod {
        case "cmd", "command": flags.insert(.maskCommand)
        case "ctrl", "control": flags.insert(.maskControl)
        case "alt", "option": flags.insert(.maskAlternate)
        case "shift": flags.insert(.maskShift)
        default: return .failure(.badRequest("unsupported modifier: \(mod)"))
        }
    }
    if flags.contains(.maskCommand) {
        if last == "tab" { return .failure(.badRequest("cmd+tab escapes the allowlisted app")) }
        if last == "q" && parts.count == 2 { return .failure(.badRequest("cmd+q would quit the allowlisted app")) }
    }
    return .success((flags, last))
}

func postKey(_ virtualKey: UInt16, flags: CGEventFlags) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: virtualKey, keyDown: down)
        tagSyntheticEvent(event)
        event?.flags = flags
        event?.post(tap: CGEventTapLocation.cghidEventTap)
    }
}

func performKey(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard let key = request["key"] as? String, !key.isEmpty else {
        return .failure(.badRequest("key is required"))
    }
    guard case .success(let (flags, baseKey)) = parseKeyCombo(key) else {
        return .failure(.badRequest("unsupported key: \(key)"))
    }
    switch inputPreconditions(request) {
    case .success: break
    case .failure(let error): return .failure(error)
    }
    showWindowBorderIfKnown(request, status: request["_hudStatus"] as? String ?? "正在按键 \(key)")
    postKey(keyCodes[baseKey]!, flags: flags)
    return .success(["key": key])
}

func performScroll(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard case .success(let amount) = intField(request, "amount"), abs(amount) <= 2000 else {
        return .failure(.badRequest("amount is required (-2000..2000)"))
    }
    switch inputPreconditions(request) {
    case .success: break
    case .failure(let error): return .failure(error)
    }
    showWindowBorderIfKnown(request, status: request["_hudStatus"] as? String ?? (amount >= 0 ? "正在向下滚动" : "正在向上滚动"))
    // Scroll events are routed by macOS to the window under the *current cursor*
    // location — CGEvent scroll wheels carry no target position. Without moving
    // the cursor first, the scroll silently lands on whatever window the pointer
    // happens to hover, not the requested windowId. Park it: explicit x/y if the
    // caller provides them (global points), otherwise the target window center.
    var point = CGPoint.zero
    if request["x"] != nil && request["y"] != nil {
        switch resolvePoint(request) {
        case .success(let resolved): point = resolved
        case .failure(let error): return .failure(error)
        }
    } else if let windowId = request["windowId"] as? Int,
              let entry = windowEntries().first(where: { $0["windowId"] as? Int == windowId }),
              let bounds = entry["bounds"] as? [String: Any],
              let bx = bounds["x"] as? Int, let by = bounds["y"] as? Int,
              let bw = bounds["width"] as? Int, let bh = bounds["height"] as? Int, bw > 0, bh > 0 {
        point = CGPoint(x: CGFloat(bx + bw / 2), y: CGFloat(by + bh / 2))
    }
    if point != .zero {
        postMouseMove(point, button: .left)
    }
    // Deliver in <=400px chunks with a short pause: some apps clip or ignore huge
    // single-event pixel deltas. CG convention: negative wheel1 scrolls down.
    var remaining = -amount
    while remaining != 0 {
        let step = max(-400, min(400, remaining))
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                            wheel1: Int32(step), wheel2: 0, wheel3: 0)
        tagSyntheticEvent(event)
        event?.post(tap: .cghidEventTap)
        remaining -= step
        if remaining != 0 { usleep(25_000) }
    }
    return .success(["scrolled": amount])
}

func performOverlayBorder(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    if let windowId = request["windowId"] as? Int,
       let entry = windowEntries().first(where: { $0["windowId"] as? Int == windowId }),
       let bounds = entry["bounds"] as? [String: Any],
       let bx = bounds["x"] as? Int, let by = bounds["y"] as? Int,
       let bw = bounds["width"] as? Int, let bh = bounds["height"] as? Int, bw > 0, bh > 0 {
        let banner = request["banner"] as? String ?? "CrabAgent 控制中 · 移动鼠标或双击 Esc 接管"
        let ttl = request["ttlSeconds"] as? Double ?? 15.0
        OverlayController.shared.showBorder(rect: CGRect(x: bx, y: by, width: bw, height: bh), banner: banner, ttlSeconds: ttl)
        return .success(["shown": true])
    }
    return .failure(.badRequest("valid windowId is required"))
}

func performOverlayRipple(_ request: [String: Any]) -> Result<[String: Any], HelperError> {
    guard case .success(let pt) = resolvePoint(request) else {
        return .failure(.badRequest("x and y are required"))
    }
    let label = request["label"] as? String ?? ""
    OverlayController.shared.showRipple(at: pt, label: label)
    return .success(["shown": true, "point": ["x": Int(pt.x), "y": Int(pt.y)]])
}

// On-device Vision OCR line extraction for pixel-accurate text annotation snapping.
struct OcrLine {
    let text: String
    let normalized: String
    let rect: CGRect // global top-left CG screen points
    let candidate: VNRecognizedText
    let winFrame: CGRect
}

func normalizeOcrQuery(_ raw: String) -> String {
    let lowered = raw.lowercased()
    var out = ""
    out.reserveCapacity(lowered.count)
    for scalar in lowered.unicodeScalars {
        if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
        if CharacterSet.punctuationCharacters.contains(scalar) { continue }
        if CharacterSet.symbols.contains(scalar) { continue }
        out.unicodeScalars.append(scalar)
    }
    return out
}

func visionBoxToGlobal(_ b: CGRect, winFrame: CGRect) -> CGRect {
    CGRect(
        x: winFrame.origin.x + b.origin.x * winFrame.width,
        y: winFrame.origin.y + (1.0 - b.origin.y - b.height) * winFrame.height,
        width: b.width * winFrame.width,
        height: b.height * winFrame.height
    )
}

func tightSubstringRect(line: OcrLine, query: String) -> CGRect {
    if let range = line.text.range(of: query, options: .caseInsensitive),
       let boxObs = try? line.candidate.boundingBox(for: range) {
        let r = visionBoxToGlobal(boxObs.boundingBox, winFrame: line.winFrame)
        if r.width >= 6 && r.height >= 6 { return r }
    }
    return line.rect
}

// The frame is the logical destination of the whole supplied image, not its pixel bounds.
func recognizeLines(_ image: CGImage, frame: CGRect, languageCorrection: Bool, req: VNRecognizeTextRequest = VNRecognizeTextRequest()) throws -> [OcrLine] {
    req.recognitionLevel = .accurate
    req.recognitionLanguages = ["zh-Hans", "en-US"]
    req.usesLanguageCorrection = languageCorrection
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    try handler.perform([req])
    let observations = req.results ?? []
    var lines: [OcrLine] = []
    lines.reserveCapacity(observations.count)
    for obs in observations {
        guard let candidate = obs.topCandidates(1).first, !candidate.string.isEmpty else { continue }
        let r = visionBoxToGlobal(obs.boundingBox, winFrame: frame)
        lines.append(OcrLine(
            text: candidate.string,
            normalized: normalizeOcrQuery(candidate.string),
            rect: r,
            candidate: candidate,
            winFrame: frame
        ))
    }
    return lines
}

// Read-only targeting. No screen capture, annotation normalization or input dispatch.
struct TargetToken {
    let text: String
    let rect: CGRect
    let confidence: Float
}

enum TargetCropError: Error { case invalidRegion, allocation }

func recognizeRegion(_ image: CGImage, window: CGSize, region: CGRect, zoom: Int = 1, request: VNRecognizeTextRequest = VNRecognizeTextRequest()) throws -> [TargetToken] {
    guard window.width.isFinite, window.height.isFinite, window.width > 0, window.height > 0,
          region.size.width > 0, region.size.height > 0,
          CGRect(origin: .zero, size: window).contains(region), zoom == 1 || zoom == 3 else {
        throw TargetCropError.invalidRegion
    }
    let sx = CGFloat(image.width) / window.width, sy = CGFloat(image.height) / window.height
    // Round outwards before cropping and project the actual pixel bounds back to points.
    let pixels = region.applying(CGAffineTransform(scaleX: sx, y: sy)).integral
        .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard !pixels.isEmpty, pixels.width * pixels.height * CGFloat(zoom * zoom) <= 8_000_000,
          zoom == 1 || pixels.width * pixels.height < CGFloat(image.width * image.height),
          var crop = image.cropping(to: pixels) else { throw TargetCropError.invalidRegion }
    let frame = pixels.applying(CGAffineTransform(scaleX: 1 / sx, y: 1 / sy))
    if zoom > 1 {
        let w = crop.width * zoom, h = crop.height * zoom
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw TargetCropError.allocation }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let enlarged = ctx.makeImage() else { throw TargetCropError.allocation }
        crop = enlarged
    }
    return try recognizeLines(crop, frame: frame, languageCorrection: false, req: request).compactMap { line in
        guard !line.rect.isEmpty, region.contains(line.rect) else { return nil }
        return TargetToken(text: line.text.trimmingCharacters(in: .whitespacesAndNewlines),
                           rect: line.rect, confidence: line.candidate.confidence)
    }
}

// OCR glues a page number to the arrow beside it ("2＞") and leaves stray glyphs after "条/页".
// These normalizations only strip known navigation decoration; they never split a merged digit run
// or invent a number, and the confidence gate is untouched.
func normalizedPageText(_ raw: String) -> String {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while let last = s.last, "＞›>»❯".contains(last) {
        s.removeLast()
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return s
}

func isPagerContextText(_ raw: String) -> Bool {
    let t = normalizedPageText(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    if t == "上一页" || t == "下一页" { return true }
    guard let r = t.range(of: "条/页") else { return false }
    // Allow at most one trailing glyph of OCR noise after 条/页 (e.g. "20条/页V").
    return t.distance(from: r.upperBound, to: t.endIndex) <= 1
}

// Conservative replay heuristic only. A merged line is never split by estimating glyph widths.
func pageCandidates(_ page: Int, tokens: [TargetToken], minimumConfidence: Float = 0.9) -> [TargetToken] {
    guard page > 0 else { return [] }
    let valid = tokens.filter { $0.confidence >= minimumConfidence && !$0.rect.isEmpty }
    return valid.filter { item in
        let text = normalizedPageText(item.text)
        guard text == String(page), item.rect.width <= 56 else { return false }
        let row = valid.filter { abs($0.rect.midY - item.rect.midY) <= 6 }
        let context = row.contains { other in
            abs(other.rect.midX - item.rect.midX) < 240 && isPagerContextText(other.text)
        }
        return context && row.contains { other in
            let otherText = normalizedPageText(other.text)
            guard let n = Int(otherText), n > 0, String(n) == otherText, other.rect.width <= 56,
                  abs(n - page) == 1 else { return false }
            let distance = (other.rect.midX - item.rect.midX) * CGFloat(n - page)
            return (18...48).contains(distance)
        }
    }
}

func previewCandidateCount(_ nodes: [[String: Any]], text: String, kind: String, region: String,
                           x: Int, y: Int, w: Int, h: Int) -> Int {
    let area = CGRect(x: region == "bottom_right" ? w / 2 : 0, y: region == "window" ? 0 : h * 3 / 4,
                      width: region == "bottom_right" ? w - w / 2 : w, height: region == "window" ? h : h - h * 3 / 4)
    var tokens: [TargetToken] = []
    var actionable: [CGRect] = []
    for node in nodes {
        guard let frame = node["frame"] as? [String: Int], let left = frame["x"], let top = frame["y"],
              let width = frame["width"], let height = frame["height"], width > 0, height > 0 else { continue }
        let rect = CGRect(x: left - x, y: top - y, width: width, height: height)
        guard area.contains(rect) else { continue }
        let labels = Set(["title", "label", "value"].compactMap { node[$0] as? String })
        for label in labels { tokens.append(TargetToken(text: label, rect: rect, confidence: 1)) }
        if node["_pressSignature"] != nil, labels.contains(text) { actionable.append(rect) }
    }
    let candidates: [TargetToken]
    if kind == "page_number" {
        guard let page = Int(text), (1...999999).contains(page), String(page) == text else {
            return 0
        }
        candidates = pageCandidates(page, tokens: tokens)
    } else {
        candidates = tokens.filter { $0.text == text }
    }
    return candidates.filter { actionable.contains($0.rect) }.count
}

// MARK: - Voice navigation. One immutable, unmarked frame per daemon; never persisted.
private let navUnsafeTextRegex =
    "删除|移除|清空|注销|卸载|格式化|付款|支付|结算|购买|下单|转账|汇款|提现|充值|提交|发送|群发|发布|确认|授权|同意|重置|撤销|覆盖|终止|关机|重启|上传|修改|新增|取消订单|退款|\\b(delete|remove|erase|clear|pay|checkout|purchase|buy|transfer|submit|send|publish|confirm|authorize|approve|reset|revoke|overwrite|shutdown|restart|upload|refund)\\b"

func isSafeNavQuery(_ q: NavQuery) -> Bool {
    if q.page != nil { return true }
    guard !q.text.isEmpty, q.text.count <= 100 else { return false }
    return q.text.range(of: navUnsafeTextRegex, options: [.regularExpression, .caseInsensitive]) == nil
}

func isValidOcrBox(_ rect: CGRect, in size: CGSize, isPage: Bool) -> Bool {
    guard !rect.isEmpty, CGRect(origin: .zero, size: size).contains(rect),
          rect.width >= 4, rect.height >= 6,
          rect.width <= (isPage ? 56 : 600), rect.height <= 80
    else { return false }
    let x = rect.midX.rounded(), y = rect.midY.rounded()
    return x >= 0 && x < size.width && y >= 0 && y < size.height
}

// Compare downsampled luminance so cursor blink and JPEG noise do not count as change.
func framesMatch(_ a: CGImage, _ b: CGImage) -> Bool {
    func digest(_ image: CGImage) -> [UInt8]? {
        let w = 96, h = 60
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h))
    }
    guard let x = digest(a), let y = digest(b) else { return false }
    let diff = zip(x, y).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    // Mean per-pixel difference below ~3 gray levels is the same page, not a transition.
    return diff < x.count * 3
}

// Compare a local luminance patch around a target rect (window points) to verify the target
// neighborhood has not shifted before clicking or has visually changed after clicking.
func patchMatches(_ a: CGImage, _ b: CGImage, window: CGSize, around rect: CGRect) -> Bool {
    guard window.width > 0, window.height > 0 else { return false }
    let pad = rect.insetBy(dx: -60, dy: -24).intersection(CGRect(origin: .zero, size: window))
    guard !pad.isEmpty else { return false }
    func cropDigest(_ image: CGImage) -> [UInt8]? {
        let sx = CGFloat(image.width) / window.width
        let sy = CGFloat(image.height) / window.height
        let px = pad.applying(CGAffineTransform(scaleX: sx, y: sy)).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !px.isEmpty, let sub = image.cropping(to: px) else { return nil }
        let w = 48, h = 24
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(sub, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h))
    }
    guard let x = cropDigest(a), let y = cropDigest(b) else { return false }
    let diff = zip(x, y).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    return diff < x.count * 4
}

struct NavQuery {
    let page: Int?
    let text: String
    let area: CGRect
    let context: String?
    var ocrMinimumConfidence: Float { page != nil ? 0.25 : 0.3 }
    init?(_ raw: [String: Any], size: CGSize) {
        guard let label = raw["text"] as? String, !label.isEmpty, label.count <= 100 else { return nil }
        text = label
        context = raw["context"] as? String
        if raw["kind"] as? String == "page_number" {
            guard let n = Int(label), (1...999999).contains(n), String(n) == label else { return nil }
            page = n
        } else if raw["kind"] as? String == "text" {
            page = nil
        } else {
            return nil
        }
        let w = size.width, h = size.height
        switch raw["region"] as? String {
        case "bottom_right": area = CGRect(x: w / 2, y: h * 0.75, width: w / 2, height: h / 4)
        case "bottom": area = CGRect(x: 0, y: h * 0.75, width: w, height: h / 4)
        case "window": area = CGRect(origin: .zero, size: size)
        default:
            guard let r = raw["region"] as? [Int], r.count == 4, r.allSatisfy({ (0...1000).contains($0) }),
                r[2] > 0, r[3] > 0, r[0] + r[2] <= 1000, r[1] + r[3] <= 1000
            else { return nil }
            area = CGRect(
                x: w * CGFloat(r[0]) / 1000, y: h * CGFloat(r[1]) / 1000,
                width: w * CGFloat(r[2]) / 1000, height: h * CGFloat(r[3]) / 1000)
        }
    }
    func ocrRegion(for size: CGSize) -> CGRect {
        area == CGRect(origin: .zero, size: size) && page != nil
            ? CGRect(x: 0, y: size.height * 0.75, width: size.width, height: size.height / 4)
            : area
    }
    func matches(_ tokens: [TargetToken], minimumConfidence: Float = 0) -> [TargetToken] {
        let local = tokens.filter { area.contains($0.rect) }
        if let page { return pageCandidates(page, tokens: local, minimumConfidence: minimumConfidence) }
        return local.filter { item in
            guard item.confidence >= minimumConfidence, item.text == text else { return false }
            guard let context else { return true }
            return tokens.contains {
                $0.confidence >= minimumConfidence && $0.text == context
                    && abs($0.rect.midY - item.rect.midY) < 12 && !$0.rect.intersects(item.rect)
            }
        }
    }
}

struct NavIndex {
    let nodes: [[String: Any]]
    let origin: CGPoint
    func rect(_ n: [String: Any]) -> CGRect? {
        guard let f = n["frame"] as? [String: Int], let x = f["x"], let y = f["y"], let w = f["width"],
            let h = f["height"], w > 0, h > 0
        else { return nil }
        return CGRect(x: CGFloat(x) - origin.x, y: CGFloat(y) - origin.y, width: CGFloat(w), height: CGFloat(h))
    }
    func labels(_ n: [String: Any]) -> Set<String> { Set(["title", "label", "value"].compactMap { n[$0] as? String }) }
    func tokens() -> [TargetToken] {
        nodes.flatMap { node -> [TargetToken] in
            guard let box = rect(node) else { return [] }
            return labels(node).map { TargetToken(text: $0, rect: box, confidence: 1) }
        }
    }
    func candidates(_ query: NavQuery) -> [TargetToken] {
        let hits = query.matches(tokens())
        // Chrome often exposes a button plus a static child with the same accessible name.
        let controls = nodes.compactMap { n -> CGRect? in
            guard n["_pressSignature"] != nil, labels(n).contains(query.text), let r = rect(n),
                hits.contains(where: { $0.rect == r })
            else { return nil }
            return r
        }
        var seen = Set<String>()
        return hits.filter { item in
            let isControl = controls.contains(item.rect)
            let shadowedByControl = controls.contains {
                $0 != item.rect && ($0.contains(item.rect) || (!isControl && item.rect.contains($0)))
            }
            return !shadowedByControl && seen.insert(NSStringFromRect(item.rect)).inserted
        }
    }
    // Only a single enabled next-page control on the same row may stand in for an absent number.
    func next(_ query: NavQuery) -> TargetToken? {
        guard let page = query.page, page > 1, selected(query) == String(page - 1), ready,
            !tokens().contains(where: { query.area.contains($0.rect) && $0.text == query.text })
        else { return nil }
        let current = pageCandidates(page - 1, tokens: tokens()).filter { query.area.contains($0.rect) }
        guard current.count == 1 else { return nil }
        let controls = nodes.compactMap { node -> TargetToken? in
            guard let r = rect(node), query.area.contains(r), abs(current[0].rect.midY - r.midY) < 7,
                r.midX > current[0].rect.midX, r.midX - current[0].rect.midX < 180,
                labels(node).contains("下一页"), node["_pressSignature"] != nil
            else { return nil }
            return TargetToken(text: "下一页", rect: r, confidence: 1)
        }
        return controls.count == 1 ? controls[0] : nil
    }
    func resolved(_ query: NavQuery) -> [TargetToken] {
        let exact = candidates(query)
        if exact.isEmpty, let next = next(query) { return [next] }
        return exact
    }
    func signature(_ query: NavQuery, _ box: CGRect) -> [String: String]? {
        let label = query.page != nil && next(query)?.rect == box ? "下一页" : query.text
        let matches = nodes.compactMap { n -> [String: String]? in
            guard let sig = n["_pressSignature"] as? [String: String], let r = rect(n),
                r.contains(CGPoint(x: box.midX, y: box.midY)),
                r.height <= 64, r.width <= (query.page == nil ? 600 : 55), query.area.contains(r),
                ["AXLink", "AXButton", "AXRadioButton", "AXTab", "AXMenuItem", "AXMenuButton", "AXCheckBox", "AXPopUpButton", "AXDisclosureTriangle"].contains(sig["role"] ?? ""),
                [sig["title"], sig["label"]].contains(label),
                [sig["title"], sig["label"]].allSatisfy({ $0 == "" || $0 == label })
            else { return nil }
            return sig
        }
        return matches.count == 1 ? matches[0] : nil
    }
    func selected(_ query: NavQuery) -> String? {
        let all = tokens().filter { query.area.contains($0.rect) }
        let values = nodes.filter { ($0["navSelected"] as? Bool) == true }.flatMap { node -> [String] in
            guard let box = rect(node), query.area.contains(box) else { return [] }
            return labels(node).filter { s in
                guard let n = Int(s), (1...999999).contains(n) else { return false }
                return pageCandidates(n, tokens: all).contains { $0.rect == box }
            }.map { $0 }
        }
        return values.count == 1 ? values.first : nil
    }
    func targetSelected(_ query: NavQuery) -> Bool {
        guard query.page == nil else { return false }
        return nodes.contains { node in
            (node["navSelected"] as? Bool) == true
                && labels(node).contains(query.text)
                && rect(node).map { query.area.contains($0) } == true
        }
    }
    var rows: [Set<String>] {
        nodes.compactMap { n in
            guard ["AXRow", "AXCell", "AXListItem"].contains(n["role"] as? String ?? ""),
                let box = rect(n), box.minX >= 0, box.minY >= 0, !labels(n).isEmpty || n["navRow"] != nil
            else { return nil }
            if let row=n["navRow"] as? Int { return [String(row)] }
            return labels(n)
        }
    }
    var notBusy: Bool {
        !nodes.contains {
            ($0["navBusy"] as? Bool) == true || $0["role"] as? String == "AXProgressIndicator"
                || labels($0).contains(where: { $0.hasPrefix("加载中") || $0 == "Loading" })
        }
    }
    var ready: Bool { notBusy && !rows.isEmpty }
    func heading(_ title: String) -> Bool {
        nodes.contains {
            ["AXHeading", "AXHeadingLevel"].contains($0["role"] as? String ?? "") && labels($0).contains(title)
                && rect($0) != nil
        }
    }
    // Chrome's own window furniture (traffic lights, tab-search icon) shifts by a point or two between
    // AX reads, so a whole-window comparison never stabilizes. Page content means the web area subtree.
    func inWebArea(_ n: [String: Any]) -> Bool {
        guard let box = rect(n), let area = nodes.first(where: { $0["role"] as? String == "AXWebArea" }),
            let web = rect(area) else { return true }
        return web.contains(box)
    }
    var fingerprint: Int {
        var hash = Hasher()
        for n in nodes where inWebArea(n) {
            hash.combine(n["role"] as? String); hash.combine(labels(n)); hash.combine(n["frame"] as? [String: Int])
            hash.combine(n["navRow"] as? Int)
            hash.combine(n["navSelected"] as? Bool); hash.combine(n["navBusy"] as? Bool)
        }
        return hash.finalize()
    }
}

// Cache keys are confined to a single immutable image instance, never shared between frames.
final class NavFrame: @unchecked Sendable {
    let id: String, owner: String, epoch: Int, pid: Int, wid: Int, frame: CGRect, image: CGImage?, index: NavIndex,
        complete: Bool
    let created = ProcessInfo.processInfo.systemUptime
    private let requestLock = NSLock()
    private var currentRequest: VNRecognizeTextRequest?
    private var cancelled = false
    var isCancelled: Bool {
        requestLock.lock(); defer { requestLock.unlock() }
        return cancelled
    }
    func cancel() {
        requestLock.lock(); cancelled = true; let request = currentRequest; requestLock.unlock()
        if let request { DispatchQueue.global().async { request.cancel() } }
    }
    private(set) var reads = 0
    private var cache = [String: [TargetToken]]()
    static let vision = DispatchQueue(label: "com.crabagent.target.vision", qos: .userInitiated)
    init(
        id: String, owner: String, epoch: Int, pid: Int, wid: Int, frame: CGRect, image: CGImage?,
        nodes: [[String: Any]], complete: Bool
    ) {
        self.id = id; self.owner = owner; self.epoch = epoch; self.pid = pid; self.wid = wid; self.frame = frame;
        self.image = image
        self.index = NavIndex(nodes: nodes, origin: frame.origin); self.complete = complete
    }
    // Access only from the serial Vision queue. Concurrent requests coalesce at this lookup.
    func read(_ region: CGRect, zoom: Int) -> [TargetToken]? {
        let key = "\(region.minX):\(region.minY):\(region.width):\(region.height):\(zoom)"
        let request = VNRecognizeTextRequest()
        requestLock.lock()
        guard !cancelled else { requestLock.unlock(); return nil }
        currentRequest = request; requestLock.unlock()
        defer { requestLock.lock(); currentRequest = nil; requestLock.unlock() }
        if let hit = cache[key] { return hit }
        guard let image, cache.count < 4, region != CGRect(origin: .zero, size: frame.size),
            let tokens = try? recognizeRegion(image, window: frame.size, region: region, zoom: zoom, request: request)
        else { return nil }
        reads += 1
        cache[key] = tokens
        return tokens
    }
    // Access only from the serial Vision queue.
    func resolveOcr(_ query: NavQuery) -> [TargetToken] {
        guard let image else { return [] }
        let region = query.ocrRegion(for: frame.size)
        // On 1x screenshots, single-digit pagination merges at zoom=1 ("1 2" -> "12"); try 3x first.
        let zooms = query.page != nil && image.width <= Int(frame.size.width) ? [3, 1] : [1, 3]
        for zoom in zooms {
            guard !isCancelled else { break }
            guard let tokens = read(region, zoom: zoom) else { continue }
            let boxes = query.matches(tokens, minimumConfidence: query.ocrMinimumConfidence)
            if !boxes.isEmpty { return boxes }
        }
        return []
    }
}

final class NavStore: @unchecked Sendable {
    static let shared = NavStore()
    private let lock = NSLock()
    private var frame: NavFrame?
    private var generation = 0
    private var claimed = false
    func invalidate(_ owner: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        if owner == nil || frame?.owner == owner || frame == nil {
            generation += 1; frame?.cancel(); frame = nil; claimed = false
        }
    }
    func version() -> Int { lock.lock(); defer { lock.unlock() }; return generation }
    func save(_ f: NavFrame, version: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard generation == version else { return false }
        frame?.cancel(); frame = f; claimed = false
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { [weak f] in
            self.lock.lock(); defer { self.lock.unlock() }
            if let f, self.frame === f { f.cancel(); self.frame = nil }
        }
        return true
    }
    func active(_ f: NavFrame, claim: Bool = false) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard frame === f, ProcessInfo.processInfo.systemUptime - f.created < 30, !claim || !claimed else {
            return false
        }
        if claim { claimed = true }; return true
    }
    func get(_ r: [String: Any]) -> NavFrame? {
        lock.lock(); defer { lock.unlock() }
        guard let f = frame, f.id == r["navID"] as? String, f.owner == r["navOwner"] as? String,
            f.epoch == r["previewEpoch"] as? Int, f.pid == r["pid"] as? Int, f.wid == r["windowId"] as? Int,
            ProcessInfo.processInfo.systemUptime - f.created < 30
        else { return nil }
        return f
    }
}
func navNode(_ element: AXUIElement, _ node: [String: Any]) -> [String: Any] {
    var n = node
    for (key, attr) in [("navSelected", "AXSelected"), ("navBusy", "AXBusy")] {
        var v: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, attr as CFString, &v) == .success, v as? Bool == true {
            n[key] = true
        }
    }
    if ["page", "true"].contains(axString(element, "AXARIACurrent") ?? "") { n["navSelected"] = true }
    if ["AXRow", "AXCell", "AXListItem"].contains(n["role"] as? String ?? ""),
       n["title"] == nil, n["label"] == nil, n["value"] == nil {
        // Chrome cells often expose their contents only on a static text child.
        let values = axChildren(element).prefix(8).compactMap { child -> String? in
            guard axString(child, kAXRoleAttribute) == "AXStaticText" else { return nil }
            return axString(child, kAXValueAttribute) ?? axString(child, kAXTitleAttribute)
        }
        if !values.isEmpty { n["navRow"] = values.hashValue }
    }
    return n
}

func saveNav(_ r: [String: Any], _ value: [String: Any], image: CGImage? = nil) -> [String: Any] {
    guard let version = r["navVersion"] as? Int, let owner = r["navOwner"] as? String,
        let epoch = r["targetEpoch"] as? Int,
        let pid = value["pid"] as? Int, let wid = value["windowId"] as? Int,
        let b = value["windowFrame"] as? [String: Int],
        let x = b["x"], let y = b["y"], let w = b["width"], let h = b["height"], sessionUnlocked(),
        !IsSecureEventInputEnabled()
    else { return value }
    let nodes = value["nodes"] as? [[String: Any]] ?? []
    let f = NavFrame(
        id: UUID().uuidString, owner: owner, epoch: epoch, pid: pid, wid: wid,
        frame: CGRect(x: x, y: y, width: w, height: h), image: image, nodes: nodes,
        complete: value["truncated"] as? Bool == false)
    guard NavStore.shared.save(f, version: version) else { return value }
    if r["navPrefetch"] as? Bool == true, image != nil,
        nodes.contains(where: { f.index.labels($0).contains(where: { $0.hasSuffix("条/页") || $0 == "下一页" }) }),
        !nodes.contains(where: {
            $0["_pressSignature"] != nil && f.index.labels($0).contains(where: { Int($0) != nil })
        })
    {
        NavFrame.vision.async { [weak f] in
            guard let f, NavStore.shared.active(f), sessionUnlocked() else { return }
            _ = f.read(
                CGRect(x: CGFloat(w) / 2, y: CGFloat(h) * 0.75, width: CGFloat(w) / 2, height: CGFloat(h) / 4), zoom: 1)
        }
    }
    var publicValue = value
    if value["backend"] as? String == "macos-visual" {
        publicValue["nodes"] = nodes.enumerated().compactMap { i, node -> [String: Any]? in
            if i < 120 || node["som_index"] != nil || node["_pressSignature"] != nil || !f.index.labels(node).isEmpty {
                return node
            }
            return nil
        }
    }
    if let visible = publicValue["nodes"] as? [[String:Any]] {
        publicValue["nodes"] = visible.map { node in
            var n=node; n.removeValue(forKey:"navRow"); return n
        }
    }
    return publicValue.merging(["navID": f.id, "targetPreview": 1, "targetEpoch": epoch, "navProtocol": 2]) { _, v in v
    }
}

func navFresh(_ f: NavFrame, _ r: [String: Any]) -> NavIndex? {
    guard NavStore.shared.active(f), !TakeoverState.shared.isTriggered, case .success = inputPreconditions(r),
        case .success(let obs) = observePayload(r), obs["truncated"] as? Bool == false,
        obs["windowFrame"] as? [String: Int] == r["expectedFrame"] as? [String: Int],
        let nodes = obs["nodes"] as? [[String: Any]], NavStore.shared.active(f)
    else { return nil }
    return NavIndex(nodes: nodes, origin: f.frame.origin)
}

func captureWindowImage(windowId: Int, pid: Int, expectedFrame: [String: Int]? = nil) async -> CGImage? {
    guard preflightScreenRecording() else { return nil }
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let cgWindowId = CGWindowID(exactly: windowId),
              let scWindow = content.windows.first(where: { $0.windowID == cgWindowId }),
              Int(scWindow.owningApplication?.processID ?? 0) == pid
        else { return nil }
        let frame = scWindow.frame
        let winW = max(1, Int(frame.width)), winH = max(1, Int(frame.height))
        if let expectedFrame {
            let currentFrame = ["x": Int(frame.origin.x), "y": Int(frame.origin.y), "width": winW, "height": winH]
            guard currentFrame == expectedFrame else { return nil }
        }
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        config.ignoreShadowsSingleWindow = true
        config.width = winW
        config.height = winH
        config.scalesToFit = true
        config.capturesAudio = false
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    } catch {
        return nil
    }
}

func navLocate(_ r: [String: Any]) -> Result<[String: Any], HelperError> {
    guard let f = NavStore.shared.get(r), let raw = r["previewQuery"] as? [String: Any],
        let q = NavQuery(raw, size: f.frame.size),
        case .success = inputPreconditions(r), !TakeoverState.shared.isTriggered
    else { return .failure(.preconditionFailed("STALE_OBSERVATION")) }
    guard let bounds = windowEntries().first(where: { $0["windowId"] as? Int == f.wid })?["bounds"] as? [String: Int],
        bounds == r["expectedFrame"] as? [String: Int]
    else { return .failure(.preconditionFailed("STALE_OBSERVATION")) }
    let ax = f.index.resolved(q)
    var boxes = ax, source = "ax", result: [String: Any] = ["previewEpoch": f.epoch]
    if ax.isEmpty, f.image != nil, preflightScreenRecording() {
        source = "ocr"
        boxes = f.resolveOcr(q)
    }
    guard NavStore.shared.active(f), case .success = inputPreconditions(r), !TakeoverState.shared.isTriggered else {
        return .failure(.preconditionFailed("STALE_OBSERVATION"))
    }
    guard windowEntries().first(where: { $0["windowId"] as? Int == f.wid })?["bounds"] as? [String: Int] == bounds
    else { return .failure(.preconditionFailed("STALE_OBSERVATION")) }
    let safe = isSafeNavQuery(q)
    result["source"] = source; result["candidateCount"] = boxes.count
    result["candidates"] = boxes.prefix(5).map { ["x": Int($0.rect.midX.rounded()), "y": Int($0.rect.midY.rounded())] }
    if !safe { result["blocked"] = "high_risk" }
    if safe && boxes.count == 1 {
        if source == "ax" {
            result["canCommit"] =
                f.complete
                && (f.index.signature(q, boxes[0].rect) != nil || f.index.selected(q) == q.text
                    || (q.page == nil && (f.index.heading(q.text) || f.index.targetSelected(q))))
        } else {
            let box = boxes[0].rect
            let globalPt = CGPoint(x: f.frame.origin.x + box.midX.rounded(), y: f.frame.origin.y + box.midY.rounded())
            result["canCommit"] = isValidOcrBox(box, in: f.frame.size, isPage: q.page != nil)
                && navVisible(f.wid, globalPt)
        }
    } else {
        result["canCommit"] = false
    }
    if result["canCommit"] as? Bool != true, let image = f.image, preflightScreenRecording() {
        let center = boxes.first?.rect ?? q.area
        let cropPt = CGRect(x: center.midX - 240, y: center.midY - 90, width: 480, height: 180).intersection(q.area)
        let sx = CGFloat(image.width) / f.frame.width, sy = CGFloat(image.height) / f.frame.height
        let cropPx = cropPt.applying(CGAffineTransform(scaleX: sx, y: sy)).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if !cropPx.isEmpty, let part = image.cropping(to: cropPx),
            let jpeg = NSBitmapImageRep(cgImage: part).representation(
                using: .jpeg, properties: [.compressionFactor: 0.85])
        {
            result["detail"] = "data:image/jpeg;base64," + jpeg.base64EncodedString()
        }
    }
    return .success(result)
}

func navCommit(_ r: [String: Any]) async -> Result<[String: Any], HelperError> {
    let store = NavStore.shared
    var result: [String: Any] = [
        "execution": "not_executed", "verification": "not_checked", "attempts": 0, "source": "ax", "results": [],
    ]
    guard let f = store.get(r), store.active(f, claim: true), TakeoverState.shared.isDaemon,
        !TakeoverState.shared.isTriggered, TakeoverMonitor.shared.available,
        let raw = r["navQuery"] as? [String: Any], let q = NavQuery(raw, size: f.frame.size),
        isSafeNavQuery(q), case .success = inputPreconditions(r),
        windowEntries().first(where: { $0["windowId"] as? Int == f.wid })?["bounds"] as? [String: Int]
            == r["expectedFrame"] as? [String: Int]
    else { return .success(result) }
    result["verification"] = "ambiguous"
    TakeoverState.shared.arm(); defer { TakeoverState.shared.disarm() }

    let axBoxes = f.complete ? f.index.resolved(q) : []
    if !axBoxes.isEmpty {
        guard axBoxes.count == 1, let before = navFresh(f, r), before.fingerprint == f.index.fingerprint,
            before.resolved(q).count == 1
        else { return .success(result) }
        let selected = before.selected(q)
        if q.page != nil && selected == nil { return .success(result) }
        let already = q.page != nil ? selected == q.text : (before.heading(q.text) || before.targetSelected(q))
        if !already {
            guard (q.page == nil || (selected != nil && (before.rows.isEmpty ? before.notBusy : before.ready))),
                let sig = f.index.signature(q, axBoxes[0].rect),
                before.signature(q, axBoxes[0].rect) == sig,
                store.active(f), !TakeoverState.shared.isTriggered
            else { return .success(result) }
            var press = r; press["signature"] = sig
            if case .failure(let e) = performPressElement(press) {
                if e.description.contains("OUTCOME_UNKNOWN") {
                    result["execution"] = "unknown"; result["attempts"] = 1; result["verification"] = "unverified"
                }
                return .success(result)
            }
            result["execution"] = "executed"; result["attempts"] = 1
        }
        result["verification"] = "unverified"
        let end = ProcessInfo.processInfo.systemUptime + 2.4
        var last: Int?, stable = 0, unchanged = false
        while ProcessInfo.processInfo.systemUptime < end {
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard let now = navFresh(f, r) else { return .success(result) }
            let fingerprint = now.fingerprint
            stable = fingerprint == last ? stable + 1 : 1; last = fingerprint
            if q.page != nil {
                let isReady = !before.rows.isEmpty ? now.ready : now.notBusy
                let changed = already || (!before.rows.isEmpty ? now.rows != before.rows : fingerprint != before.fingerprint)
                if stable >= 2 && isReady && now.selected(q) == q.text && changed {
                    result["verification"] = "verified"
                    result["evidence"] = ["selected_page": q.text, "list_ready": true] as [String: Any]
                    break
                }
                unchanged = !already && stable >= 2 && isReady && fingerprint == before.fingerprint
            } else {
                let hasHeading = now.heading(q.text)
                let isSelected = now.targetSelected(q)
                if stable >= 2 && now.notBusy && (hasHeading || isSelected) && (already || fingerprint != before.fingerprint) {
                    var ev: [String: Any] = ["list_ready": now.ready || now.notBusy]
                    if hasHeading {
                        ev["target_heading"] = q.text
                        ev["report_heading"] = q.text
                    } else {
                        ev["target_selected"] = q.text
                    }
                    result["verification"] = "verified"
                    result["evidence"] = ev
                    break
                }
                if !already && stable >= 2 && now.notBusy && fingerprint != before.fingerprint {
                    result["evidence"] = ["target": q.text, "page_changed": true, "ready": now.notBusy] as [String: Any]
                    break
                }
                unchanged = !already && stable >= 2 && now.notBusy && fingerprint == before.fingerprint
            }
        }
        if unchanged && result["verification"] as? String == "unverified" { result["verification"] = "unchanged" }
        if store.active(f), !TakeoverState.shared.isTriggered, case .success = inputPreconditions(r),
            case .success(let post) = await observeVisualPayload(r), post["pid"] as? Int == f.pid, post["navID"] != nil,
            store.version() == r["navVersion"] as? Int
        {
            if result["verification"] as? String == "verified" {
                var key = r; key["navID"] = post["navID"]
                guard let final = store.get(key)?.index else {
                    result["verification"] = "unverified"; result.removeValue(forKey: "evidence"); return .success(result)
                }
                let finalOk: Bool
                if q.page != nil {
                    let isReady = !before.rows.isEmpty ? final.ready : final.notBusy
                    let changed = already || (!before.rows.isEmpty ? final.rows != before.rows : final.fingerprint != before.fingerprint)
                    finalOk = isReady && final.selected(q) == q.text && changed
                } else {
                    finalOk = final.notBusy && (final.heading(q.text) || final.targetSelected(q))
                        && (already || final.fingerprint != before.fingerprint)
                }
                if post["truncated"] as? Bool != false || !finalOk {
                    result["verification"] = "unverified"; result.removeValue(forKey: "evidence")
                }
            }
            result["postObservation"] = post
        }
        return .success(result)
    }

    // OCR coordinate commit path (for apps/browsers without an exposed AX web tree).
    guard let beforeImage = f.image, preflightScreenRecording() else { return .success(result) }
    result["source"] = "ocr"
    let ocrBoxes: [TargetToken] = await withCheckedContinuation { cont in
        NavFrame.vision.async {
            cont.resume(returning: store.active(f) ? f.resolveOcr(q) : [])
        }
    }
    guard ocrBoxes.count == 1 else { return .success(result) }
    let box = ocrBoxes[0].rect
    guard isValidOcrBox(box, in: f.frame.size, isPage: q.page != nil) else { return .success(result) }
    let winX = Int(box.midX.rounded()), winY = Int(box.midY.rounded())
    let globalPt = CGPoint(x: f.frame.origin.x + CGFloat(winX), y: f.frame.origin.y + CGFloat(winY))
    guard navVisible(f.wid, globalPt), store.active(f), !TakeoverState.shared.isTriggered else {
        return .success(result)
    }
    // Pre-click live verification: ensure window and target neighborhood have not changed since observation.
    guard let liveBefore = await captureWindowImage(windowId: f.wid, pid: f.pid, expectedFrame: r["expectedFrame"] as? [String: Int]),
          framesMatch(beforeImage, liveBefore),
          patchMatches(beforeImage, liveBefore, window: f.frame.size, around: box),
          store.active(f), !TakeoverState.shared.isTriggered
    else {
        if store.active(f), !TakeoverState.shared.isTriggered, case .success = inputPreconditions(r),
           case .success(let post) = await observeVisualPayload(r), post["pid"] as? Int == f.pid, post["navID"] != nil,
           store.version() == r["navVersion"] as? Int
        {
            result["postObservation"] = post
        }
        return .success(result)
    }
    var clickReq: [String: Any] = [
        "windowId": f.wid,
        "pid": f.pid,
        "allowlist": r["allowlist"] ?? [],
        "coordSpace": "window",
        "x": winX,
        "y": winY,
        "_hudStatus": q.page != nil ? "定位点击第 \(q.text) 页" : "定位点击「\(q.text.prefix(12))」",
    ]
    if let button = r["button"] { clickReq["button"] = button }
    switch performClick(clickReq) {
    case .success:
        result["execution"] = "executed"
        result["attempts"] = 1
        result["verification"] = "unverified"
    case .failure:
        result["verification"] = "not_checked"
        return .success(result)
    }

    // Wait for two consecutive identical frames (min 300ms, ceiling 3.0s) without mutating NavStore.
    let settleStart = ProcessInfo.processInfo.systemUptime
    let deadline = settleStart + 3.0
    var settled = false
    var settledMs = 0
    var previousImg: CGImage?
    var finalImg: CGImage?
    try? await Task.sleep(nanoseconds: 300_000_000)
    while ProcessInfo.processInfo.systemUptime < deadline {
        if !store.active(f) || TakeoverState.shared.isTriggered { break }
        if let curr = await captureWindowImage(windowId: f.wid, pid: f.pid) {
            finalImg = curr
            if let prev = previousImg, framesMatch(prev, curr) {
                settled = true
                settledMs = Int((ProcessInfo.processInfo.systemUptime - settleStart) * 1000)
                break
            }
            previousImg = curr
        }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }
    if !settled {
        settledMs = Int((ProcessInfo.processInfo.systemUptime - settleStart) * 1000)
    }
    let visualChanged: Bool
    if let finalImg {
        visualChanged = !framesMatch(beforeImage, finalImg)
            || !patchMatches(beforeImage, finalImg, window: f.frame.size, around: box)
    } else {
        visualChanged = true
    }
    if settled && !visualChanged {
        result["verification"] = "unchanged"
    } else {
        result["verification"] = "unverified"
    }
    result["evidence"] = [
        "visual_changed": visualChanged,
        "settled": settled,
        "settled_ms": settledMs,
        "clicked": ["x": winX, "y": winY],
    ] as [String: Any]
    if store.active(f), !TakeoverState.shared.isTriggered, case .success = inputPreconditions(r),
        case .success(let post) = await observeVisualPayload(r), post["pid"] as? Int == f.pid, post["navID"] != nil,
        store.version() == r["navVersion"] as? Int
    {
        result["postObservation"] = post
    }
    return .success(result)
}

func navVisible(_ wid: Int, _ point: CGPoint) -> Bool {
    let myPid = Int(ProcessInfo.processInfo.processIdentifier)
    let parentPid = Int(getppid())
    let windows =
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        ?? []
    for entry in windows {
        let ownerPid = entry[kCGWindowOwnerPID as String] as? Int
        let layer = entry[kCGWindowLayer as String] as? Int ?? 0
        if ownerPid == myPid || (ownerPid == parentPid && layer > 0) { continue }
        guard let b = entry[kCGWindowBounds as String] as? [String: Any],
            let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.contains(point)
        else { continue }
        return entry[kCGWindowNumber as String] as? Int == wid
    }
    return false
}

func ocrLinesForWindow(windowId: Int) async -> (frame: CGRect, lines: [OcrLine])? {
    guard preflightScreenRecording() else { return nil }
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let cgWindowId = CGWindowID(exactly: windowId),
              let scWindow = content.windows.first(where: { $0.windowID == cgWindowId }) else {
            return nil
        }
        let frame = scWindow.frame
        guard frame.width > 10, frame.height > 10 else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        // Explicitly strip window drop shadows so image coordinates map 1:1 to scWindow.frame.
        config.ignoreShadowsSingleWindow = true
        // Capture at up to 2x resolution (capped at 2880px) for crisp CJK text recognition.
        let scale = min(2.0, 2880.0 / max(frame.width, frame.height))
        config.width = max(1, Int(frame.width * scale))
        config.height = max(1, Int(frame.height * scale))
        config.scalesToFit = true
        config.capturesAudio = false
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        // languageCorrection: true triggers heavy CJK beam-search over numeric tables & watermarks
        // (~19s on a 1920x1170 spreadsheet, blowing past the 15s daemon timeout); false runs in ~0.5s
        // with identical .accurate recognition accuracy (matching recognizeRegion).
        var lines = try recognizeLines(image, frame: frame, languageCorrection: false)
        // Sort in reading order: top-to-bottom, left-to-right within the same visual line.
        lines.sort { a, b in
            if abs(a.rect.minY - b.rect.minY) > 10 { return a.rect.minY < b.rect.minY }
            return a.rect.minX < b.rect.minX
        }
        return (frame, lines)
    } catch {
        return nil
    }
}

// Build a chain of up to `maxLines` consecutive lines belonging to the same visual column
// starting at `startIdx` (skipping unrelated columns like sidebars to the left/right).
func sameColumnChain(lines: [OcrLine], startIdx: Int, maxLines: Int = 6) -> [Int] {
    var chain = [startIdx]
    var colMinX = lines[startIdx].rect.minX
    var colMaxX = lines[startIdx].rect.maxX
    var lastRect = lines[startIdx].rect
    for i in (startIdx + 1)..<lines.count {
        if chain.count >= maxLines { break }
        let r = lines[i].rect
        // Same-row continuation immediately to the right (e.g. rank number "4" + title text).
        let sameRow = abs(r.midY - lastRect.midY) <= max(10, lastRect.height * 0.65)
            && r.minX >= lastRect.maxX - 8 && r.minX - lastRect.maxX < 48
        if sameRow {
            chain.append(i)
            colMinX = min(colMinX, r.minX)
            colMaxX = max(colMaxX, r.maxX)
            lastRect = lastRect.union(r)
            continue
        }
        // Next line down in the same horizontal column.
        let vGap = r.minY - lastRect.maxY
        if vGap < -6 { continue }
        if vGap > max(38, lastRect.height * 2.4) { break }
        let overlap = min(colMaxX, r.maxX) - max(colMinX, r.minX)
        let leftAligned = abs(r.minX - colMinX) <= 45
        if overlap > -16 || leftAligned {
            chain.append(i)
            colMinX = min(colMinX, r.minX)
            colMaxX = max(colMaxX, r.maxX)
            lastRect = r
        }
    }
    return chain
}

func charBigrams(_ s: String) -> [String] {
    let chars = Array(s)
    if chars.count < 2 { return chars.map { String($0) } }
    var out: [String] = []
    out.reserveCapacity(chars.count - 1)
    for i in 0..<(chars.count - 1) {
        out.append(String([chars[i], chars[i + 1]]))
    }
    return out
}

// Match a single- or multi-line query across same-column OCR lines (exact normalized first,
// then character-bigram fuzzy fallback to tolerate minor OCR misreads).
func matchPhraseIndices(lines: [OcrLine], query: String) -> (indices: [Int], exactSingle: Bool)? {
    let normQuery = normalizeOcrQuery(query)
    guard !normQuery.isEmpty else { return nil }

    // 1. Exact single-line match first.
    if let idx = lines.firstIndex(where: { $0.text.contains(query) || $0.normalized.contains(normQuery) }) {
        return ([idx], true)
    }

    // 2. Multi-line wrapped match across same-column lines (e.g. a 2-3 line wrapped headline).
    for start in 0..<lines.count {
        let chain = sameColumnChain(lines: lines, startIdx: start, maxLines: 6)
        var joined = ""
        var spans: [(lineIdx: Int, startOff: Int, endOff: Int)] = []
        for idx in chain {
            let sOff = joined.count
            joined += lines[idx].normalized
            spans.append((idx, sOff, joined.count))
        }
        if let range = joined.range(of: normQuery) {
            let mStart = joined.distance(from: joined.startIndex, to: range.lowerBound)
            let mEnd = joined.distance(from: joined.startIndex, to: range.upperBound)
            let hit = spans.filter { $0.endOff > mStart && $0.startOff < mEnd }.map { $0.lineIdx }
            if !hit.isEmpty { return (hit, false) }
        }
    }

    // 3. Fuzzy character-bigram recall fallback (tolerates 1-2 OCR character typos).
    let qBigrams = charBigrams(normQuery)
    guard !qBigrams.isEmpty else { return nil }
    let qSet = Set(qBigrams)
    var bestScore = 0.0
    var bestHit: [Int] = []
    for start in 0..<lines.count {
        let chain = sameColumnChain(lines: lines, startIdx: start, maxLines: 4)
        var acc = ""
        var used: [Int] = []
        for idx in chain {
            acc += lines[idx].normalized
            used.append(idx)
            let candSet = Set(charBigrams(acc))
            let hits = qSet.intersection(candSet).count
            let recall = Double(hits) / Double(qSet.count)
            // Prefer higher recall; on ties prefer tighter spans (fewer extra chars).
            let precision = candSet.isEmpty ? 0.0 : Double(hits) / Double(candSet.count)
            let score = recall * 0.85 + precision * 0.15
            if recall >= 0.62 && score > bestScore {
                bestScore = score
                bestHit = used
            }
        }
    }
    return bestHit.isEmpty ? nil : (bestHit, false)
}

func matchOcrRect(lines: [OcrLine], startText: String, endText: String?) -> CGRect? {
    guard let startMatch = matchPhraseIndices(lines: lines, query: startText),
          let firstIdx = startMatch.indices.first else {
        return nil
    }
    guard let rawEnd = endText, !rawEnd.isEmpty else {
        if startMatch.exactSingle && startMatch.indices.count == 1 {
            let tight = tightSubstringRect(line: lines[firstIdx], query: startText)
            return tight.insetBy(dx: -7, dy: -5)
        }
        var union = lines[firstIdx].rect
        for idx in startMatch.indices.dropFirst() { union = union.union(lines[idx].rect) }
        return union.insetBy(dx: -7, dy: -5)
    }

    // Multi-paragraph span: find endText at or after firstIdx in a compatible horizontal column.
    let subLines = Array(lines[firstIdx...])
    guard let endRel = matchPhraseIndices(lines: subLines, query: rawEnd),
          let relLast = endRel.indices.last else {
        var union = lines[firstIdx].rect
        for idx in startMatch.indices.dropFirst() { union = union.union(lines[idx].rect) }
        return union.insetBy(dx: -7, dy: -5)
    }
    let endIdx = firstIdx + relLast
    let startRect = lines[firstIdx].rect
    let endRect = lines[endIdx].rect
    let colMinX = min(startRect.minX, endRect.minX) - 55
    let colMaxX = max(startRect.maxX, endRect.maxX) + 90
    var union = startRect.union(endRect)
    for i in firstIdx...endIdx {
        let r = lines[i].rect
        if r.minX <= colMaxX && r.maxX >= colMinX {
            union = union.union(r)
        }
    }
    return union.insetBy(dx: -7, dy: -5)
}

func performOverlayAnnotate(_ request: [String: Any]) async -> Result<[String: Any], HelperError> {
    guard let rawItems = request["annotations"] as? [[String: Any]], (1...12).contains(rawItems.count) else {
        return .failure(.badRequest("annotations must be an array of 1..12 items"))
    }
    if TakeoverState.shared.isDaemon {
        TakeoverMonitor.shared.startIfPossible()
        TakeoverState.shared.reset()
    }
    let defaultSpace = (request["coordSpace"] as? String ?? request["coord_space"] as? String ?? "window").lowercased()
    var winOrigin = CGPoint.zero
    var winSize = CGSize.zero
    let windowId = request["windowId"] as? Int
    if let windowId,
       let entry = windowEntries().first(where: { $0["windowId"] as? Int == windowId }),
       let bounds = entry["bounds"] as? [String: Any],
       let bx = bounds["x"] as? Int, let by = bounds["y"] as? Int,
       let bw = bounds["width"] as? Int, let bh = bounds["height"] as? Int {
        winOrigin = CGPoint(x: bx, y: by)
        winSize = CGSize(width: bw, height: bh)
    }

    // Run Vision OCR once if any annotation asks for text snapping.
    let needsOcr = rawItems.contains(where: {
        let mt = ($0["match_text"] as? String ?? $0["matchText"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !mt.isEmpty
    })
    var ocrLines: [OcrLine] = []
    if needsOcr, let windowId, let ocr = await ocrLinesForWindow(windowId: windowId) {
        winOrigin = ocr.frame.origin
        winSize = ocr.frame.size
        ocrLines = ocr.lines
    }

    var parsed: [OverlayAnnotation] = []
    var snappedCount = 0
    var hasCard = false
    for item in rawItems {
        let kind = (item["kind"] as? String ?? "box").lowercased()
        if kind == "card" { hasCard = true }
        let label = String((item["label"] as? String ?? "").prefix(120))
        let title = String((item["title"] as? String ?? "").prefix(120))
        let body = String((item["body"] as? String ?? "").prefix(1200))
        let bullets = (item["bullets"] as? [String] ?? []).prefix(10).map { String($0.prefix(240)) }
        let footer = String((item["footer"] as? String ?? "").prefix(240))
        let colorName = item["color"] as? String ?? "blue"

        let matchText = (item["match_text"] as? String ?? item["matchText"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let matchEnd = (item["match_end_text"] as? String ?? item["matchEndText"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        var rect: CGRect? = nil
        if !matchText.isEmpty, !ocrLines.isEmpty,
           let snapped = matchOcrRect(lines: ocrLines, startText: matchText, endText: matchEnd.isEmpty ? nil : matchEnd) {
            rect = snapped
            snappedCount += 1
        }
        if rect == nil {
            let x = item["x"] as? Int ?? 0
            let y = item["y"] as? Int ?? 0
            let defaultW = kind == "card" ? 304 : 48
            let defaultH = kind == "card" ? 160 : 48
            let rawW = item["width"] as? Int ?? defaultW
            let rawH = item["height"] as? Int ?? defaultH
            let space = (item["coordSpace"] as? String ?? defaultSpace).lowercased()
            if space == "window" {
                let w = CGFloat(max(24, rawW))
                let h = CGFloat(max(24, rawH))
                let rx = kind == "circle" ? winOrigin.x + CGFloat(x) - w / 2 : winOrigin.x + CGFloat(x)
                let ry = kind == "circle" ? winOrigin.y + CGFloat(y) - h / 2 : winOrigin.y + CGFloat(y)
                rect = CGRect(x: rx, y: ry, width: w, height: h)
            } else if space == "normalized", winSize.width > 0, winSize.height > 0 {
                let gx = winOrigin.x + CGFloat(max(0, min(1000, x))) / 1000.0 * winSize.width
                let gy = winOrigin.y + CGFloat(max(0, min(1000, y))) / 1000.0 * winSize.height
                let w = item["width"] != nil ? max(24, CGFloat(max(1, min(1000, rawW))) / 1000.0 * winSize.width) : CGFloat(defaultW)
                let h = item["height"] != nil ? max(24, CGFloat(max(1, min(1000, rawH))) / 1000.0 * winSize.height) : CGFloat(defaultH)
                let rx = kind == "circle" ? gx - w / 2 : gx
                let ry = kind == "circle" ? gy - h / 2 : gy
                rect = CGRect(x: rx, y: ry, width: w, height: h)
            } else {
                let w = CGFloat(max(24, rawW))
                let h = CGFloat(max(24, rawH))
                let rx = kind == "circle" ? CGFloat(x) - w / 2 : CGFloat(x)
                let ry = kind == "circle" ? CGFloat(y) - h / 2 : CGFloat(y)
                rect = CGRect(x: rx, y: ry, width: w, height: h)
            }
        }
        parsed.append(OverlayAnnotation(
            kind: kind,
            rect: rect!,
            label: label,
            title: title,
            body: body,
            bullets: bullets,
            footer: footer,
            colorName: colorName
        ))
    }
    let defaultTtl = hasCard ? 30.0 : 15.0
    let ttl = max(1.0, min(120.0, request["ttlSeconds"] as? Double ?? defaultTtl))
    OverlayController.shared.showAnnotations(parsed, ttlSeconds: ttl)
    return .success([
        "annotated": parsed.count,
        "ocrSnapped": snappedCount,
        "ocrLineCount": ocrLines.count,
        "ttlSeconds": ttl,
    ])
}

// Macro batch execution: runs 1..6 steps in one helper roundtrip with optional post-action visual capture.
func performAct(_ request: [String: Any]) async -> Result<[String: Any], HelperError> {
    guard let steps = request["steps"] as? [[String: Any]], (1...6).contains(steps.count) else {
        return .failure(.badRequest("steps must be an array of 1..6 actions"))
    }
    guard let windowId = request["windowId"] as? Int else {
        return .failure(.badRequest("windowId is required"))
    }
    if TakeoverState.shared.isDaemon {
        TakeoverMonitor.shared.startIfPossible()
        TakeoverState.shared.arm()
    }
    defer {
        if TakeoverState.shared.isDaemon {
            TakeoverState.shared.disarm()
        }
    }
    showWindowBorderIfKnown(request, status: "准备执行 \(steps.count) 步操作")
    let allowlist = request["allowlist"] as? [String] ?? []
    let pid = request["pid"] as? Int
    let defaultCoordSpace = request["coordSpace"] as? String ?? request["coord_space"] as? String ?? "window"
    let observeAfter = (request["observeAfter"] as? Bool) ?? false
    let som = (request["som"] as? Bool) ?? true

    let stepLabels: [String: String] = [
        "click": "点击", "double_click": "双击", "right_click": "右键",
        "move": "移动光标", "drag": "拖拽", "press_element": "点击控件",
        "type": "输入文本", "key": "按键", "scroll": "滚动", "wait": "等待",
    ]
    var stepResults: [[String: Any]] = []
    for (idx, step) in steps.enumerated() {
        if TakeoverState.shared.isTriggered {
            return .success([
                "ok": false,
                "error": "USER_TAKEOVER: \(TakeoverState.shared.triggerReason)",
                "status": "takeover",
                "results": stepResults,
            ])
        }
        guard let kind = step["type"] as? String else {
            return .failure(.badRequest("step \(idx) missing type"))
        }
        let hudStep = "步骤 \(idx + 1)/\(steps.count) · \(stepLabels[kind] ?? kind)"
        if kind == "wait" {
            showWindowBorderIfKnown(request, status: hudStep)
            let ms = max(10, min(3000, step["duration_ms"] as? Int ?? 200))
            let slices = max(1, ms / 20)
            for _ in 0..<slices {
                if TakeoverState.shared.isTriggered {
                    return .success([
                        "ok": false,
                        "error": "USER_TAKEOVER: \(TakeoverState.shared.triggerReason)",
                        "status": "takeover",
                        "results": stepResults,
                    ])
                }
                usleep(20_000)
            }
            stepResults.append(["type": "wait", "status": "executed", "duration_ms": ms])
            continue
        }
        var subReq = step
        subReq["windowId"] = windowId
        if let pid { subReq["pid"] = pid }
        subReq["allowlist"] = allowlist
        subReq["_hudStatus"] = hudStep
        if subReq["coordSpace"] == nil && subReq["coord_space"] == nil {
            subReq["coordSpace"] = defaultCoordSpace
        }
        let stepOutcome: Result<[String: Any], HelperError>
        switch kind {
        case "click":
            stepOutcome = performClick(subReq)
        case "double_click":
            stepOutcome = performDoubleClick(subReq)
        case "right_click":
            subReq["button"] = "right"
            stepOutcome = performClick(subReq)
        case "move":
            stepOutcome = performMove(subReq)
        case "drag":
            stepOutcome = performDrag(subReq)
        case "press_element":
            stepOutcome = performPressElement(subReq)
        case "type":
            stepOutcome = performType(subReq)
        case "key":
            stepOutcome = performKey(subReq)
        case "scroll":
            stepOutcome = performScroll(subReq)
        default:
            return .failure(.badRequest("unsupported act step type: \(kind)"))
        }
        switch stepOutcome {
        case .success(let payload):
            stepResults.append(["type": kind, "status": "executed", "result": payload])
            if idx + 1 < steps.count { usleep(40_000) }
        case .failure(let error):
            // Surface allowlist / frontmost errors directly when failing on step 0 so Python's
            // automatic allow/activate recovery flow works identically to single-action tools.
            if idx == 0 { return .failure(error) }
            return .success([
                "ok": false,
                "error": error.description,
                "results": stepResults + [["type": kind, "status": "failed", "error": error.description]],
            ])
        }
    }

    var response: [String: Any] = ["results": stepResults, "completed": stepResults.count]
    if observeAfter && !TakeoverState.shared.isTriggered {
        // A real report page took longer than one fixed delay to render after a click; capturing
        // too early returned the pre-click list and made a successful hit look like a miss.
        // Wait for two identical consecutive frames instead, bounded by a ceiling.
        var capture = request
        capture["som"] = som
        var settled = false
        var previous: CGImage?
        let deadline = ProcessInfo.processInfo.systemUptime + 3.0
        // Never return the stale pre-action frame: one mandatory minimum wait first.
        usleep(300_000)
        repeat {
            if case .success(let visual) = await observeVisualPayload(capture) {
                if let url = visual["dataUrl"] as? String, let payload = url.split(separator: ",", maxSplits: 1).last,
                   let data = Data(base64Encoded: String(payload)), let image = NSBitmapImageRep(data: data)?.cgImage {
                    if let previous, framesMatch(previous, image) {
                        response["postObservation"] = visual
                        response["settledMs"] = Int((ProcessInfo.processInfo.systemUptime - (deadline - 3.0)) * 1000)
                        settled = true
                        break
                    }
                    previous = image
                } else {
                    response["postObservation"] = visual
                    settled = true
                    break
                }
            }
            if TakeoverState.shared.isTriggered { break }
            usleep(200_000)
        } while ProcessInfo.processInfo.systemUptime < deadline
        if !settled {
            // Ceiling hit: hand back the last frame rather than nothing, flagged as unsettled.
            if case .success(let visual) = await observeVisualPayload(capture) {
                response["postObservation"] = visual
                response["settled"] = false
            }
        }
    }
    return .success(response)
}

// MARK: - dispatch

func handleRequest(_ request: [String: Any]) async -> Result<[String: Any], HelperError> {
    guard let command = request["command"] as? String else { return .failure(.badRequest("missing command")) }
    if command == "observe", request["previewQuery"] != nil { return navLocate(request) }
    if command == "capture", request["targetPreview"] != nil {
        var packet=request;packet["som"]=request["som"] as? Bool ?? false
        return await observeVisualPayload(packet)
    }
    if command == "nav_commit" { return await navCommit(request) }
    if command == "observe", request["targetPreview"] != nil { return observePayload(request).map { saveNav(request,$0) } }
    switch command {
    case "ping":
        return .success(["pong": true, "mode": "daemon"])
    case "permissions":
        return .success(["permissions": permissionsPayload()])
    case "request_permissions":
        // Standard TCC flow: prompting variants register this binary in the
        // Accessibility / Screen Recording panes and surface the system dialog.
        let promptAX = AXIsProcessTrustedWithOptions(
            [kAXTrustedCheckOptionPrompt.takeRetainedValue(): true] as CFDictionary
        )
        let promptScreen = CGRequestScreenCaptureAccess()
        return .success(["permissions": permissionsPayload().merging([
            "accessibilityPrompted": promptAX, "screenRecordingPrompted": promptScreen,
        ]) { _, new in new }])
    case "windows":
        return .success(windowsPayload())
    case "observe":
        return observePayload(request)
    case "observe_visual":
        return await observeVisualPayload(request)
    case "press_element":
        return performPressElement(request)
    case "set_value":
        return performSetValue(request)
    case "capture":
        if (request["som"] as? Bool) == true {
            return await observeVisualPayload(request)
        }
        return await capturePayload(request)
    case "activate":
        return await performActivate(request)
    case "click":
        return performClick(request)
    case "double_click":
        return performDoubleClick(request)
    case "right_click":
        var clickRequest = request
        clickRequest["button"] = "right"
        return performClick(clickRequest)
    case "move":
        return performMove(request)
    case "drag":
        return performDrag(request)
    case "type":
        return performType(request)
    case "key":
        return performKey(request)
    case "act":
        return await performAct(request)
    case "hold_game_keys":
        return performGameHold(request)
    case "game_plan":
        return performGamePlan(request)
    case "scroll":
        return performScroll(request)
    case "overlay_border":
        return performOverlayBorder(request)
    case "overlay_ripple":
        return performOverlayRipple(request)
    case "overlay_annotate":
        return await performOverlayAnnotate(request)
    case "overlay_clear":
        OverlayController.shared.clearAll()
        return .success(["cleared": true])
    case "takeover_arm":
        TakeoverMonitor.shared.startIfPossible()
        TakeoverState.shared.arm()
        return .success(["armed": true])
    case "takeover_disarm":
        TakeoverState.shared.disarm()
        return .success(["armed": false])
    case "takeover_reset":
        TakeoverState.shared.reset()
        return .success(["triggered": false])
    case "takeover_status":
        return .success([
            "armed": TakeoverState.shared.isArmed,
            "triggered": TakeoverState.shared.isTriggered,
            "reason": TakeoverState.shared.triggerReason,
        ])
    case "curtain_enter":
        let ttl = (request["ttlSeconds"] as? Int) ?? 7200
        let subtitle = request["subtitle"] as? String
        return CurtainController.shared.enter(ttlSeconds: ttl, subtitle: subtitle)
    case "curtain_exit":
        let lockScreen = (request["lockScreen"] as? Bool) ?? true
        return .success(CurtainController.shared.exit(lockScreen: lockScreen))
    case "curtain_status":
        return .success(["curtain": CurtainController.shared.statusPayload()])
    default:
        return .failure(.unknownCommand(command))
    }
}

let inputCommands: Set<String> = [
    "nav_commit",
    "activate", "press_element", "set_value", "click", "double_click", "right_click",
    "move", "drag", "type", "key", "act", "hold_game_keys", "game_plan", "scroll",
]

func respondWithId(_ payload: [String: Any], reqId: Any?) {
    var out = payload
    if let reqId { out["id"] = reqId }
    respond(out)
}

func runDaemon(secret: String) {
    TakeoverState.shared.setDaemonMode(true)
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    _ = CGMainDisplayID()
    TakeoverMonitor.shared.startIfPossible()

    for name in ["com.apple.screenIsLocked", "com.apple.screensaver.didstart"] {
        _ = DistributedNotificationCenter.default().addObserver(forName:Notification.Name(name),object:nil,queue:nil) { _ in
            NavStore.shared.invalidate()
            CurtainController.shared.handleExternalLock()
        }
    }
    _ = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:nil) { _ in NavStore.shared.invalidate() }
    let workQueue = DispatchQueue(label: "com.crabagent.macos-helper.work")
    let navigationSlot = DispatchSemaphore(value:1)
    let reader = Thread {
        while let line = readLine(strippingNewline: true) {
            if line.isEmpty { continue }
            guard line.utf8.count <= maxRequestBytes else {
                respond(["ok": false, "error": "request too large"])
                continue
            }
            guard let data = line.data(using: .utf8),
                  let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                respond(["ok": false, "error": "bad request or secret"])
                continue
            }
            let reqId = request["id"]
            guard let gotSecret = request["secret"] as? String, gotSecret == secret else {
                respondWithId(["ok": false, "error": "bad request or secret"], reqId: reqId)
                continue
            }
            if inputCommands.contains(request["command"] as? String ?? "")
                && ProcessInfo.processInfo.environment["CRAB_MACOS_INPUT"] != "1" {
                respondWithId(["ok": false, "error": "macos input is disabled (opt-in required)"], reqId: reqId)
                continue
            }
            let cmd=request["command"] as? String ?? ""
            if cmd == "nav_cancel" {
                NavStore.shared.invalidate(request["navOwner"] as? String)
                respondWithId(["ok":true],reqId:reqId);continue
            }
            if cmd == "observe", request["previewQuery"] != nil {
                let locate = {
                    switch navLocate(request) {
                    case .success(var value): value["ok"]=true;respondWithId(value,reqId:reqId)
                    case .failure(let e): respondWithId(["ok":false,"error":e.description],reqId:reqId)
                    }
                }
                DispatchQueue.global(qos:.userInitiated).async {
                    if let f=NavStore.shared.get(request),let raw=request["previewQuery"] as? [String:Any],
                       let q=NavQuery(raw,size:f.frame.size),!f.index.resolved(q).isEmpty { locate() }
                    else { NavFrame.vision.async { locate() } }
                }
                continue
            }
            if cmd != "nav_commit" && (inputCommands.contains(cmd) || ["observe","capture","observe_visual","takeover_disarm"].contains(cmd)) {
                NavStore.shared.invalidate()
            }
            if (inputCommands.contains(cmd) || ["observe","capture","observe_visual"].contains(cmd)) {
                guard navigationSlot.wait(timeout:.now()) == .success else {
                    respondWithId(["ok":false,"error":"STALE_OBSERVATION: navigation busy"],reqId:reqId);continue
                }
                if cmd != "nav_commit" { navigationSlot.signal() }
            }
            var enriched=request
            if request["targetPreview"] != nil || cmd == "nav_commit" { enriched["navVersion"]=NavStore.shared.version() }
            let packet=enriched
            let sema = DispatchSemaphore(value: 0)
            workQueue.async {
                Task {
                    let result = await handleRequest(packet)
                    if cmd == "nav_commit" { navigationSlot.signal() }
                    switch result {
                    case .success(let payload):
                        respondWithId(payload.merging(["ok": true]) { current, _ in current }, reqId: reqId)
                    case .failure(let error):
                        respondWithId(["ok": false, "error": error.description], reqId: reqId)
                    }
                    sema.signal()
                }
            }
            if cmd != "nav_commit" { sema.wait() }
        }
        OverlayController.shared.clearAll()
        DispatchQueue.main.async {
            NSApp.terminate(nil)
            exit(0)
        }
    }
    reader.start()
    respond(["event": "daemon_ready", "pid": ProcessInfo.processInfo.processIdentifier])
    app.run()
}

// MARK: - Push-to-talk. Dedicated process; never accepts desktop actions.
import Speech
import AVFoundation
import CoreMedia

// One converter per clip. Only the tap produces PCM; release takes a locked snapshot.
final class LocalVoicePCM: @unchecked Sendable {
    private let lock = NSLock()
    private let format: AVAudioFormat
    private let converter: AVAudioConverter
    private var bytes: Data? = Data()

    init?(_ source: AVAudioFormat) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: source, to: format) else { return nil }
        self.format = format
        self.converter = converter
    }
    func append(_ input: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard bytes != nil else { return }
        let size = AVAudioFrameCount(ceil(Double(input.frameLength) * 16000 / input.format.sampleRate)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size) else { bytes = nil; return }
        var supplied = false
        let status = converter.convert(to: output, error: nil) { _, state in
            if supplied { state.pointee = .noDataNow; return nil }
            supplied = true; state.pointee = .haveData; return input
        }
        let count = Int(output.frameLength) * 2
        guard status != .error, let samples = output.int16ChannelData, (bytes?.count ?? 0) + count <= 992000 else {
            bytes = nil; return
        }
        bytes?.append(UnsafeRawPointer(samples[0]).assumingMemoryBound(to: UInt8.self), count: count)
    }
    func take() -> Data? {
        lock.lock(); defer { bytes = nil; lock.unlock() }
        return bytes
    }
}

@available(macOS 26, *)
final class VoiceClip {
    let id: String
    init(_ token: UUID) { id = token.uuidString }
    let engine = AVAudioEngine()
    let module = DictationTranscriber(locale: Locale(identifier: "zh-CN"), preset: .progressiveShortDictation)
    lazy var analyzer = SpeechAnalyzer(modules: [module])
    let audio = AsyncThrowingStream<AnalyzerInput, Error>.makeStream(bufferingPolicy: .bufferingOldest(128))
    var recording = false
    var released = false
    var pcm: LocalVoicePCM?
    var refined: String?
    var releaseTime: TimeInterval = 0
    var refineState = "no_audio"
    var task: Task<Void, Never>?

    func stop() {
        if recording {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            recording = false
        }
        audio.continuation.finish()
    }

    func capture(_ format: AVAudioFormat) throws {
        let node = engine.inputNode
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let converter = AVAudioConverter(from: source, to: format) else { throw HelperError.badRequest("麦克风格式不可用") }
        let stream = audio.continuation
        let local = CommandLine.arguments.contains("--local-refine") ? LocalVoicePCM(source) : nil
        pcm = local
        node.installTap(onBus: 0, bufferSize: 1024, format: source) { buffer, _ in
            local?.append(buffer)
            let size = AVAudioFrameCount(ceil(Double(buffer.frameLength) * format.sampleRate / source.sampleRate)) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size) else { stream.finish(throwing: HelperError.badRequest("audio buffer")); return }
            var supplied = false
            let status = converter.convert(to: out, error: nil) { _, state in
                if supplied { state.pointee = .noDataNow; return nil }
                supplied = true; state.pointee = .haveData; return buffer
            }
            if status == .error { stream.finish(throwing: HelperError.badRequest("audio conversion")); return }
            if out.frameLength > 0, case .dropped = stream.yield(AnalyzerInput(buffer: out)) { stream.finish(throwing: HelperError.badRequest("audio overrun")) }
        }
        recording = true
        try engine.start()
    }
}

@available(macOS 26, *)
@MainActor final class VoiceListener {
    static let shared = VoiceListener()
    var tap: CFMachPort?
    var clip: VoiceClip?
    var pending: UUID?
    let label = NSTextField(labelWithString: "")
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 468, height: 48), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

    func show(_ text: String) {
        label.stringValue = text
        if let s = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: s.visibleFrame.midX - 234, y: s.visibleFrame.maxY - 64))
        }
        panel.orderFrontRegardless()
    }
    func fail(_ message: String) -> Never {
        respond(["event":"error", "text":message]); exit(1)
    }
    func enable() async {
        let m = DictationTranscriber(locale: Locale(identifier: "zh-CN"), preset: .progressiveShortDictation)
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [m]) {
                respond(["event":"installing"]); try await request.downloadAndInstall()
            }
        } catch { fail("中文听写资源下载失败，请检查网络后重试") }
        guard await AssetInventory.status(forModules: [m]) == .installed else { fail("本机未安装中文听写资源") }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { fail("请在系统设置中允许语音组件访问麦克风") }
        if !CGPreflightListenEventAccess() && !AXIsProcessTrusted() { _ = CGRequestListenEventAccess() }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: CGEventMask(mask), callback: { _, type, event, _ in
            if event.getIntegerValueField(.eventSourceUserData) == crabEventMagic {
                return Unmanaged.passUnretained(event)
            }
            guard type == .flagsChanged || type == .tapDisabledByTimeout || type == .tapDisabledByUserInput else {
                DispatchQueue.main.async { VoiceListener.shared.cancel() }
                return Unmanaged.passUnretained(event)
            }
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            DispatchQueue.main.async { VoiceListener.shared.key(type, key, flags) }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil)
        guard let tap else { fail("请允许输入监控或辅助功能后重试") }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.ignoresMouseEvents = true
        panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSVisualEffectView(frame: panel.contentView!.bounds)
        view.material = .hudWindow; view.state = .active; view.wantsLayer = true
        view.layer?.cornerRadius = 22; view.layer?.masksToBounds = true
        label.frame = NSRect(x: 18, y: 12, width: 432, height: 24); label.font = .systemFont(ofSize: 16, weight: .medium)
        label.lineBreakMode = .byTruncatingHead; label.maximumNumberOfLines = 1
        view.addSubview(label); panel.contentView = view
        respond(["event":"ready"])
    }
    func key(_ type: CGEventType, _ code: Int64, _ flags: CGEventFlags) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { fail("按键监听中断，请重新启用") }
        guard type == .flagsChanged, code == Int64(kVK_RightOption), sessionUnlocked(), !IsSecureEventInputEnabled() else {
            cancel(); return
        }
        if !flags.contains(.maskAlternate) {
            if pending != nil { cancel(); return }
            guard let c = clip, c.recording else { cancel(); return }
            c.releaseTime = ProcessInfo.processInfo.systemUptime
            c.released = true; c.stop(); show("正在定稿…")
            if let bytes = c.pcm?.take(), !bytes.isEmpty {
                respond(["event":"refine", "id":c.id, "pcm":bytes.base64EncodedString()])
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.7) { [weak c] in
                    if let c, c.refined == nil { c.refineState = "native_timeout"; c.refined = "" }
                }
            } else { c.refined = "" }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if self.clip === c { self.cancel() } }
            return
        }
        guard flags.intersection([.maskShift,.maskCommand,.maskControl,.maskSecondaryFn]).isEmpty, clip == nil else { cancel(); return }
        guard pending == nil else { return }
        let token = UUID(); pending = token
        respond(["event":"hold", "id":token.uuidString])
        let pressedPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            guard self.pending == token else { return }
            defer { if self.pending == token { self.cancel() } }
            // Modifier keyState(61) can stay false while the physical right Option is held.
            // The initiating event already checked kVK_RightOption; some devices omit side bits.
            let held = CGEventSource.flagsState(.combinedSessionState)
            let sides = held.rawValue & UInt64(NX_DEVICERALTKEYMASK | NX_DEVICELALTKEYMASK)
            guard held.contains(.maskAlternate), sides == 0 || sides == UInt64(NX_DEVICERALTKEYMASK),
                  held.intersection([.maskShift, .maskControl, .maskCommand, .maskSecondaryFn]).isEmpty,
                  sessionUnlocked(), !IsSecureEventInputEnabled() else { return }
            // Do not enumerate windows for short taps or retarget a different app.
            guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == pressedPID else { return }
            self.pending = nil
            self.begin(app, token)
        }
    }
    func cancel() {
        if let pending { respond(["event":"cancel", "id":pending.uuidString]) }
        pending = nil
        guard let c = clip else { return }
        clip = nil; c.stop(); c.task?.cancel(); panel.orderOut(nil)
        respond(["event":"cancel", "id":c.id])
    }
    func begin(_ app: NSRunningApplication, _ token: UUID) {
        // Snapshot before showing the panel. Never send titles, URLs or screen contents.
        let pid = Int(app.processIdentifier)
        let external = pid != Int(getppid()) && app.activationPolicy == .regular
        var target: [String: Any] = [:]
        if external {
            target["pid"] = pid
            target["bundleId"] = app.bundleIdentifier ?? ""
            target["windowId"] = windowEntries().first { ($0["pid"] as? Int) == pid }?["windowId"]
        }
        let label = external ? (app.localizedName ?? "当前应用") : "当前会话"
        let c = VoiceClip(token); clip = c
        respond(["event":"start", "id":c.id]); show("准备麦克风…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak c] in if let c, self.clip === c { self.cancel() } }
        c.task = Task {
            defer { c.task = nil }
            do {
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [c.module]), self.clip === c else { throw CancellationError() }
                try c.capture(format); show("●  \(label) · 正在聆听 · 松开发送 · Esc 取消")
                let reading = Task { () throws -> String in
                    var committed = ""
                    for try await result in c.module.results {
                        guard self.clip === c else { throw CancellationError() }
                        let words = String(result.text.characters)
                        self.show("●  " + label + " · " + committed + words)
                        if result.isFinal { committed += words }
                    }
                    return committed.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                defer { reading.cancel() }
                // Bias local dictation without rewriting the user's final transcript.
                let context = AnalysisContext()
                context.contextualStrings[.general] = [
                    "CrabAgent", "MCP", "FastAPI", "GitHub", "CRM", "HECOM",
                    "Python", "SQLAlchemy", "异步", "待办", "回款"
                ]
                // Capture is already buffering. Unsupported hints must not block dictation.
                try? await c.analyzer.setContext(context)
                guard self.clip === c, !Task.isCancelled else { throw CancellationError() }
                guard let end = try await c.analyzer.analyzeSequence(c.audio.stream), c.released else { throw CancellationError() }
                try await c.analyzer.finalizeAndFinish(through: end)
                let apple = try await reading.value
                guard !apple.isEmpty else { throw CancellationError() }
                while c.refined == nil { try await Task.sleep(nanoseconds: 20_000_000) }
                let refined = c.refined?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let text = refined.isEmpty ? apple : refined
                guard self.clip === c, !text.isEmpty, sessionUnlocked(), !IsSecureEventInputEnabled() else { throw CancellationError() }
                self.clip = nil; panel.orderOut(nil)
                var result: [String: Any] = ["event":"final", "id":c.id, "text":text]
                // Report the actual choice, not just the requested model or worker result.
                result["asr"] = refined.isEmpty ? c.refineState : "qwen"
                result["asrMs"] = Int((ProcessInfo.processInfo.systemUptime - c.releaseTime) * 1000)
                if external { result["target"] = target }
                respond(result)
            } catch {
                if self.clip === c { self.cancel(); if !(error is CancellationError) { self.fail("听写失败，请检查音频设备并重新启用") } }
                await c.analyzer.cancelAndFinishNow()
            }
        }
    }
}

// MARK: - Live Meeting Dual-Channel Capture (Microphone + System Audio + Retained WAV)

final class MeetingWavWriter: @unchecked Sendable {
    private let lock = NSLock()
    private let path: String
    private var handle: FileHandle?
    private var dataBytes: UInt32 = 0
    private var micQueue: [Int16] = []
    private var sysQueue: [Int16] = []
    private var timer: DispatchSourceTimer?
    private var tickCount: Int = 0
    private var paused = false
    private let maxQueueSamples = 16000 * 3 // cap 3s drift buffer per channel

    init?(path: String) {
        self.path = path
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        guard let fh = try? FileHandle(forWritingTo: url) else { return nil }
        self.handle = fh
        writeHeader(dataSize: 0)
        startMixer()
    }

    private func writeHeader(dataSize: UInt32) {
        guard let fh = handle else { return }
        var header = Data(capacity: 44)
        let sampleRate: UInt32 = 16000
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate: UInt32 = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = channels * (bitsPerSample / 8)
        let riffSize: UInt32 = 36 &+ dataSize

        header.append("RIFF".data(using: .ascii)!)
        withUnsafeBytes(of: riffSize.littleEndian) { header.append(contentsOf: $0) }
        header.append("WAVE".data(using: .ascii)!)
        header.append("fmt ".data(using: .ascii)!)
        withUnsafeBytes(of: UInt32(16).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: channels.littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: sampleRate.littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: byteRate.littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: blockAlign.littleEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: bitsPerSample.littleEndian) { header.append(contentsOf: $0) }
        header.append("data".data(using: .ascii)!)
        withUnsafeBytes(of: dataSize.littleEndian) { header.append(contentsOf: $0) }
        try? fh.seek(toOffset: 0)
        try? fh.write(contentsOf: header)
        _ = try? fh.seekToEnd()
    }

    func setPaused(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        paused = value
        if value {
            micQueue.removeAll(keepingCapacity: true)
            sysQueue.removeAll(keepingCapacity: true)
        }
    }

    func pushMic(_ samples: [Int16]) {
        lock.lock(); defer { lock.unlock() }
        guard !paused, handle != nil else { return }
        micQueue.append(contentsOf: samples)
        if micQueue.count > maxQueueSamples {
            micQueue.removeFirst(micQueue.count - maxQueueSamples)
        }
    }

    func pushSys(_ samples: [Int16]) {
        lock.lock(); defer { lock.unlock() }
        guard !paused, handle != nil else { return }
        sysQueue.append(contentsOf: samples)
        if sysQueue.count > maxQueueSamples {
            sysQueue.removeFirst(sysQueue.count - maxQueueSamples)
        }
    }

    private func startMixer() {
        let queue = DispatchQueue(label: "crabagent.meeting.wav", qos: .utility)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50))
        t.setEventHandler { [weak self] in
            self?.drainTick(samplesPerTick: 800) // 50ms @ 16kHz
        }
        timer = t
        t.resume()
    }

    private func drainTick(samplesPerTick: Int) {
        lock.lock(); defer { lock.unlock() }
        guard let fh = handle, !paused else { return }
        let mCount = min(micQueue.count, samplesPerTick)
        let sCount = min(sysQueue.count, samplesPerTick)
        let count = max(mCount, sCount)
        guard count > 0 else { return }

        var mixed = [Int16](repeating: 0, count: count)
        for i in 0..<count {
            let a = i < mCount ? Int32(micQueue[i]) : 0
            let b = i < sCount ? Int32(sysQueue[i]) : 0
            mixed[i] = Int16(clamping: a + b)
        }
        if mCount > 0 { micQueue.removeFirst(mCount) }
        if sCount > 0 { sysQueue.removeFirst(sCount) }

        let byteCount = count * 2
        mixed.withUnsafeBytes { raw in
            try? fh.write(contentsOf: Data(raw))
        }
        dataBytes = dataBytes &+ UInt32(byteCount)
        tickCount += 1
        if tickCount % 40 == 0 {
            writeHeader(dataSize: dataBytes)
        }
    }

    func close() -> (path: String, durationMs: Int) {
        timer?.cancel()
        timer = nil
        lock.lock(); defer { lock.unlock() }
        // Drain any remaining queued samples
        let count = max(micQueue.count, sysQueue.count)
        if let fh = handle, count > 0 {
            var mixed = [Int16](repeating: 0, count: count)
            for i in 0..<count {
                let a = i < micQueue.count ? Int32(micQueue[i]) : 0
                let b = i < sysQueue.count ? Int32(sysQueue[i]) : 0
                mixed[i] = Int16(clamping: a + b)
            }
            mixed.withUnsafeBytes { raw in try? fh.write(contentsOf: Data(raw)) }
            dataBytes = dataBytes &+ UInt32(count * 2)
        }
        micQueue.removeAll()
        sysQueue.removeAll()
        writeHeader(dataSize: dataBytes)
        try? handle?.close()
        handle = nil
        let durationMs = Int(Double(dataBytes) / 32.0) // 32 bytes per ms @ 16kHz Int16 mono
        return (path, durationMs)
    }
}

final class MeetingVADSegmenter: @unchecked Sendable {
    private let lock = NSLock()
    let channel: String
    private let speechThreshold: Float
    private let silenceEmitMs: Int = 750
    private let minSegmentMs: Int = 900
    private let maxSegmentMs: Int = 18000
    private let preRollSamples: Int = 4800 // 300ms @ 16kHz
    private let sampleRate: Int = 16000

    private var preRoll: [Int16] = []
    private var activeSamples: [Int16] = []
    private var speaking = false
    private var segmentStartOffsetMs: Int = 0
    private var silenceSamples: Int = 0
    private var latestLevel: Float = 0
    private var emitHandler: (String, Int, Int, Data) -> Void

    init(channel: String, speechThreshold: Float, onSegment: @escaping (String, Int, Int, Data) -> Void) {
        self.channel = channel
        self.speechThreshold = speechThreshold
        self.emitHandler = onSegment
    }

    func currentLevel() -> Float {
        lock.lock(); defer { lock.unlock() }
        let val = latestLevel
        latestLevel *= 0.6
        return val
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        preRoll.removeAll(keepingCapacity: true)
        activeSamples.removeAll(keepingCapacity: true)
        speaking = false
        silenceSamples = 0
        latestLevel = 0
    }

    func feed(_ samples: [Int16], offsetMs: Int) {
        guard !samples.isEmpty else { return }
        var sumSq: Double = 0
        for s in samples {
            let f = Double(s) / 32768.0
            sumSq += f * f
        }
        let rms = Float(sqrt(sumSq / Double(samples.count)))
        let isSpeech = rms >= speechThreshold

        var toEmit: (Int, Int, Data)? = nil

        lock.lock()
        latestLevel = max(latestLevel * 0.4, min(1.0, rms * 6.5))

        if !speaking {
            preRoll.append(contentsOf: samples)
            if preRoll.count > preRollSamples {
                preRoll.removeFirst(preRoll.count - preRollSamples)
            }
            if isSpeech {
                speaking = true
                silenceSamples = 0
                let preMs = preRoll.count * 1000 / sampleRate
                segmentStartOffsetMs = max(0, offsetMs - preMs)
                activeSamples = preRoll
                preRoll.removeAll(keepingCapacity: true)
            }
        } else {
            activeSamples.append(contentsOf: samples)
            if isSpeech {
                silenceSamples = 0
            } else {
                silenceSamples += samples.count
            }

            let activeMs = activeSamples.count * 1000 / sampleRate
            let silenceMs = silenceSamples * 1000 / sampleRate

            if silenceMs >= silenceEmitMs && activeMs >= minSegmentMs {
                let trimSamples = max(0, silenceSamples - 3200) // keep 200ms trailing air
                let endIdx = max(sampleRate / 2, activeSamples.count - trimSamples)
                let slice = Array(activeSamples.prefix(endIdx))
                let durMs = slice.count * 1000 / sampleRate
                toEmit = (segmentStartOffsetMs, durMs, pcmData(slice))
                activeSamples.removeAll(keepingCapacity: true)
                speaking = false
                silenceSamples = 0
            } else if activeMs >= maxSegmentMs {
                // Soft-cut at the lowest energy 20ms frame in the last 2 seconds to avoid mid-word splits.
                let frameSize = 320 // 20ms
                let searchCount = min(activeSamples.count - preRollSamples, sampleRate * 2)
                var cutIdx = activeSamples.count - preRollSamples
                if searchCount > frameSize * 2 {
                    let startSearch = activeSamples.count - searchCount
                    var bestEnergy = Double.greatestFiniteMagnitude
                    var idx = startSearch
                    while idx + frameSize <= activeSamples.count - preRollSamples {
                        var e: Double = 0
                        for j in idx..<(idx + frameSize) {
                            let v = Double(activeSamples[j])
                            e += v * v
                        }
                        if e < bestEnergy {
                            bestEnergy = e
                            cutIdx = idx
                        }
                        idx += frameSize
                    }
                }
                cutIdx = max(sampleRate, min(activeSamples.count, cutIdx))
                let slice = Array(activeSamples.prefix(cutIdx))
                let remainder = Array(activeSamples.suffix(from: max(0, cutIdx - preRollSamples)))
                let durMs = slice.count * 1000 / sampleRate
                toEmit = (segmentStartOffsetMs, durMs, pcmData(slice))
                activeSamples = remainder
                segmentStartOffsetMs = max(0, offsetMs - remainder.count * 1000 / sampleRate)
                silenceSamples = 0
            }
        }
        lock.unlock()

        if let (startMs, durMs, data) = toEmit {
            emitHandler(channel, startMs, durMs, data)
        }
    }

    func flush() {
        var toEmit: (Int, Int, Data)? = nil
        lock.lock()
        let activeMs = activeSamples.count * 1000 / sampleRate
        if speaking && activeMs >= 450 {
            toEmit = (segmentStartOffsetMs, activeMs, pcmData(activeSamples))
        }
        activeSamples.removeAll()
        preRoll.removeAll()
        speaking = false
        silenceSamples = 0
        lock.unlock()
        if let (startMs, durMs, data) = toEmit {
            emitHandler(channel, startMs, durMs, data)
        }
    }

    private func pcmData(_ samples: [Int16]) -> Data {
        return samples.withUnsafeBytes { Data($0) }
    }
}

@available(macOS 13.0, *)
final class MeetingSystemAudioOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let onSamples: ([Int16]) -> Void
    private let onError: (String) -> Void
    private let converterLock = NSLock()
    private var converter: AVAudioConverter?
    private var lastSourceRate: Double = 0
    private var lastSourceChannels: AVAudioChannelCount = 0
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false)!

    init(onSamples: @escaping ([Int16]) -> Void, onError: @escaping (String) -> Void) {
        self.onSamples = onSamples
        self.onError = onError
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError(error.localizedDescription)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid,
              let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else { return }

        let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
        guard numSamples > 0 else { return }

        var asbd = asbdPtr.pointee
        guard let sourceFormat = AVAudioFormat(streamDescription: &asbd) else { return }

        var blockBuffer: CMBlockBuffer?
        var ablSize = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &ablSize,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard ablSize > 0 else { return }

        let rawABL = UnsafeMutableRawPointer.allocate(byteCount: ablSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawABL.deallocate() }
        let ablPtr = rawABL.bindMemory(to: AudioBufferList.self, capacity: 1)

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: ablSize,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: UInt32(kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment),
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return }

        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(numSamples)) else { return }
        inputBuffer.frameLength = AVAudioFrameCount(numSamples)

        let srcList = UnsafeMutableAudioBufferListPointer(ablPtr)
        let dstList = UnsafeMutableAudioBufferListPointer(inputBuffer.mutableAudioBufferList)
        for i in 0..<min(srcList.count, dstList.count) {
            guard let srcData = srcList[i].mData, let dstData = dstList[i].mData else { continue }
            let copyBytes = min(Int(srcList[i].mDataByteSize), Int(dstList[i].mDataByteSize))
            if copyBytes > 0 {
                memcpy(dstData, srcData, copyBytes)
            }
        }

        // Convert to 16kHz Int16 Mono
        converterLock.lock()
        if converter == nil || lastSourceRate != sourceFormat.sampleRate || lastSourceChannels != sourceFormat.channelCount {
            let nextConv = AVAudioConverter(from: sourceFormat, to: targetFormat)
            if sourceFormat.channelCount > 2 {
                nextConv?.channelMap = [0]
            }
            converter = nextConv
            lastSourceRate = sourceFormat.sampleRate
            lastSourceChannels = sourceFormat.channelCount
        }
        let conv = converter
        converterLock.unlock()

        guard let conv else { return }
        let outFrames = AVAudioFrameCount(ceil(Double(numSamples) * 16000.0 / max(1.0, sourceFormat.sampleRate))) + 64
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outFrames) else { return }
        var supplied = false
        let convStatus = conv.convert(to: outBuffer, error: nil) { _, outState in
            if supplied { outState.pointee = .noDataNow; return nil }
            supplied = true
            outState.pointee = .haveData
            return inputBuffer
        }
        guard convStatus != .error, outBuffer.frameLength > 0, let ch = outBuffer.int16ChannelData else { return }
        let count = Int(outBuffer.frameLength)
        let arr = Array(UnsafeBufferPointer(start: ch[0], count: count))
        onSamples(arr)
    }
}

@available(macOS 13.0, *)
final class MeetingSessionCapture: @unchecked Sendable {
    private let lock = NSLock()
    private let wantMic: Bool
    private let wantSys: Bool
    private let audioOutPath: String?

    private var micMuted = false
    private var sysMuted = false
    private var paused = false
    private var stopped = false
    private let startedAt = ProcessInfo.processInfo.systemUptime

    private let micEngine = AVAudioEngine()
    private var micConverter: AVAudioConverter?
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false)!

    private var scStream: SCStream?
    private var sysOutput: MeetingSystemAudioOutput?
    private let sysQueue = DispatchQueue(label: "crabagent.meeting.sysaudio", qos: .userInitiated)

    private var wavWriter: MeetingWavWriter?
    private var levelTimer: DispatchSourceTimer?
    private var micVAD: MeetingVADSegmenter!
    private var sysVAD: MeetingVADSegmenter!

    init(wantMic: Bool, wantSys: Bool, audioOutPath: String?) {
        self.wantMic = wantMic
        self.wantSys = wantSys
        self.audioOutPath = audioOutPath
        self.micVAD = MeetingVADSegmenter(channel: "me", speechThreshold: 0.013) { [weak self] ch, startMs, durMs, pcm in
            self?.emitSegment(channel: ch, offsetMs: startMs, durationMs: durMs, pcm: pcm)
        }
        self.sysVAD = MeetingVADSegmenter(channel: "other", speechThreshold: 0.008) { [weak self] ch, startMs, durMs, pcm in
            self?.emitSegment(channel: ch, offsetMs: startMs, durationMs: durMs, pcm: pcm)
        }
    }

    private func elapsedMs() -> Int {
        return max(0, Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000))
    }

    private func emitSegment(channel: String, offsetMs: Int, durationMs: Int, pcm: Data) {
        guard pcm.count >= 3200 else { return }
        let capped = pcm.count > 992000 ? pcm.prefix(992000) : pcm
        respond([
            "event": "segment",
            "id": UUID().uuidString,
            "channel": channel,
            "offsetMs": offsetMs,
            "durationMs": durationMs,
            "pcm": capped.base64EncodedString(),
        ])
    }

    func start() async {
        if let out = audioOutPath, !out.isEmpty {
            wavWriter = MeetingWavWriter(path: out)
        }

        var micReady = false
        var sysReady = false

        if wantMic {
            let micGranted = await AVCaptureDevice.requestAccess(for: .audio)
            if micGranted {
                do {
                    try startMic()
                    micReady = true
                } catch {
                    respond(["event": "channel_error", "channel": "mic", "text": "麦克风启动失败：\(error.localizedDescription)"])
                }
            } else {
                respond(["event": "channel_error", "channel": "mic", "text": "未授予麦克风权限，请在系统设置中允许访问麦克风"])
            }
        }

        if wantSys {
            do {
                try await startSystemAudio()
                sysReady = true
            } catch {
                respond(["event": "channel_error", "channel": "sys", "text": "未授予系统录音（屏幕录制）权限或系统音频不可用：\(error.localizedDescription)"])
            }
        }

        if !micReady && !sysReady {
            let info = wavWriter?.close()
            _ = info
            respond(["event": "error", "text": "麦克风与系统音频均无法启动，请检查系统权限后重试"])
            exit(1)
        }

        startLevelReporter()
        respond([
            "event": "ready",
            "mic": micReady,
            "sys": sysReady,
            "audioPath": audioOutPath ?? "",
        ])
    }

    private func startMic() throws {
        let node = micEngine.inputNode
        // Do NOT enable setVoiceProcessingEnabled(true): on macOS (Apple Silicon / aggregate devices)
        // VPIO exposes a 9-channel format whose default AVAudioConverter mono downmix outputs all zeros,
        // and it also ducks meeting playback audio and degrades Bluetooth headsets. Acoustic echo
        // duplicates are suppressed in meeting-bridge.js (isEchoDuplicate).
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let conv = AVAudioConverter(from: source, to: targetFormat) else {
            throw HelperError.badRequest("麦克风音频格式不可用")
        }
        if source.channelCount > 2 {
            conv.channelMap = [0]
        }
        micConverter = conv
        node.installTap(onBus: 0, bufferSize: 1600, format: source) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.lock()
            let skip = self.paused || self.micMuted || self.stopped
            self.lock.unlock()
            if skip { return }

            let outFrames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * 16000.0 / source.sampleRate)) + 64
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: self.targetFormat, frameCapacity: outFrames) else { return }
            var supplied = false
            let status = conv.convert(to: outBuf, error: nil) { _, state in
                if supplied { state.pointee = .noDataNow; return nil }
                supplied = true
                state.pointee = .haveData
                return buffer
            }
            guard status != .error, outBuf.frameLength > 0, let ch = outBuf.int16ChannelData else { return }
            let samples = Array(UnsafeBufferPointer(start: ch[0], count: Int(outBuf.frameLength)))
            self.wavWriter?.pushMic(samples)
            self.micVAD.feed(samples, offsetMs: self.elapsedMs())
        }
        try micEngine.start()
    }

    private func startSystemAudio() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw HelperError.preconditionFailed("未找到可用显示器以捕获系统音频")
        }
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 16000
        config.channelCount = 1
        // Minimal video frame configuration so SCStream focuses strictly on audio with negligible GPU cost.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let output = MeetingSystemAudioOutput(
            onSamples: { [weak self] samples in
                guard let self else { return }
                self.lock.lock()
                let skip = self.paused || self.sysMuted || self.stopped
                self.lock.unlock()
                if skip { return }
                self.wavWriter?.pushSys(samples)
                self.sysVAD.feed(samples, offsetMs: self.elapsedMs())
            },
            onError: { msg in
                respond(["event": "channel_error", "channel": "sys", "text": "系统音频流中断：\(msg)"])
            }
        )
        let stream = SCStream(filter: filter, configuration: config, delegate: output)
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: sysQueue)
        try await stream.startCapture()
        self.sysOutput = output
        self.scStream = stream
    }

    private func startLevelReporter() {
        let q = DispatchQueue(label: "crabagent.meeting.levels", qos: .utility)
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + .milliseconds(150), repeating: .milliseconds(150))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let isPaused = self.paused || self.stopped
            let mMuted = self.micMuted
            let sMuted = self.sysMuted
            self.lock.unlock()
            if isPaused { return }
            let micLv = mMuted ? 0 : Double(self.micVAD.currentLevel())
            let sysLv = sMuted ? 0 : Double(self.sysVAD.currentLevel())
            respond(["event": "level", "mic": round(micLv * 100) / 100, "sys": round(sysLv * 100) / 100])
        }
        levelTimer = t
        t.resume()
    }

    func handleCommand(_ row: [String: Any]) {
        guard let cmd = row["cmd"] as? String else { return }
        if cmd == "mute" {
            let ch = row["channel"] as? String ?? ""
            let muted = row["muted"] as? Bool ?? false
            lock.lock()
            if ch == "mic" { micMuted = muted }
            if ch == "sys" { sysMuted = muted }
            lock.unlock()
            if muted {
                if ch == "mic" { micVAD.flush() }
                if ch == "sys" { sysVAD.flush() }
            }
        } else if cmd == "pause" {
            let p = row["paused"] as? Bool ?? false
            lock.lock()
            paused = p
            lock.unlock()
            wavWriter?.setPaused(p)
            if p {
                micVAD.flush()
                sysVAD.flush()
            }
        } else if cmd == "stop" {
            Task { await self.stopAndExit() }
        }
    }

    private func markStopped() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if stopped { return false }
        stopped = true
        return true
    }

    func stopAndExit() async {
        guard markStopped() else { return }

        levelTimer?.cancel()
        levelTimer = nil

        micEngine.stop()
        micEngine.inputNode.removeTap(onBus: 0)
        if let stream = scStream {
            try? await stream.stopCapture()
            scStream = nil
        }
        micVAD.flush()
        sysVAD.flush()

        let closed = wavWriter?.close()
        respond([
            "event": "stopped",
            "audioPath": closed?.path ?? "",
            "durationMs": closed?.durationMs ?? elapsedMs(),
        ])
        exit(0)
    }
}

// ── main ──
var arguments = CommandLine.arguments
if arguments.contains("--meeting") {
    if #available(macOS 13.0, *) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        _ = CGMainDisplayID()

        func argVal(_ prefix: String) -> String? {
            return arguments.first(where: { $0.hasPrefix(prefix) }).map { String($0.dropFirst(prefix.count)) }
        }
        let wantMic = argVal("--mic=") != "0"
        let wantSys = argVal("--sys=") != "0"
        let audioOut = argVal("--audio-out=")

        let capture = MeetingSessionCapture(wantMic: wantMic, wantSys: wantSys, audioOutPath: audioOut)
        Thread.detachNewThread {
            while let line = readLine() {
                if let data = line.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    capture.handleCommand(obj)
                }
            }
            Task { await capture.stopAndExit() }
        }
        Task { await capture.start() }
        app.run()
    } else {
        respond(["event": "error", "text": "双通道会议转写需要 macOS 13 或更高版本"])
    }
    exit(0)
}
if arguments.contains("--voice") {
    if #available(macOS 26, *) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Thread.detachNewThread {
            while let line = readLine() {
                guard let row = try? JSONDecoder().decode([String:String].self, from: Data(line.utf8)),
                      let id = row["id"], let text = row["text"] else { continue }
                DispatchQueue.main.async {
                    if let c = VoiceListener.shared.clip, c.id == id, c.released, c.refined == nil { c.refineState = "apple"; c.refined = text }
                }
            }
            exit(0)
        }
        Task { @MainActor in await VoiceListener.shared.enable() }
        app.run()
    } else { respond(["event":"error", "text":"需要 macOS 26 或更高版本"]) }
    exit(0)
}
if arguments.contains("--daemon") {
    guard let secretIndex = arguments.firstIndex(of: "--secret"), arguments.count > secretIndex + 1 else {
        FileHandle.standardError.write(Data("usage: macos-helper --daemon --secret <nonce>\n".utf8))
        exit(2)
    }
    runDaemon(secret: arguments[secretIndex + 1])
    exit(0)
}

guard let requestIndex = arguments.firstIndex(of: "--request-file"), arguments.count > requestIndex + 1,
      let secretIndex = arguments.firstIndex(of: "--secret"), arguments.count > secretIndex + 1 else {
    FileHandle.standardError.write(Data("usage: macos-helper --request-file <path> --secret <nonce>\n".utf8))
    exit(2)
}
let requestPath = arguments[requestIndex + 1]
let secret = arguments[secretIndex + 1]

// CoreGraphics/ScreenCaptureKit require process-level CG initialization before any CG
// call from concurrency-pool threads; without this the process aborts (CGS_REQUIRE_INIT).
_ = NSApplication.shared
_ = CGMainDisplayID()

guard let requestData = FileManager.default.contents(atPath: requestPath) else {
    respond(["ok": false, "error": "request file unreadable"]); exit(1)
}
guard requestData.count <= maxRequestBytes else {
    respond(["ok": false, "error": "request too large"]); exit(1)
}
// Per-launch nonce comparison: helper exits after one command, so a stolen file+secret pair
// is useless for future commands.
guard let request = try? JSONSerialization.jsonObject(with: requestData) as? [String: Any],
      let gotSecret = request["secret"] as? String, gotSecret == secret else {
    respond(["ok": false, "error": "bad request or secret"]); exit(1)
}

// Input commands require explicit opt-in per Electron config; the helper double-checks a
// marker so an allowlist can never authorize input while macOS input is disabled.
if inputCommands.contains(request["command"] as? String ?? "")
    && ProcessInfo.processInfo.environment["CRAB_MACOS_INPUT"] != "1" {
    respond(["ok": false, "error": "macos input is disabled (opt-in required)"]); exit(1)
}

let result = await handleRequest(request)
switch result {
case .success(let payload):
    respond(payload.merging(["ok": true]) { current, _ in current })
case .failure(let error):
    respond(["ok": false, "error": error.description])
}
