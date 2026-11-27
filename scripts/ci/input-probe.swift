// Probes whether this runner lets a process post real mouse events (CI only).
// Usage: swift scripts/ci/input-probe.swift
import AppKit
import ApplicationServices

print("probe ax=\(AXIsProcessTrusted()) post=\(CGPreflightPostEventAccess()) screen=\(CGPreflightScreenCaptureAccess())")
let target = CGPoint(x: 321, y: 234)
CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target, mouseButton: .left)?.post(tap: .cghidEventTap)
usleep(300_000)
let loc = CGEvent(source: nil)?.location ?? .zero
print("probe mouse moved to \(loc) (wanted \(target)) -> \(abs(loc.x - target.x) < 1 && abs(loc.y - target.y) < 1 ? "events work" : "events blocked")")
