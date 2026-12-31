import AppKit
import ApplicationServices

struct PasteTarget: Equatable {
    let bundleID: String
    let name: String

    static func from(_ app: NSRunningApplication?) -> Self? {
        guard let app, !app.isTerminated, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
            let id = app.bundleIdentifier, !id.isEmpty else { return nil }
        return Self(bundleID: id, name: app.localizedName ?? id)
    }
}

enum PasteRoute {
    case denied, keyboard, menu
}

enum PasteGrant: String {
    case none = "未授权"
    case partial = "部分应用授权"
    case all = "全部应用授权"
}

enum PasteRequest: Equatable {
    case app(PasteTarget)
    case allApps
}

enum PasteChoice {
    case selectedApps, allApps

    // 选择范围只更新引导。缺少目标时不把单应用请求扩大到全部应用。
    func request(target: PasteTarget?, targetAllowed: Bool, grant: PasteGrant) -> PasteRequest? {
        guard grant != .all else { return nil }
        switch self {
        case .selectedApps:
            guard let target, !targetAllowed else { return nil }
            return .app(target)
        case .allApps: return .allApps
        }
    }
}

enum PastePermission {
    case accessibility, deviceControl, perApp

    static let current: Self = {
        if #available(macOS 27.3, *) { return .perApp }
        if #available(macOS 27, *) { return .deviceControl }
        return .accessibility
    }()

    static func openSettings() -> Bool {
        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        guard let url = URL(string: link) else { return false }
        return NSWorkspace.shared.open(url)
    }

    var pane: String {
        switch self {
        case .accessibility: return "辅助功能"
        case .deviceControl: return "设备控制与数据访问"
        case .perApp: return "系统与 App 保护覆盖"
        }
    }

    // 27.3 SDK 新增的公开 AX 常量。兼容旧 SDK 构建，仅缓存常量，不缓存授权。
    static let scope: (key: String, all: String)? = {
        guard #available(macOS 27.3, *),
            let library = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
        else { return nil }
        defer { dlclose(library) }
        guard let key = dlsym(library, "kAXTrustedCheckOptionTargetBundleIdentifier"),
            let all = dlsym(library, "kAXTrustedCheckTargetAllApplications") else { return nil }
        return (key.load(as: CFString.self) as String, all.load(as: CFString.self) as String)
    }()

    static func allowed(_ request: PasteRequest, prompt: Bool = false) -> Bool {
        guard let scope else { return false }
        let identifier: String
        switch request {
        case .app(let target):
            guard !target.bundleID.isEmpty, target.bundleID != scope.all else { return false }
            identifier = target.bundleID
        case .allApps:
            identifier = scope.all
        }
        let options: [String: Any] = [
            scope.key: identifier,
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt,
        ]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    // 仅供设置和引导展示。全局 AX 返回真可能只是部分授权，不用它决定能否粘贴。
    func grant(
        targetAllowed: Bool, all: () -> Bool = { allowed(.allApps) },
        any: () -> Bool = AXIsProcessTrusted
    ) -> PasteGrant {
        guard self == .perApp else { return targetAllowed ? .all : .none }
        if all() { return .all }
        return targetAllowed || any() ? .partial : .none
    }

    func route(
        for target: PasteTarget?,
        trusted: () -> Bool = AXIsProcessTrusted,
        scoped: (PasteTarget) -> Bool = { allowed(.app($0)) },
        canPost: () -> Bool = CGPreflightPostEventAccess
    ) -> PasteRoute {
        guard self == .perApp else { return trusted() ? .keyboard : .denied }
        // 27.3 起，全局 AX 检查为真也可能只授权了另一个 App。
        guard let target, scoped(target) else { return .denied }
        return canPost() ? .keyboard : .menu
    }
}

// 仅对已授权的应用调用其标准“编辑 → 粘贴”，不读输入框，不模拟全局按键。
enum PasteMenu {
    static func matches(title: String, key: String, modifiers: Int, enabled: Bool) -> Bool {
        enabled && modifiers == 0 && key.lowercased() == "v"
            && ["粘贴", "贴上", "貼上", "貼り付け", "Paste", "Coller", "Einfügen", "Pegar", "Incolla"].contains(title)
    }

    static func press(_ item: AXUIElement, pid: pid_t) -> Bool {
        var owner: pid_t = 0
        guard AXUIElementGetPid(item, &owner) == .success, owner == pid else { return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    static func find(pid: pid_t) -> AXUIElement? {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.12)
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
            return result
        }
        func children(_ element: AXUIElement) -> [AXUIElement] {
            attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        guard let bar = attribute(AXUIElementCreateApplication(pid), kAXMenuBarAttribute),
            CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        for group in children(bar as! AXUIElement) {
            guard let title = attribute(group, kAXTitleAttribute) as? String,
                ["编辑", "編輯", "編集", "Edit", "Édition", "Bearbeiten", "Edición", "Modifica", "Editar"].contains(title),
                let menu = children(group).first else { continue }
            for item in children(menu) {
                guard let key = attribute(item, kAXMenuItemCmdCharAttribute) as? String, key.lowercased() == "v",
                    let flags = attribute(item, kAXMenuItemCmdModifiersAttribute) as? Int,
                    let name = attribute(item, kAXTitleAttribute) as? String,
                    let enabled = attribute(item, kAXEnabledAttribute) as? Bool,
                    matches(title: name, key: key, modifiers: flags, enabled: enabled)
                else { continue }
                return item
            }
        }
        return nil
    }
}
