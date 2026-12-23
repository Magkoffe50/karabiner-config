// focus-center <bundle-id>
// Focuses (launching if needed) the app and warps the mouse cursor to the
// center of its front window, unless the cursor is already over a visible part
// of any of the app's windows. Exit: 0 ok, 1 bad usage, 2 app not found/launched.

import AppKit
import CoreGraphics

func fail(_ message: String, code: Int32) -> Never {
    print(message)
    exit(code)
}

final class LaunchResult: @unchecked Sendable {
    var app: NSRunningApplication?
    var error: Error?
}

/// Launches or activates the app; `wasRunning` tells whether it was already running beforehand.
func launch(bundleID: String) -> (pid: pid_t, wasRunning: Bool) {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
        fail("App not found: \(bundleID)", code: 2)
    }
    let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    let result = LaunchResult()
    let done = DispatchSemaphore(value: 0)
    NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
        result.app = app
        result.error = error
        done.signal()
    }
    done.wait()
    guard let app = result.app else {
        fail("Cannot launch \(bundleID): \(result.error?.localizedDescription ?? "unknown error")", code: 2)
    }
    return (app.processIdentifier, wasRunning)
}

/// Returns the topmost visible normal-layer window matching the predicate (the window list is front-to-back).
func topmostWindow(where matches: (pid_t, CGRect) -> Bool) -> (pid: pid_t, bounds: CGRect)? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] else { return nil }
    for info in list {
        guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
              ((info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0,
              let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
              matches(pid, bounds)
        else { continue }
        return (pid, bounds)
    }
    return nil
}

func frontWindowBounds(pid: pid_t) -> CGRect? {
    topmostWindow { $0 == pid && $1.width >= 100 && $1.height >= 100 }?.bounds
}

/// Whether the topmost window under the cursor belongs to the app; false if the cursor position is unavailable.
func isCursorOverApp(pid: pid_t) -> Bool {
    guard let cursor = CGEvent(source: nil)?.location else { return false }
    return topmostWindow { $1.contains(cursor) }?.pid == pid
}

/// Polls until the app is frontmost and its front window bounds have stayed identical for `stableFor`
/// (window animations update frames ~every 20 ms, so two equal consecutive reads are not enough).
func settledWindowBounds(
    pid: pid_t, timeout: TimeInterval, stableFor: TimeInterval = 0.12, interval: TimeInterval = 0.015
) -> CGRect? {
    let deadline = Date(timeIntervalSinceNow: timeout)
    var candidate: CGRect?
    var stableSince = Date()
    while Date() < deadline {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
           let bounds = frontWindowBounds(pid: pid) {
            if bounds == candidate {
                if Date().timeIntervalSince(stableSince) >= stableFor { return bounds }
            } else {
                candidate = bounds
                stableSince = Date()
            }
        } else {
            candidate = nil
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: interval))
    }
    return nil
}

let args = CommandLine.arguments
guard args.count == 2, !args[1].isEmpty else {
    fail("Usage: focus-center <bundle-id>", code: 1)
}

let (pid, wasRunning) = launch(bundleID: args[1])
// Cold-launched Electron apps (e.g. Figma) need several seconds after launch completion to show a window.
// No window within the timeout is a silent success: the app is focused, there is just nothing to center.
if let bounds = settledWindowBounds(pid: pid, timeout: wasRunning ? 1.5 : 8), !isCursorOverApp(pid: pid) {
    CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY))
    CGAssociateMouseAndMouseCursorPosition(1)
}
