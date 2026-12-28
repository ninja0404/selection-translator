import AppKit
import OSLog

@MainActor
final class Coordinator {
    static let globalEvents: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown, .scrollWheel]
    let prefs: Preferences
    let bubble = Bubble()
    let engine = LocalTranslator()
    private let reader = SelectionReader()
    private let log = SelectionReader.log
    private var monitor: Any?
    private var localMonitor: Any?
    private var down: CGPoint?
    private var scrollOffset = CGPoint.zero
    private var readingSelection = false
    private var notifiedUnshared = Set<pid_t>()
    private var attempt: Task<Void, Never>?
    private var validation: Task<Void, Never>?
    private var cache: [Passage: (String, ContinuousClock.Instant)] = [:]
    private var expiry: Task<Void, Never>?
    private var sequence = 0

    init(_ prefs: Preferences) { self.prefs = prefs }

    func start() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: Self.globalEvents) { [weak self] event in
            self?.handle(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.window === self.bubble.panel {
                if event.type == .scrollWheel { self.bubble.hover?.clear() }
                return event
            }
            if event.type == .scrollWheel { self.handle(event) }
            else { self.cancel() }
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
        scrollOffset = .zero
        readingSelection = false
        guard attempt != nil || validation != nil || bubble.panel.isVisible else { return }
        sequence += 1
        attempt?.cancel()
        attempt = nil
        validation?.cancel()
        validation = nil
        if bubble.panel.isVisible { bubble.hide() }
        Task { await reader.reset() }
    }

    func beginSelection(at point: CGPoint) {
        cancel()
        down = point
    }

    static var mouseLocation: CGPoint {
        Placement.flip(NSEvent.mouseLocation, desktopTop: NSScreen.screens.first?.frame.maxY ?? 0)
    }

    func applicationActivated(pressedAt point: CGPoint) {
        beginSelection(at: down ?? point)
    }

    func dragOrigin(endingAt point: CGPoint) -> CGPoint? {
        defer { down = nil }
        guard let down, hypot(point.x - down.x, point.y - down.y) >= 3 else { return nil }
        return down
    }

    func scroll(x: CGFloat, y: CGFloat, precise: Bool) {
        guard down == nil, attempt != nil || bubble.panel.isVisible else { return }
        bubble.hover?.clear()
        let pointsPerUnit: CGFloat = precise ? 1 : 16
        scrollOffset.x += x * pointsPerUnit
        scrollOffset.y += y * pointsPerUnit
        guard hypot(scrollOffset.x, scrollOffset.y) >= 32 else { return }
        log.debug("selection: scrolled")
        cancel()
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .scrollWheel:
            scroll(x: event.scrollingDeltaX, y: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)
            return
        case .leftMouseDown, .leftMouseUp: break
        default: cancel(); return
        }
        let point = event.cgEvent?.location ?? Self.mouseLocation
        if event.type == .leftMouseDown {
            beginSelection(at: point)
            return
        }
        let origin = dragOrigin(endingAt: point)
        let manual = event.modifierFlags.contains(.option)
        guard origin != nil || event.clickCount >= 2,
              let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              prefs.permits(id, manual: manual) else { return }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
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
            let result: Capture?
            do {
                result = try await reader.read(pid: pid, point: point, dragStart: origin, manual: manual,
                                               screen: screen, retryAt: deadline, allowScreen: prefs.engine == .local && prefs.ocr)
            } catch is ScreenText.UnsharedWindow {
                guard isCurrent(pid, copied) else { return }
                log.debug("selection: window not shared")
                if notifiedUnshared.insert(pid).inserted || manual {
                    message("无法读取选区，请检查原应用的屏幕共享设置", at: pointer)
                }
                return
            } catch {
                guard isCurrent(pid, copied) else { return }
                log.debug("selection: screen highlight unavailable")
                if manual { message(error.localizedDescription, at: pointer) }
                return
            }
            guard let capture = result else {
                if !Task.isCancelled { log.debug("selection: no text") }
                if manual && !Task.isCancelled { message("没有读到可用选区", at: pointer) }
                return
            }
            guard isCurrent(pid, copied) else { return }
            let rect = capture.bounds.map { Placement.flip($0, desktopTop: top) } ?? CGRect(origin: pointer, size: .zero)
            var passage = capture.passage
            guard TextPolicy.accepts(passage, manual: manual) else {
                log.debug("selection: ignored by filter")
                return
            }
            if let boxes = capture.screenWords {
                guard prefs.engine == .local, prefs.ocr else { return }
                await present(passage, rect: rect, pointer: pointer) { range in
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                          let bounds = ScreenText.bounds(for: range, in: boxes) else { return nil }
                    return Placement.flip(bounds, desktopTop: top)
                }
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
            guard !Task.isCancelled else { return }
            guard TextPolicy.accepts(passage, manual: manual) else {
                log.debug("selection: context filtered")
                cancel()
                return
            }
            guard await isValid(pid, copied) else {
                if !Task.isCancelled { cancel() }
                return
            }
            let source = passage.selection
            let screenPID = prefs.engine == .local && prefs.ocr ? pid : nil
            await present(passage, rect: rect, pointer: pointer) { [reader] range in
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      let bounds = await reader.bounds(for: range, in: source, screenPID: screenPID),
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
                return Placement.flip(bounds, desktopTop: top)
            }
        }
    }

    private func isCurrent(_ pid: pid_t, _ change: Int) -> Bool {
        guard !Task.isCancelled else { return false }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            log.debug("selection: foreground changed")
            return false
        }
        if !readingSelection && NSPasteboard.general.changeCount != change {
            log.debug("selection: clipboard changed")
            return false
        }
        return true
    }

    private func isValid(_ pid: pid_t, _ change: Int) async -> Bool {
        guard !Task.isCancelled else { return false }
        let valid = await reader.unchanged(whileReading: readingSelection)
        guard isCurrent(pid, change) else { return false }
        if !valid { log.debug("selection: changed during validation") }
        return valid
    }

    private func watch(_ pid: pid_t, copied: Int) {
        validation = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(self?.readingSelection == true ? 600 : 220))
                guard !Task.isCancelled, let self else { return }
                let valid = await self.isValid(pid, copied)
                if Task.isCancelled { return }
                if !valid { self.cancel(); return }
            }
        }
    }

    func example(_ input: Passage, rect: CGRect, locate: SourceLocator? = nil) {
        cancel()
        guard prefs.ready else { prefs.notice = "请先准备好翻译引擎"; return }
        attempt = Task { await present(input, rect: rect, pointer: CGPoint(x: rect.midX, y: rect.minY), locate: locate) }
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
                await present(input, rect: area, pointer: point, autoDismiss: true)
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

    func scheduleProgress(rect: CGRect, pointer: CGPoint) -> Task<Void, Never> {
        let expected = sequence
        return Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(230))
            guard !Task.isCancelled, let self, sequence == expected else { return }
            bubble.show("翻译中…", selection: rect, pointer: pointer, waiting: true)
        }
    }

    private func present(_ input: Passage, rect: CGRect, pointer: CGPoint, autoDismiss: Bool = false, locate: SourceLocator? = nil) async {
        guard !Task.isCancelled else { return }
        let pending = scheduleProgress(rect: rect, pointer: pointer)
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
            let hover = locate.map {
                WordHover(source: input.selection, translation: result, engine: prefs.installed ? engine : nil, locate: $0)
            }
            bubble.show(result, selection: rect, pointer: pointer, selectionOnly: !input.hasContext, hover: hover)
            if input.hasContext { log.debug("bubble: translated with context") }
            else { log.debug("bubble: translated selection only") }
            readingSelection = !autoDismiss
            if autoDismiss { dismiss(after: min(60, max(8, 5 + result.count / 6))) }
        } catch {
            if !Task.isCancelled { message(error.localizedDescription, at: pointer) }
        }
    }
}
