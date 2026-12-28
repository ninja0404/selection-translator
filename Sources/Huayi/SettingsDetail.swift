import SwiftUI

struct SettingsDetail: View {
    @ObservedObject var prefs: Preferences
    let pane: SettingsPane
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var confirmRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                pane.icon
                Text(pane.rawValue).font(.title2.weight(.semibold))
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            switch pane {
            case .engine: engine
            case .access: access
            case .exclusions:
                applicationList($prefs.excluded, title: "不读取这些应用中的选区", choice: .exclude)
            }
        }
        .padding(22).frame(width: 434).background(Color(nsColor: .settingsCanvas))
        .onExitCommand { dismiss() }
        .settingsNotice(prefs)
    }

    @ViewBuilder private var engine: some View {
        Picker("翻译引擎", selection: $prefs.engine) {
            ForEach(Engine.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
        }
        .labelsHidden().pickerStyle(.segmented).controlSize(.large)
        .onChange(of: prefs.engine) { key = "" }
        if prefs.engine == .local {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Hy-MT3 1.8B", systemImage: "cpu").font(.headline)
                    Spacer()
                    if prefs.installed {
                        Label("已下载", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary, .green)
                    } else if prefs.progress != nil {
                        Button("取消下载", action: prefs.cancelInstall)
                    } else {
                        Button("下载模型 · 1.35 GB", action: prefs.install).buttonStyle(.borderedProminent)
                    }
                }
                if let progress = prefs.progress {
                    HStack {
                        ProgressView(value: progress)
                        Text(progress >= 1 ? "校验中" : progress.formatted(.percent)).monospacedDigit()
                    }
                }
                Text("离线翻译，选区和上下文只在本机处理。").foregroundStyle(.secondary)
                if prefs.installed {
                    Button("在访达中显示模型") { NSWorkspace.shared.activateFileViewerSelecting([Weights.file]) }
                        .buttonStyle(.link)
                }
            }.padding(16).settingsSurface()
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("免费模型")
                    Spacer()
                    Picker("免费模型", selection: $prefs.model) {
                        ForEach(FreeModel.allCases) { model in Text(model.title).tag(model) }
                    }.labelsHidden().fixedSize()
                }
                Divider()
                if prefs.hasKey {
                    HStack {
                        Label("密钥已存入钥匙串", systemImage: "key")
                        Spacer()
                        Button("移除密钥…") { confirmRemoval = true }
                            .confirmationDialog("从钥匙串移除密钥？", isPresented: $confirmRemoval, titleVisibility: .visible) {
                                Button("移除密钥", role: .destructive) { prefs.updateKey(nil) }
                                Button("取消", role: .cancel) {}
                            } message: { Text("下次使用 OpenRouter 需要重新输入密钥。") }
                    }
                } else {
                    HStack {
                        SecureField("OpenRouter API Key", text: $key)
                            .textFieldStyle(.roundedBorder).onSubmit(saveKey)
                        Button("保存", action: saveKey).disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }.padding(15).settingsSurface()
            applicationList($prefs.cloudApps, title: "允许云端翻译的应用", choice: .cloud)
            Text("仅使用免费模型。试读示例或获准应用的选区及邻近文字会发送给 OpenRouter 和模型提供方，可能被保留。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveKey() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        prefs.updateKey(trimmed)
        if prefs.hasKey { key = "" }
    }

    @ViewBuilder private var access: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(prefs.accessScope.title, systemImage: prefs.trusted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.headline).foregroundStyle(.primary, prefs.trusted ? Color.green : .orange)
                Spacer()
                Button("管理系统授权…", action: prefs.openAccess).buttonStyle(.link)
            }
            Group {
                if prefs.engine == .router {
                    Text("OpenRouter 只会处理你在「翻译引擎」中明确允许的应用选区和邻近文字。")
                } else if prefs.accessScope == .all {
                    Text("本地划词适用于所有支持读取选区的应用。要关闭个别应用，请将它加入「排除应用」。")
                } else if #available(macOS 27.3, *) {
                    Text("本地划词对所有已获授权的应用生效。可在系统设置中授权所有应用，也可在下方单独授权。")
                } else {
                    Text("在系统设置的「辅助功能」中允许划译读取选区和邻近文字。")
                }
            }.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(15).settingsSurface()
        if #available(macOS 27.3, *), prefs.accessScope != .all {
            HStack {
                Text("单个应用授权").font(.headline)
                Spacer()
                Button("选择应用…") { prefs.chooseApp(.access) }
            }
            if let app = prefs.target {
                HStack(spacing: 10) {
                    AppIcon(id: app.id)
                    Text(app.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if prefs.excluded[app.id] != nil {
                        Text("已在「排除应用」中").foregroundStyle(.secondary)
                    } else if prefs.targetAllowed {
                        Label("已授权读取选区", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary, .green)
                    } else {
                        Button("允许读取选区…") { prefs.requestAccess(app) }.buttonStyle(.borderedProminent)
                    }
                }.padding(14).settingsSurface()
                if prefs.requestedAccess && !prefs.targetAllowed {
                    Text("若授权后仍未生效，请在「管理系统授权」中移除旧的划译条目，再次允许读取选区。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func applicationList(_ apps: Binding<[String: String]>, title: String, choice: Preferences.AppChoice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("添加应用…") { prefs.chooseApp(choice) }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(apps.wrappedValue.keys.sorted(), id: \.self) { id in
                        let name = apps.wrappedValue[id] ?? id
                        HStack(spacing: 10) {
                            AppIcon(id: id)
                            Text(name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button { apps.wrappedValue[id] = nil } label: {
                                Image(systemName: "minus.circle").frame(width: 24, height: 24).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("移除 \(name)").accessibilityLabel("移除 \(name)")
                        }.padding(.horizontal, 13).frame(height: 39)
                    }
                }
            }
            .frame(height: min(156, max(76, CGFloat(apps.wrappedValue.count) * 39)))
            .overlay {
                if apps.wrappedValue.isEmpty { Text("尚未添加应用").foregroundStyle(.secondary) }
            }
            .settingsSurface()
        }
    }
}

private struct AppIcon: View {
    let id: String
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable() }
            else { Image(systemName: "app.dashed") }
        }
        .frame(width: 26, height: 26).accessibilityHidden(true)
        .task(id: id) {
            let workspace = NSWorkspace.shared
            icon = workspace.urlForApplication(withBundleIdentifier: id).map { workspace.icon(forFile: $0.path) }
        }
    }
}
