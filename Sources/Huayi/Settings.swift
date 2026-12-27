import SwiftUI

extension NSColor {
    static let settingsCanvas = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.105, green: 0.11, blue: 0.13, alpha: 1)
            : NSColor(srgbRed: 0.962, green: 0.967, blue: 0.976, alpha: 1)
    }
    static let settingsPanel = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.158, green: 0.165, blue: 0.185, alpha: 1) : .white
    }
}

enum SettingsPane: String, Identifiable {
    case engine = "翻译引擎"
    case access = "跨应用划词"
    case exclusions = "排除应用"

    var id: Self { self }

    var icon: SettingsIcon {
        switch self {
        case .engine: SettingsIcon(symbol: "character.bubble", color: .blue)
        case .access: SettingsIcon(symbol: "macwindow.on.rectangle", color: .indigo)
        case .exclusions: SettingsIcon(symbol: "minus.circle", color: .gray)
        }
    }
}

struct SettingsIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

extension View {
    func settingsSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return self
            .background(Color(nsColor: .settingsPanel), in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.075), lineWidth: 0.7).allowsHitTesting(false))
    }

    func settingsNotice(_ prefs: Preferences, active: Bool = true) -> some View {
        alert("划译", isPresented: Binding(get: { active && prefs.notice != nil }, set: { if !$0 { prefs.notice = nil } })) {
            Button("好") { prefs.notice = nil }
        } message: { Text(prefs.notice ?? "") }
    }
}

struct Settings: View {
    @ObservedObject var prefs: Preferences
    let controller: Coordinator
    @State private var sample = Example.harbor
    @State private var pane: SettingsPane?

