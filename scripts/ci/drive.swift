// Posts real mouse and keyboard events for the self-test (CI only). The CI shell may post input
// events; the app under test may not, so the app writes a script and scripts/ci/self-test.sh runs it.
//
// Usage: drive <script-file>. One command per line, coordinates in Cocoa screen space (origin at the
// bottom left of the main display):
//   move X Y            pointer to X,Y
//   down X Y / up X Y   left button
//   drag X Y            dragged to X,Y in small steps (button must be down)
//   shake N             N quick left-right swings around the current point while dragging
//   click X Y           down + up
//   flags LIST          held modifiers for following events: shift,option,command,control or none
//   key CODE            key down + up (e.g. 53 = Esc)
//   sleep MS
//   rclick X Y          right click
//   type TEXT           types TEXT (e.g. to pick an item in an open menu)
//   axframe NAME LABEL FILE  frame (x y w h, top-left origin) of the first element titled LABEL in apps matching NAME
//   axdumpname NAME FILE  like axdump, for every running process whose name contains NAME
//   axdump PID FILE     write PID's accessibility tree (window, role, label, help per line), as VoiceOver reads it
import AppKit
import ApplicationServices
import CoreGraphics

let height = CGDisplayBounds(CGMainDisplayID()).height
var flags: CGEventFlags = []
var position = CGEvent(source: nil)?.location ?? .zero
var buttonDown = false
let source = CGEventSource(stateID: .hidSystemState)

func cg(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: height - y) }

func post(_ type: CGEventType, at point: CGPoint) {
    guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { return }
    event.flags = flags
    if type == .leftMouseDown || type == .leftMouseUp { event.setIntegerValueField(.mouseEventClickState, value: 1) }
    event.post(tap: .cghidEventTap)
    position = point
}

func glide(to target: CGPoint, step: Double = 8, delay: useconds_t = 6_000) {
    let dx = target.x - position.x, dy = target.y - position.y
    let n = max(1, Int((hypot(dx, dy) / step).rounded(.up)))
    let start = position
    for i in 1...n {
        let t = Double(i) / Double(n)
        post(buttonDown ? .leftMouseDragged : .mouseMoved, at: CGPoint(x: start.x + dx * t, y: start.y + dy * t))
        usleep(delay)
    }
}

func setFlags(_ list: String) {
    var f: CGEventFlags = []
    for name in list.split(separator: ",") {
        switch name {
        case "shift": f.insert(.maskShift)
        case "option": f.insert(.maskAlternate)
        case "command": f.insert(.maskCommand)
        case "control": f.insert(.maskControl)
        default: break
        }
    }
    // Press and release the real modifier keys, so the system's modifier state changes as it does
    // for a person (apps that poll NSEvent.modifierFlags see it).
    let keys: [(CGEventFlags, CGKeyCode)] = [(.maskShift, 56), (.maskAlternate, 58), (.maskCommand, 55), (.maskControl, 59)]
    for (mask, code) in keys where flags.contains(mask) != f.contains(mask) {
        let down = f.contains(mask)
        flags = down ? flags.union(mask) : flags.subtracting(mask)
        CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)?.then { $0.flags = flags; $0.post(tap: .cghidEventTap) }
        usleep(30_000)
    }
    flags = f
}

extension CGEvent { func then(_ body: (CGEvent) -> Void) { body(self) } }

func axString(_ element: AXUIElement, _ attribute: String) -> String {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value else { return "" }
    return (value as? String) ?? ""
}

func axDump(pid: pid_t, to path: String) {
    let app = AXUIElementCreateApplication(pid)
    var windows: CFTypeRef?
    AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows)
    var lines: [String] = []
    func walk(_ element: AXUIElement, window: String, depth: Int) {
        guard depth < 40, lines.count < 5000 else { return }
        let role = axString(element, kAXRoleAttribute)
        var label = axString(element, kAXDescriptionAttribute)
        if label.isEmpty { label = axString(element, kAXTitleAttribute) }
        if label.isEmpty, role == "AXStaticText" { label = axString(element, kAXValueAttribute) }
        let help = axString(element, kAXHelpAttribute)
        let clean = { (s: String) in s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
        lines.append([window, role, label, help].map(clean).joined(separator: "\t"))
        var children: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
        for child in (children as? [AXUIElement]) ?? [] { walk(child, window: window, depth: depth + 1) }
    }
    for window in (windows as? [AXUIElement]) ?? [] { walk(window, window: axString(window, kAXTitleAttribute), depth: 0) }
    try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
}

