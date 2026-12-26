import SwiftUI

struct Settings: View {
    @ObservedObject var prefs: Preferences
    let controller: Coordinator
    @State private var sample = Example.server
    @State private var key = ""
    @State private var showExclusions = false
    @Environment(\.colorScheme) private var scheme

    private var card: some ShapeStyle { Color(nsColor: .controlBackgroundColor).opacity(scheme == .dark ? 0.6 : 0.86) }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 13) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("划译").font(.system(size: 24, weight: .semibold))
                    HStack(spacing: 6) {
                        Circle().fill(!prefs.enabled ? .gray : (prefs.trusted && prefs.ready && (prefs.engine == .local || !prefs.cloudApps.isEmpty) ? .green : .orange)).frame(width: 7, height: 7)
                        Text(prefs.status).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("自动划译", isOn: $prefs.enabled).toggleStyle(.switch).controlSize(.regular)
            }
            group {
                HStack {
                    Label("划选试读", systemImage: "text.cursor").font(.headline)
                    Spacer()
                    Picker("语境", selection: $sample) {
                        ForEach(Example.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 182)
                }
                Trial(example: sample, onTranslate: controller.example)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .padding(.top, 3)
                Text("选中任意文字，或点一下带下划线的词。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            group {
                HStack {
                    Label("翻译引擎", systemImage: "character.bubble").font(.headline)
                    Spacer()
                    Picker("翻译引擎", selection: $prefs.engine) {
                        ForEach(Engine.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 214)
                }
                Divider()
                if prefs.engine == .local { local } else { cloud }
            }
            group {
                HStack {
                    Label("跨应用划词", systemImage: "macwindow.on.rectangle").font(.headline)
                    Spacer()
                    if #available(macOS 27.3, *) {
                        Button("管理授权…", action: prefs.openAccess).buttonStyle(.link)
                        Button("选择应用…") { prefs.chooseApp(.access) }
                    } else {
                        Button(prefs.trusted ? "管理授权…" : "前往授权…", action: prefs.openAccess)
                    }
                }
                if #available(macOS 27.3, *), let target = prefs.target {
                    HStack {
                        Image(systemName: prefs.targetAllowed ? "checkmark.circle.fill" : "lock")
                            .foregroundStyle(prefs.targetAllowed ? Color.green : .secondary)
                        Text(target.name)
                        Spacer()
                        if prefs.targetAllowed {
                            Text("已授权读取选区").foregroundStyle(.secondary)
                        } else {
                            Button("允许读取选区…") { prefs.requestAccess(target) }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    if prefs.requestedAccess && !prefs.targetAllowed {
                        Text("若系统已列出划译仍未生效，请在「管理授权」中移除旧条目，再允许读取选区。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } else if !prefs.trusted {
                    Text("在「隐私与安全性」中允许划译访问要翻译的应用。").font(.callout).foregroundStyle(.secondary)
                }
            }
            if prefs.engine == .local {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: Binding(get: { prefs.wantsOCR }, set: prefs.setOCR)) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text("本地屏幕识别").fontWeight(.medium)
                                Text(prefs.screenAllowed ? "录屏已授权" : (prefs.wantsOCR ? "等待录屏授权" : "录屏未授权"))
                                    .font(.caption).foregroundStyle(prefs.screenAllowed ? Color.green : .secondary)
                            }
                            Text(prefs.ocr ? "在本机识别缺失的上下文，也可从菜单栏框选翻译。" : (prefs.wantsOCR ? "允许当前版本录屏后自动启用，必要时按系统提示重启。" : "开启后可补充上下文、框选翻译图片。"))
                                .font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.toggleStyle(.switch).controlSize(.small)
                    if prefs.wantsOCR && !prefs.screenAllowed {
                        HStack(spacing: 16) {
                            Button("管理录屏权限…", action: prefs.openScreenAccess)
                            Button("在访达中显示划译", action: prefs.revealApp)
                        }.buttonStyle(.link).controlSize(.small)
                    }
                }.padding(.horizontal, 14)
            }
            HStack {
                Button { showExclusions = true } label: {
                    Label("排除应用", systemImage: "minus.circle")
                }.buttonStyle(.plain)
                Spacer()
                Text("按住 ⌥ 划选可手动翻译").font(.callout).foregroundStyle(.secondary)
            }.padding(.horizontal, 4)
        }
        .padding(.horizontal, 24).padding(.bottom, 22).padding(.top, 12)
        .frame(width: 506)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: sample) { controller.cancel() }
        .onChange(of: prefs.engine) { key = "" }
        .sheet(isPresented: $showExclusions) { exclusions }
        .alert("划译", isPresented: Binding(get: { prefs.notice != nil }, set: { if !$0 { prefs.notice = nil } })) {
            Button("好") { prefs.notice = nil }
        } message: { Text(prefs.notice ?? "") }
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.separator.opacity(0.5), lineWidth: 0.6))
    }

    @ViewBuilder private var local: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Hy-MT3 1.8B").fontWeight(.medium)
                Text("离线翻译 · 文字留在本机").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if prefs.installed {
                Button { NSWorkspace.shared.activateFileViewerSelecting([Weights.file]) } label: {
                    Label("已下载", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }.buttonStyle(.plain).help("在访达中显示模型")
            } else if prefs.progress != nil {
                Button("取消", action: prefs.cancelInstall)
            } else {
                Button("下载模型 · 1.35 GB", action: prefs.install)
            }
        }
        if let progress = prefs.progress {
            HStack {
                ProgressView(value: progress)
                Text(progress >= 1 ? "校验中" : progress.formatted(.percent)).monospacedDigit()
            }
        }
    }

    @ViewBuilder private var cloud: some View {
        HStack {
            Picker("免费模型", selection: $prefs.model) {
                ForEach(FreeModel.allCases) { model in Text(model.title).tag(model) }
            }.fixedSize()
            Spacer()
            Text("仅免费").font(.caption).foregroundStyle(.secondary)
        }
        if prefs.hasKey {
            HStack {
                Label("密钥已存入钥匙串", systemImage: "key").foregroundStyle(.secondary)
                Spacer()
                Button("移除密钥") { prefs.updateKey(nil) }
            }
        } else {
            HStack {
                SecureField("OpenRouter API Key", text: $key).textFieldStyle(.roundedBorder)
                Button("保存") {
                    prefs.updateKey(key.trimmingCharacters(in: .whitespacesAndNewlines))
                    if prefs.hasKey { key = "" }
                }.disabled(key.isEmpty)
            }
        }
        HStack {
            Text("允许云端翻译的应用").fontWeight(.medium)
            Spacer()
            Button("添加…") { prefs.chooseApp(.cloud) }
        }
        if !prefs.cloudApps.isEmpty {
            ScrollView { appRows($prefs.cloudApps) }.frame(height: min(78, CGFloat(prefs.cloudApps.count * 28)))
        }
        Text("选区和邻近文字会发送给 OpenRouter 与模型提供方，可能被保留。请只添加可信的阅读应用。")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func appRows(_ apps: Binding<[String: String]>) -> some View {
        VStack(spacing: 4) {
            ForEach(apps.wrappedValue.keys.sorted(), id: \.self) { id in
                HStack {
                    Text(apps.wrappedValue[id] ?? id)
                    Spacer()
                    Button { apps.wrappedValue[id] = nil } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).accessibilityLabel("移除 \(apps.wrappedValue[id] ?? id)")
                }.frame(height: 23)
            }
        }
    }

    private var exclusions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("排除应用").font(.title3.bold())
            Text("划译不会读取这些应用中的选区。").foregroundStyle(.secondary)
            ScrollView { appRows($prefs.excluded) }.frame(height: 120)
                .overlay { if prefs.excluded.isEmpty { Text("尚未添加应用").foregroundStyle(.tertiary) } }
            HStack {
                Button("添加应用…") { prefs.chooseApp(.exclude) }
                Spacer()
                Button("完成") { showExclusions = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 354)
    }
}
