import AppKit
import ApplicationServices

final class CloseMonitor: @unchecked Sendable {
    private struct Click {
        let app: NSRunningApplication
        let window: AXUIElement
        let buttonFrame: CGRect
    }

    // Only the mouse monitor lives on the main thread. AX requests can block on other apps.
    private var eventMonitor: Any?
    private let queue = DispatchQueue(label: "app.redquitto.close-monitor", qos: .userInitiated)
    private let desktop = AXUIElementCreateSystemWide()
    private var enabled = false
    private var lastWindowOnly = true
    private var exceptions = Set<String>()
    private var pressed: Click?
    private var pending: [pid_t: UUID] = [:]

    init() {
        AXUIElementSetMessagingTimeout(desktop, 0.2)
    }

    @MainActor
    func update(enabled: Bool, lastWindowOnly: Bool, exceptions: Set<String>) {
        queue.async {
            self.enabled = enabled
            self.lastWindowOnly = lastWindowOnly
            self.exceptions = exceptions
            if !enabled {
                self.pressed = nil
                self.pending.removeAll()
            }
        }
        if enabled, eventMonitor == nil {
            eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) {
                [weak self] event in
                guard let self, let location = event.cgEvent?.location else { return }
                let down = event.type == .leftMouseDown
                queue.async { self.receive(location, down: down) }
            }
        } else if !enabled, let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    private func receive(_ location: CGPoint, down: Bool) {
        guard enabled else { return }
        if down {
            pressed = closeButton(at: location)
            return
        }
        guard let click = pressed else { return }
        pressed = nil
        guard click.buttonFrame.contains(location) else { return }

        let id = UUID()
        pending[click.app.processIdentifier] = id
        check(click, id: id, retry: 0, delay: 0.1)
    }

    private func closeButton(at point: CGPoint) -> Click? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(desktop, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(hit, &pid) == .success,
              pid != ProcessInfo.processInfo.processIdentifier,
              let app = NSRunningApplication(processIdentifier: pid), eligible(app) else { return nil }

        // Most apps report the button itself. Some expose it as a child of their title bar.
        var ancestor = hit
        for _ in 0..<8 {
            switch ancestor.string(kAXRoleAttribute) {
            case kAXSheetRole, kAXApplicationRole:
                return nil
            case kAXWindowRole:
                guard ancestor.isMainWindow,
                      let button = ancestor.element(kAXCloseButtonAttribute),
                      button.attribute(kAXEnabledAttribute) as? Bool != false,
                      let frame = button.frame, frame.contains(point) else { return nil }
                return Click(app: app, window: ancestor, buttonFrame: frame)
            default:
                guard let parent = ancestor.element(kAXParentAttribute) else { return nil }
                ancestor = parent
            }
        }
        return nil
    }

    private func eligible(_ app: NSRunningApplication) -> Bool {
        guard !app.isTerminated, app.activationPolicy == .regular,
              app.bundleIdentifier != "com.apple.finder" else { return false }
        return app.bundleIdentifier.map { !exceptions.contains($0) } ?? true
    }

    private func check(_ click: Click, id: UUID, retry: Int, delay: TimeInterval) {
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            let pid = click.app.processIdentifier
            guard pending[pid] == id else { return }
            guard enabled, eligible(click.app), !click.app.isHidden, AXIsProcessTrusted() else {
                pending.removeValue(forKey: pid)
                return
            }

            let application = AXUIElementCreateApplication(pid)
            if let windows = application.windows {
                let clickedWindowExists = windows.contains { CFEqual($0, click.window) }
                let focused = application.element(kAXFocusedWindowAttribute)
                let waitingForDialog = focused?.attribute(kAXModalAttribute) as? Bool == true
                    || (clickedWindowExists && click.window.hasSheet)
                if waitingForDialog {
                    check(click, id: id, retry: 0, delay: 0.6)
                    return
                }
                if !clickedWindowExists {
                    pending.removeValue(forKey: pid)
                    if !lastWindowOnly || !windows.contains(where: \.countsAsWindow) {
                        _ = click.app.terminate()
                    }
                    return
                }
            }

            // Allow the application time to process the click. A cancelled close leaves the window alive.
            if retry < 5 {
                check(click, id: id, retry: retry + 1, delay: 0.18)
            } else {
                pending.removeValue(forKey: pid)
            }
        }
    }
}

private extension AXUIElement {
    func attribute(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success else { return nil }
        return value
    }

    func string(_ name: String) -> String? {
        attribute(name) as? String
    }

    func element(_ name: String) -> AXUIElement? {
        guard let value = attribute(name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func geometryValue(_ name: String) -> AXValue? {
        guard let value = attribute(name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    var windows: [AXUIElement]? {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(self, kAXWindowsAttribute as CFString, &value) {
        case .success: return value as? [AXUIElement]
        case .noValue: return []
        default: return nil
        }
    }

    var isMainWindow: Bool {
        switch string(kAXSubroleAttribute) {
        case kAXStandardWindowSubrole, kAXUnknownSubrole, nil:
            return attribute(kAXModalAttribute) as? Bool != true
        default:
            return false
        }
    }

    var countsAsWindow: Bool {
        // Treat unclassified windows as open. AXWindows also includes minimized windows.
        switch string(kAXSubroleAttribute) {
        case kAXDialogSubrole, kAXSystemDialogSubrole, kAXFloatingWindowSubrole:
            return false
        default:
            return true
        }
    }

    var hasSheet: Bool {
        let children = attribute(kAXChildrenAttribute) as? [AXUIElement] ?? []
        return children.contains { $0.string(kAXRoleAttribute) == kAXSheetRole }
    }

    var frame: CGRect? {
        guard let rawPosition = geometryValue(kAXPositionAttribute),
              let rawSize = geometryValue(kAXSizeAttribute) else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(rawPosition, .cgPoint, &position),
              AXValueGetValue(rawSize, .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }
}
