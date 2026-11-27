import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@main
enum Redquitto {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = SettingsController()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class SettingsController: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    private let defaults = UserDefaults.standard
    private let monitor = CloseMonitor()
    private let login = SMAppService.mainApp
    private var window: NSWindow?
    private var permissionTimer: Timer?

    @Published var enabled = true {
        didSet {
            defaults.set(enabled, forKey: "enabled")
            updateMonitor()
        }
    }
    @Published var lastWindowOnly = true {
        didSet {
            defaults.set(lastWindowOnly, forKey: "lastWindowOnly")
            updateMonitor()
        }
    }
    @Published private(set) var exceptions: [String: String] = [:]
    @Published private(set) var trusted = false
    @Published private(set) var loginStatus: SMAppService.Status = .notRegistered
    @Published var loginError: String?
    @Published var selection: Set<String> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["enabled": true, "lastWindowOnly": true])
        enabled = defaults.bool(forKey: "enabled")
        lastWindowOnly = defaults.bool(forKey: "lastWindowOnly")
        exceptions = defaults.dictionary(forKey: "exceptions") as? [String: String] ?? [:]
        refresh()
        updateMonitor()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }

        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication
            && (event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
                || event?.attributeDescriptor(forKeyword: keyAELaunchedAsLogInItem) != nil)
        if atLogin && !enabled {
            NSApp.terminate(nil)
        } else if !atLogin && (event != nil || loginStatus != .enabled || !trusted) {
            showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refresh()
    }

    func windowWillClose(_ notification: Notification) {
        if !enabled { NSApp.terminate(nil) }
    }

    private func showSettings() {
        if window == nil {
            let view = NSHostingController(rootView: SettingsView(controller: self))
            let settings = NSWindow(contentViewController: view)
            settings.title = String(localized: "SettingsTitle")
            settings.styleMask = [.titled, .closable]
            settings.isReleasedWhenClosed = false
            settings.delegate = self
            settings.center()
            window = settings
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func refresh() {
        let hasAccess = AXIsProcessTrusted()
        if hasAccess != trusted {
            trusted = hasAccess
            updateMonitor()
        }
        let status = login.status
        if status != loginStatus { loginStatus = status }
    }

    private func updateMonitor() {
        monitor.update(enabled: enabled && trusted, lastWindowOnly: lastWindowOnly,
                       exceptions: Set(exceptions.keys))
    }

    func openAccessibilitySettings() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func setLogin(_ enable: Bool) {
        loginError = nil
        do {
            if enable {
                try login.register()
            } else {
                try login.unregister()
            }
        } catch {
            loginError = error.localizedDescription
        }
        refresh()
    }

    func chooseExceptions() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.message = String(localized: "ChooseException")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK { _ = self?.addExceptions(panel.urls) }
        }
    }

    func addExceptions(_ urls: [URL]) -> Bool {
        var updated = exceptions
        for url in urls where url.pathExtension.caseInsensitiveCompare("app") == .orderedSame {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier, id != "com.apple.finder" else { continue }
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            updated[id] = name
        }
        guard updated != exceptions else { return false }
        saveExceptions(updated)
        return true
    }

    func removeSelectedExceptions() {
        saveExceptions(exceptions.filter { !selection.contains($0.key) })
        selection.removeAll()
    }

    private func saveExceptions(_ updated: [String: String]) {
        exceptions = updated
        defaults.set(updated, forKey: "exceptions")
        updateMonitor()
    }
}

private struct SettingsView: View {
    @ObservedObject var controller: SettingsController

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            VStack(alignment: .leading, spacing: 9) {
                Toggle("Enabled", isOn: $controller.enabled)
                Toggle("LastWindowOnly", isOn: $controller.lastWindowOnly)
                Text(controller.lastWindowOnly ? LocalizedStringKey("LastWindowHint") : "AnyWindowHint")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("LaunchAtLogin", isOn: Binding(
                    get: { controller.loginStatus == .enabled || controller.loginStatus == .requiresApproval },
                    set: controller.setLogin
                ))
                if controller.loginStatus == .requiresApproval {
                    Button("ReviewLoginItems") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            .toggleStyle(.checkbox)

            VStack(alignment: .leading, spacing: 7) {
                Text("Exceptions").font(.headline)
                ZStack {
                    List(controller.exceptions.keys.sorted(by: sortExceptions), id: \.self,
                         selection: $controller.selection) { id in
                        Label(controller.exceptions[id] ?? id, systemImage: "app")
                            .help(id)
                    }
                    .listStyle(.bordered)
                    if controller.exceptions.isEmpty {
                        Text("NoExceptions").foregroundStyle(.secondary).allowsHitTesting(false)
                    }
                }
                .frame(height: 130)
                .dropDestination(for: URL.self) { urls, _ in controller.addExceptions(urls) }
                HStack(spacing: 8) {
                    Button { controller.chooseExceptions() } label: {
                        Image(systemName: "plus").frame(minWidth: 14)
                    }
                    .help("AddException")
                    .accessibilityLabel("AddException")
                    Button {
                        controller.removeSelectedExceptions()
                    } label: {
                        Image(systemName: "minus").frame(minWidth: 14)
                    }
                    .disabled(controller.selection.isEmpty)
                    .help("RemoveException")
                    .accessibilityLabel("RemoveException")
                }
            }

            if !controller.trusted {
                Divider()
                VStack(alignment: .leading, spacing: 7) {
                    Label("AccessibilityRequired", systemImage: "person.crop.circle.badge.exclamationmark")
                        .font(.headline)
                    Text("AccessibilityHint")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("OpenSystemSettings") { controller.openAccessibilitySettings() }
                }
            }
        }
        .padding(22)
        .frame(width: 490)
        .fixedSize(horizontal: true, vertical: true)
        .alert("LoginError", isPresented: Binding(
            get: { controller.loginError != nil },
            set: { if !$0 { controller.loginError = nil } }
        )) {
            Button("OK", role: .cancel) { controller.loginError = nil }
        } message: {
            Text(controller.loginError ?? "")
        }
    }

    private func sortExceptions(_ first: String, _ second: String) -> Bool {
        let order = (controller.exceptions[first] ?? first)
            .localizedStandardCompare(controller.exceptions[second] ?? second)
        return order == .orderedSame ? first < second : order == .orderedAscending
    }
}
