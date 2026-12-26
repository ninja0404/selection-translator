import AppKit
import OSLog

@MainActor
final class Coordinator {
    let prefs: Preferences
    let bubble = Bubble()
    let engine = LocalTranslator()
    private let reader = SelectionReader()
    private let log = SelectionReader.log
    private var monitor: Any?
    private var localMonitor: Any?
    private var down: CGPoint?
    private var attempt: Task<Void, Never>?
    private var validation: Task<Void, Never>?
    private var cache: [Passage: (String, ContinuousClock.Instant)] = [:]
    private var expiry: Task<Void, Never>?
    private var sequence = 0

    init(_ prefs: Preferences) { self.prefs = prefs }

    func start() {
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown, .scrollWheel]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            self?.handle(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
            if event.window !== self?.bubble.panel { self?.cancel() }
            return event
        }
        if monitor == nil { prefs.notice = "无法监听鼠标事件，请检查系统授权并重新启动划译" }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        monitor = nil
        localMonitor = nil
        cancel()
    }

    func settingsChanged() {
        cancel()
        cache.removeAll()
        expiry?.cancel()
        expiry = nil
        if !prefs.enabled || prefs.engine != .local { Task { await engine.unload() } }
    }

    private func expireCache() {
        let now = ContinuousClock.now
        cache = cache.filter { $0.value.1 > now }
        guard let deadline = cache.values.map({ $0.1 }).min() else { expiry = nil; return }
        expiry = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            if !Task.isCancelled { self?.expireCache() }
        }
    }

    func cancel() {
        down = nil
        guard attempt != nil || validation != nil || bubble.panel.isVisible else { return }
        sequence += 1
        attempt?.cancel()
        attempt = nil
        validation?.cancel()
        validation = nil
        bubble.hide()
        Task { await reader.reset() }
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .scrollWheel:
            guard down == nil, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else { return }
            if attempt != nil { log.debug("selection: scrolled") }
            cancel()
            return
        case .leftMouseDragged:
            guard down == nil else { return }
            log.debug("selection: drag without initial press")
        case .leftMouseDown, .leftMouseUp: break
        default: cancel(); return
        }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let point = event.cgEvent?.location ?? Placement.flip(NSEvent.mouseLocation, desktopTop: top)
        if event.type != .leftMouseUp {
            cancel()
            down = point
            return
        }
        let origin = down
        down = nil
        let manual = event.modifierFlags.contains(.option)
        let isDrag = origin.map { hypot(point.x-$0.x, point.y-$0.y) >= 3 } ?? false
        guard isDrag || event.clickCount >= 2,
              let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              prefs.permits(id, manual: manual) else { return }
        let pointer = Placement.flip(point, desktopTop: top)
        guard Access.allowed(id) else {
            log.debug("selection: target not authorized")
            if manual { message("请在系统设置中允许划译访问此应用", at: pointer) }
            return
        }
        log.debug("selection: reading")
        let pid = app.processIdentifier
        let copied = NSPasteboard.general.changeCount
        guard let display = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) else { return }
        let screen = Placement.flip(display.frame, desktopTop: top)
        let deadline = ContinuousClock.now + .milliseconds(manual ? 45 : 145)
        attempt = Task {
            try? await Task.sleep(for: .milliseconds(25))
            guard isCurrent(pid, copied) else { return }
            guard let capture = await reader.read(pid: pid, point: point, dragStart: isDrag ? origin : nil,
                                                  manual: manual, screen: screen, retryAt: deadline) else {
                if !Task.isCancelled { log.debug("selection: no text") }
                if manual && !Task.isCancelled { message("没有读到可用选区", at: pointer) }
                return
            }
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard await isValid(pid, copied) else { return }
            let rect = capture.bounds.map { Placement.flip($0, desktopTop: top) } ?? CGRect(origin: pointer, size: .zero)
            var passage = capture.passage
            guard TextPolicy.accepts(passage, manual: manual) else {
                log.debug("selection: ignored by filter")
                return
            }
            watch(pid, copied: copied)
            if prefs.engine == .local, prefs.ocr, !passage.hasContext, let bounds = capture.bounds {
                do {
                    let crop = CGRect(x: bounds.midX - 390, y: bounds.midY - 160, width: 780, height: 320)
                    passage = try await ScreenText.read(pid: pid, region: crop, anchor: bounds, selection: passage.selection)
                } catch {
                    if !Task.isCancelled { message("补充上下文失败 · \(error.localizedDescription)", at: pointer) }
                    return
                }
            }
            guard TextPolicy.accepts(passage, manual: manual) else {
                log.debug("selection: context filtered")
                return
            }
            guard await isValid(pid, copied) else { return }
            await present(passage, rect: rect, pointer: pointer)
        }
    }

    private func isCurrent(_ pid: pid_t, _ change: Int) -> Bool {
        guard !Task.isCancelled else { return false }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            log.debug("selection: foreground changed")
            return false
        }
        guard NSPasteboard.general.changeCount == change else {
            log.debug("selection: clipboard changed")
            return false
        }
        return true
    }

    private func isValid(_ pid: pid_t, _ change: Int) async -> Bool {
        guard !Task.isCancelled else { return false }
        let valid = await reader.unchanged()
        guard isCurrent(pid, change) else { return false }
        if !valid { log.debug("selection: changed during validation") }
        return valid
    }

    private func watch(_ pid: pid_t, copied: Int) {
        validation = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled, let self else { return }
                let valid = await self.isValid(pid, copied)
                if Task.isCancelled { return }
                if !valid { self.cancel(); return }
            }
        }
    }

    func example(_ input: Passage, rect: CGRect) {
        cancel()
        guard prefs.ready else { prefs.notice = "请先准备好翻译引擎"; return }
        attempt = Task { await present(input, rect: rect, pointer: CGPoint(x: rect.midX, y: rect.minY)) }
    }

    func recognize(pid: pid_t, area: CGRect) {
        cancel()
        guard prefs.engine == .local, prefs.ocr, prefs.installed else { return }
        let point = CGPoint(x: area.midX, y: area.minY)
        let region = Placement.flip(area, desktopTop: NSScreen.screens.first?.frame.maxY ?? 0)
        attempt = Task {
            do {
                let input = try await ScreenText.read(pid: pid, region: region, anchor: nil, selection: nil)
                try Task.checkCancellation()
                guard TextPolicy.accepts(input, manual: true) else { message("选区过长或包含敏感内容", at: point); return }
                await present(input, rect: area, pointer: point)
            } catch {
                if !Task.isCancelled { message(error.localizedDescription, at: point) }
            }
        }
    }

    private func message(_ text: String, at point: CGPoint) {
        bubble.show(text, selection: CGRect(origin: point, size: .zero), pointer: point, failed: true)
        dismiss(after: 4)
    }

    private func dismiss(after seconds: Int) {
        let expected = sequence
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if self?.sequence == expected { self?.cancel() }
        }
    }

    private func present(_ input: Passage, rect: CGRect, pointer: CGPoint) async {
        guard !Task.isCancelled else { return }
        let pending = Task {
            try? await Task.sleep(for: .milliseconds(230))
            guard !Task.isCancelled else { return }
            bubble.show("翻译中…", selection: rect, pointer: pointer, waiting: true)
        }
        defer { pending.cancel() }
        do {
            let result: String
            if let cached = cache[input], cached.1 > .now {
                result = cached.0
            } else {
                switch prefs.engine {
                case .local: result = try await engine.translate(input)
                case .router: result = try await Router.translate(input, model: prefs.model)
                }
                try Task.checkCancellation()
                if cache.count >= 48 { cache.removeAll() }
                cache[input] = (result, .now + .seconds(120))
                if expiry == nil { expireCache() }
            }
            bubble.show(result, selection: rect, pointer: pointer, selectionOnly: !input.hasContext)
            if input.hasContext { log.debug("bubble: translated with context") }
            else { log.debug("bubble: translated selection only") }
            dismiss(after: min(60, max(8, 5 + result.count / 6)))
        } catch {
            if !Task.isCancelled { message(error.localizedDescription, at: pointer) }
        }
    }
}
