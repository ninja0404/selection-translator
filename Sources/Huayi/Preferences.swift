import AppKit
import Combine

@MainActor
final class Preferences: ObservableObject {
    private let defaults: UserDefaults
    var onEdit: () -> Void = {}
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: "enabled"); onEdit() } }
    @Published var engine: Engine { didSet { defaults.set(engine.rawValue, forKey: "engine"); onEdit() } }
    @Published var model: FreeModel { didSet { defaults.set(model.rawValue, forKey: "model"); onEdit() } }
    @Published private(set) var wantsOCR: Bool { didSet { defaults.set(wantsOCR, forKey: "ocr"); onEdit() } }
    @Published private(set) var screenAllowed = CGPreflightScreenCaptureAccess()
    var ocr: Bool { wantsOCR && screenAllowed }
    @Published var cloudApps: [String: String] { didSet { defaults.set(cloudApps, forKey: "cloudApps"); onEdit() } }
    @Published var excluded: [String: String] { didSet { defaults.set(excluded, forKey: "excluded"); onEdit() } }
    @Published private(set) var hasKey: Bool
    @Published private(set) var trusted = Access.allowed()
    @Published private(set) var target: AccessTarget?
    @Published private(set) var targetAllowed = false
    @Published private(set) var requestedAccess = false
    @Published private(set) var installed = Weights.installed
    @Published private(set) var progress: Double?
    @Published var notice: String?
    private var download: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        engine = defaults.string(forKey: "engine").flatMap(Engine.init) ?? .local
        model = defaults.string(forKey: "model").flatMap(FreeModel.init) ?? .gemma26
        hasKey = defaults.bool(forKey: "hasKey")
        wantsOCR = defaults.bool(forKey: "ocr")
        cloudApps = defaults.dictionary(forKey: "cloudApps") as? [String:String] ?? [:]
        excluded = defaults.dictionary(forKey: "excluded") as? [String:String] ?? [:]
        if #available(macOS 27.3, *) {
            let id = defaults.string(forKey: "accessTarget") ?? "com.google.Chrome"
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                target = AccessTarget(id: id, name: app.deletingPathExtension().lastPathComponent)
                refreshAccess()
            }
        }
    }

    var ready: Bool { engine == .local ? installed : hasKey }
    var setupIssue: String? {
        if !ready { return engine == .local ? "需要下载模型" : "需要配置密钥" }
        if !trusted { return "需要授权读取选区" }
        if engine == .router && cloudApps.isEmpty { return "请选择允许云端翻译的应用" }
        return nil
    }

    var status: String {
        if !enabled { return "已暂停" }
        if let setupIssue { return setupIssue }
        return engine == .local ? "本地翻译已开启" : "免费云端翻译已开启"
    }

    struct AccessTarget {
        let id: String
        let name: String
    }

    @discardableResult func refreshAccess() -> Bool {
        let permitted = target.map { Access.allowed($0.id) } ?? false
        let allowed = permitted || Access.allowed()
        let screen = CGPreflightScreenCaptureAccess()
        let changed = trusted != allowed || targetAllowed != permitted || screen != screenAllowed
        if screen != screenAllowed { screenAllowed = screen }
        if allowed != trusted { trusted = allowed }
        if targetAllowed != permitted { targetAllowed = permitted }
        if permitted && requestedAccess { requestedAccess = false }
        return changed
    }

    func refresh() {
        refreshAccess()
        let present = Weights.installed
        if installed != present { installed = present; onEdit() }
    }

    func permits(_ id: String, manual: Bool) -> Bool {
        guard enabled, ready, excluded[id] == nil, engine == .local || cloudApps[id] != nil else { return false }
        let name = id.lowercased()
        if TextPolicy.protectedApps.contains(where: name.hasPrefix) { return false }
        return manual || !TextPolicy.manualApps.contains(where: name.hasPrefix)
    }

    func updateKey(_ key: String?) {
        if let key, (!key.hasPrefix("sk-or-") || key.count < 16 || key.contains(where: { $0.isWhitespace })) {
            notice = "请输入以 sk-or- 开头的 OpenRouter 密钥"
            return
        }
        do {
            try KeyStore.write(key)
            hasKey = key != nil
            defaults.set(hasKey, forKey: "hasKey")
            onEdit()
        } catch { notice = error.localizedDescription }
    }

    func install() {
        guard download == nil else { return }
        progress = 0
        download = Task { [self] in
            defer { progress = nil; download = nil }
            do {
                let installer = Download { [weak self] percent in
                    Task { @MainActor in
                        if self?.download != nil { self?.progress = percent }
                    }
                }
                try await installer.install()
                refresh()
            } catch {
                if !Task.isCancelled { notice = "本地模型安装失败\n" + error.localizedDescription }
            }
        }
    }

    func cancelInstall() { download?.cancel() }

    enum AppChoice: String {
        case access = "请求划词授权"
        case cloud = "允许发送文字"
        case exclude = "不在此应用翻译"
    }

    func chooseApp(_ choice: AppChoice) {
        let chooser = NSOpenPanel()
        chooser.directoryURL = URL(fileURLWithPath: "/Applications")
        chooser.allowedContentTypes = [.application]
        chooser.prompt = choice.rawValue
        guard chooser.runModal() == .OK, let url = chooser.url,
              let id = Bundle(url: url)?.bundleIdentifier else { return }
        if choice != .exclude {
            requestAccess(AccessTarget(id: id, name: url.deletingPathExtension().lastPathComponent), forCloud: choice == .cloud)
        } else {
            excluded[id] = url.deletingPathExtension().lastPathComponent
            cloudApps[id] = nil
        }
    }

    func requestAccess(_ app: AccessTarget, forCloud: Bool = false) {
        guard excluded[app.id] == nil && !TextPolicy.protectedApps.contains(where: app.id.lowercased().hasPrefix) else {
            notice = "这个应用已被排除，不能开启划译"
            return
        }
        if forCloud { cloudApps[app.id] = app.name }
        if #available(macOS 27.3, *) {
            defaults.set(app.id, forKey: "accessTarget")
            target = app
        }
        if !Access.allowed(app.id) {
            requestedAccess = true
            _ = Access.allowed(app.id, ask: true)
        }
        refreshAccess()
    }

    func openAccess() {
        if #unavailable(macOS 27.3) { _ = Access.allowed(ask: true) }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func setOCR(_ value: Bool) {
        wantsOCR = value
        guard value else { return }
        screenAllowed = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
        if !screenAllowed { openScreenAccess() }
    }

    func openScreenAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    func revealApp() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
}
