import AppKit
import ServiceManagement

enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case unavailable(String)

    var isEnabled: Bool {
        if case .enabled = self { return true }
        return false
    }

    /// True when the login item is registered with macOS (including pending approval so the user can toggle it off).
    var isRegistered: Bool {
        switch self {
        case .enabled, .requiresApproval:
            return true
        case .disabled, .unavailable:
            return false
        }
    }

    var statusText: String {
        switch self {
        case .enabled:
            return L10n.t("Enabled at login", "已开启登录自动启动")
        case .disabled:
            return L10n.t("Disabled (toggle anytime)", "未开启（可随时打开）")
        case .requiresApproval:
            return L10n.t("Approve in System Settings › Login Items", "需在系统设置「登录项」中允许后台运行")
        case .unavailable(let reason):
            return reason
        }
    }
}

@MainActor
enum LaunchAtLoginManager {
    static func currentStatus() -> LaunchAtLoginStatus {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return .unavailable(L10n.t("Requires packaged .app bundle", "需打包为 .app 后才可注册登录自启"))
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .notRegistered:
            return .disabled
        case .requiresApproval:
            return .requiresApproval
        case .notFound:
            return .disabled
        @unknown default:
            return .disabled
        }
    }

    static func setEnabled(_ enabled: Bool) -> Result<LaunchAtLoginStatus, Error> {
        do {
            if enabled {
                if SMAppService.mainApp.status == .enabled {
                    return .success(.enabled)
                }
                if SMAppService.mainApp.status == .requiresApproval {
                    return .success(.requiresApproval)
                }
                try SMAppService.mainApp.register()
            } else {
                if SMAppService.mainApp.status == .notRegistered {
                    return .success(.disabled)
                }
                try SMAppService.mainApp.unregister()
            }
            return .success(currentStatus())
        } catch {
            return .failure(error)
        }
    }

    static func openSystemLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

@main
struct ClashVergeHUDApp {
    @MainActor
    static func main() {
        let demoOptions = DemoLaunchOptions.parse()
        let app = NSApplication.shared
        if let appearance = demoOptions.appearance {
            app.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if demoOptions.enabled, let snapshotDir = demoOptions.snapshotDir {
            app.setActivationPolicy(.prohibited)
            do {
                try DemoSnapshotRenderer.renderSuite(to: snapshotDir, options: demoOptions)
                Foundation.exit(0)
            } catch {
                fputs("Snapshot render failed: \(error)\n", stderr)
                Foundation.exit(1)
            }
        }
        let coordinator = WindowCoordinator(demoOptions: demoOptions)
        app.delegate = coordinator
        app.run()
    }
}