guard CommandLine.arguments.count > 1, let script = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8) else {
    FileHandle.standardError.write(Data("usage: drive <script-file>\n".utf8)); exit(2)
}
for line in script.split(whereSeparator: \.isNewline) {
    let parts = line.split(separator: " ").map(String.init)
    guard let command = parts.first else { continue }
    let n = parts.dropFirst().compactMap(Double.init)
    switch command {
    case "move" where n.count == 2: glide(to: cg(n[0], n[1]), step: 40, delay: 2_000)
    case "down" where n.count == 2:
        post(.mouseMoved, at: cg(n[0], n[1])); usleep(50_000)
        post(.leftMouseDown, at: cg(n[0], n[1])); buttonDown = true; usleep(80_000)
    case "up" where n.count == 2:
        post(.leftMouseUp, at: cg(n[0], n[1])); buttonDown = false; usleep(80_000)
    case "drag" where n.count == 2: glide(to: cg(n[0], n[1]))
    case "click" where n.count == 2:
        post(.mouseMoved, at: cg(n[0], n[1])); usleep(50_000)
        post(.leftMouseDown, at: cg(n[0], n[1])); usleep(60_000)
        post(.leftMouseUp, at: cg(n[0], n[1])); usleep(120_000)
    case "shake" where n.count == 1:
        let center = position
        for _ in 0..<Int(n[0]) {
            glide(to: CGPoint(x: center.x + 70, y: center.y), step: 14, delay: 4_000)
            glide(to: CGPoint(x: center.x - 70, y: center.y), step: 14, delay: 4_000)
        }
        glide(to: center, step: 14, delay: 4_000)
    case "flags": setFlags(parts.count > 1 ? parts[1] : "none")
    case "key" where n.count == 1:
        let code = CGKeyCode(n[0])
        for down in [true, false] {
            CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)?.then { $0.flags = flags; $0.post(tap: .cghidEventTap) }
            usleep(40_000)
        }
    case "sleep" where n.count == 1: usleep(useconds_t(n[0] * 1000))
    case "axdump" where parts.count == 3: axDump(pid: pid_t(parts[1]) ?? 0, to: parts[2])
    case "axdumpname" where parts.count == 3:
        let pids = NSWorkspace.shared.runningApplications.filter { ($0.localizedName ?? "").contains(parts[1]) || ($0.bundleIdentifier ?? "").contains(parts[1]) }
        for (i, app) in pids.enumerated() { axDump(pid: app.processIdentifier, to: parts[2] + ".\(i)-\(app.bundleIdentifier ?? "?")") }
    case "axframe" where parts.count >= 4:
        let label = parts[2...(parts.count - 2)].joined(separator: " ")
        let apps = NSWorkspace.shared.runningApplications.filter { parts[1] == "any" || ($0.bundleIdentifier ?? "").contains(parts[1]) }
        var found: String?
        func search(_ e: AXUIElement, depth: Int) {
            guard found == nil, depth < 40 else { return }
            let matches: (String) -> Bool = label.hasSuffix("*") ? { $0.hasPrefix(String(label.dropLast())) } : { $0 == label }
            for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXFilenameAttribute, kAXValueAttribute] where matches(axString(e, attr)) {
                var pos: CFTypeRef?, size: CFTypeRef?
                AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &pos)
                AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &size)
                var p = CGPoint.zero, s = CGSize.zero
                if let pos { AXValueGetValue(pos as! AXValue, .cgPoint, &p) }
                if let size { AXValueGetValue(size as! AXValue, .cgSize, &s) }
                if s.width > 0 { found = "\(p.x) \(p.y) \(s.width) \(s.height)"; return }
            }
            var children: CFTypeRef?
            AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &children)
            for child in (children as? [AXUIElement]) ?? [] { search(child, depth: depth + 1) }
        }
        for app in apps { search(AXUIElementCreateApplication(app.processIdentifier), depth: 0) }
        // Open context menus hang off the focused application of the system-wide element.
        if found == nil {
            var focused: CFTypeRef?
            AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &focused)
            if let focused { search(focused as! AXUIElement, depth: 0) }
        }
        try? (found ?? "").write(toFile: parts[parts.count - 1], atomically: true, encoding: .utf8)
    case "type" where parts.count > 1:
        for ch in parts.dropFirst().joined(separator: " ") {
            let units = Array(String(ch).utf16)
            for down in [true, false] {
                CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)?.then {
                    $0.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    $0.post(tap: .cghidEventTap)
                }
                usleep(25_000)
            }
        }
    case "rclick" where n.count == 2:
        post(.mouseMoved, at: cg(n[0], n[1])); usleep(50_000)
        for type in [CGEventType.rightMouseDown, .rightMouseUp] {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: cg(n[0], n[1]), mouseButton: .right)?.post(tap: .cghidEventTap)
            usleep(80_000)
        }
    default: FileHandle.standardError.write(Data("drive: bad line '\(line)'\n".utf8))
    }
}