    var body: some View {
        VStack(spacing: 17) {
            header
            TrialCard(sample: $sample, onTranslate: controller.example)
            VStack(spacing: 0) {
                engine
                Divider().padding(.leading, 60)
                access
                Divider().padding(.leading, 60)
                recognition
                Divider().padding(.leading, 60)
                link(.exclusions, detail: "不读取这些应用中的选区",
                     value: prefs.excluded.isEmpty ? "未设置" : "\(prefs.excluded.count) 个应用")
            }
            .settingsSurface()

            HStack(spacing: 6) {
                if prefs.enabled {
                    Text("按住")
                    Text("⌥ Option").font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
                    Text("划选，手动翻译术语或代码")
                } else {
                    Text("自动划译已暂停，仍可在上方试读")
                }
            }
            .font(.callout).foregroundStyle(.secondary).frame(height: 19)
        }
        .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 17)
        .frame(width: 544).fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .settingsCanvas))
        .onChange(of: sample) { controller.cancel() }
        .sheet(item: $pane) { SettingsDetail(prefs: prefs, pane: $0) }
        .settingsNotice(prefs, active: pane == nil)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable()
                .frame(width: 54, height: 54).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("划译").font(.system(size: 22, weight: .semibold))
                HStack(spacing: 6) {
                    Circle()
                        .fill(!prefs.enabled ? Color.gray : (prefs.setupIssue == nil ? .green : .orange))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(prefs.status).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("自动划译", isOn: $prefs.enabled)
                .font(.body.weight(.medium)).toggleStyle(.switch)
        }.padding(.trailing, 4)
    }

    @ViewBuilder private var engine: some View {
        if prefs.engine == .local {
            if let progress = prefs.progress {
                link(.engine, detail: "Hy-MT3 1.8B", value: progress >= 1 ? "正在校验" : "下载中 \(progress.formatted(.percent))")
            } else {
                link(.engine, detail: prefs.installed ? "Hy-MT3 1.8B · 文字留在本机" : "Hy-MT3 1.8B · 1.35 GB",
                     value: prefs.installed ? "本地" : "下载模型", actionNeeded: !prefs.installed)
            }
        } else {
            link(.engine, detail: "OpenRouter · \(prefs.model.title)",
                 value: !prefs.hasKey ? "配置密钥" : (prefs.cloudApps.isEmpty ? "添加应用" : "免费云端"),
                 actionNeeded: !prefs.hasKey || prefs.cloudApps.isEmpty)
        }
    }

    @ViewBuilder private var access: some View {
        if let target = prefs.target {
            let excluded = prefs.excluded[target.id] != nil
            let status = excluded ? "已排除" : (prefs.targetAllowed ? "已授权读取选区" : "尚未授权")
            let needsAccess = !excluded && !prefs.targetAllowed
            link(.access, detail: "\(target.name) · \(status)", value: needsAccess ? "去授权" : "管理", actionNeeded: needsAccess)
        } else {
            link(.access, detail: prefs.trusted ? "已授权读取选区" : "允许划译读取选区和邻近文字",
                 value: prefs.trusted ? "管理" : "去授权", actionNeeded: !prefs.trusted)
        }
    }

    private var recognition: some View {
        let local = prefs.engine == .local
        let pending = local && prefs.wantsOCR && !prefs.screenAllowed
        let detail = !local ? "仅本地引擎可用，图片不会上传" :
            (prefs.screenAllowed ? (prefs.ocr ? "录屏已授权 · 定位原词、补充上下文和识别图片" : "录屏已授权 · 识别已关闭") :
                (pending ? "等待录屏授权" : "辅助定位原词、补充上下文和识别图片需录屏权限"))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                SettingsIcon(symbol: "text.viewfinder", color: .teal)
                rowTitle("本地屏幕识别", detail: detail)
                Spacer()
                Toggle("本地屏幕识别", isOn: Binding(get: { local && prefs.wantsOCR }, set: prefs.setOCR))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!local)
            }
            .padding(.horizontal, 17).frame(minHeight: 62)
            if pending {
                HStack(spacing: 14) {
                    Button("管理录屏权限…", action: prefs.openScreenAccess)
                    Button("在访达中显示划译", action: prefs.revealApp)
                }
                .buttonStyle(.link).controlSize(.small)
                .padding(.leading, 60).padding(.bottom, 12)
            }
        }
    }

    private func rowTitle(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 14, weight: .medium))
            Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }

    private func link(_ item: SettingsPane, detail: String, value: String, actionNeeded: Bool = false) -> some View {
        Button { pane = item } label: {
            HStack(spacing: 13) {
                item.icon
                rowTitle(item.rawValue, detail: detail)
                Spacer()
                HStack(spacing: 7) {
                    Text(value)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }.fixedSize().foregroundStyle(actionNeeded ? Color.accentColor : .secondary)
            }
            .padding(.horizontal, 17).frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowStyle())
        .accessibilityLabel(item.rawValue).accessibilityValue("\(detail)，\(value)")
    }
}

struct SettingsRowStyle: ButtonStyle {
    @State var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(configuration.isPressed ? 0.09 : (hovered ? 0.045 : 0)), in: Rectangle())
            .onHover { hovered = $0 }
    }
}

struct TrialCard: View {
    @Binding var sample: Example
    let onTranslate: (Passage, CGRect, SourceLocator?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var segment

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Example.allCases, id: \.self) { item in
                    let active = item == sample
                    Button { sample = item } label: {
                        Text(item.rawValue)
                            .font(.callout.weight(active ? .semibold : .medium))
                            .foregroundStyle(active ? Color(nsColor: item.accent) : .primary.opacity(0.72))
                            .frame(width: 53, height: 24)
                            .background {
                                if active {
                                    Capsule().fill(Color(nsColor: .settingsPanel))
                                        .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
                                        .matchedGeometryEffect(id: "sample", in: segment)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(3).background(.primary.opacity(0.06), in: Capsule())
            .animation(reduceMotion ? nil : .snappy(duration: 0.24, extraBounce: 0), value: sample)
            .accessibilityElement(children: .contain).accessibilityLabel("试读语境")
            Spacer()
            Trial(example: sample, onTranslate: onTranslate)
                .frame(width: 330, height: 64)
            Spacer()
            Label("点按划线词，或拖选任意文字", systemImage: "cursorarrow.click")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 21).padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 176)
        .background {
            ZStack { TrialScene(example: sample).id(sample).transition(.opacity) }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: sample)
        }
        .settingsSurface()
    }
}
