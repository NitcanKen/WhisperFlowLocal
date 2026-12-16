import AppKit
import SwiftUI
import AVFoundation

@MainActor private var host: WindowHost?

@_cdecl("wf_install")
@MainActor public func installStudio(_ json: UnsafePointer<CChar>, _ callback: @escaping StudioCallback,
                                    _ test: Int32) -> Int32 {
    do {
        let prefs = try JSONDecoder().decode(Preferences.self, from: Data(String(cString: json).utf8))
        ProcessInfo.processInfo.processName = "WhisperFlow"
        let app = NSApplication.shared
        if test == 0 { app.setActivationPolicy(.regular) }
        let studio = Studio(prefs: prefs, relay: callback)
        let controller = WindowHost(studio, testing: test != 0)
        host = controller
        app.delegate = controller
        controller.configure()
        return 1
    } catch {
        NSLog("WhisperFlow could not decode the studio preferences: %@", String(describing: error))
        return 0
    }
}

@_cdecl("wf_level")
@MainActor public func updateLevel(_ level: Float) { host?.model.meter.input = level }

@_cdecl("wf_update")
@MainActor public func updateStudio(_ kind: UnsafePointer<CChar>, _ json: UnsafePointer<CChar>) -> Int32 {
    guard let host else { return 0 }
    let model = host.model
    let data = Data(String(cString: json).utf8)
    let decoder = JSONDecoder()
    do {
        switch String(cString: kind) {
        case "prefs":
            let old = model.zh
            let prefs = try decoder.decode(Preferences.self, from: data)
            if prefs.appearance != model.prefs.appearance { host.applyAppearance(prefs.appearance) }
            if prefs.theme != model.prefs.theme {
                withAnimation(model.motion) { model.prefs = prefs }
            } else { model.prefs = prefs }
            if old != model.zh { host.buildMenu() }
        case "performance":
            model.performance = try decoder.decode(Performance.self, from:data)
        case "hintInfo":
            model.hintInfo = try decoder.decode(HintInfo.self, from:data)
        case "hintResult":
            let result = try decoder.decode(HintResult.self, from:data)
            if model.hintRequest == result.id {
                model.hintRequest = nil
                model.hintResult = result
                if result.status == "changed" { model.send("hintInfo") }
            }
        case "modelDraft":
            model.modelReply = nil
            model.editor = try decoder.decode(ModelDraft.self, from:data)
        case "modelReply":
            model.modelReply = try decoder.decode(ModelReply.self, from:data)
        case "removal":
            let op = try decoder.decode(Removal.self, from:data)
            model.toast(model.t("Deleted \(op.count)","已刪除 \(op.count) 項"),"trash",undo:op.id)
        case "clipboard":
            model.copy(try decoder.decode(String.self, from:data))
        case "connection":
            let status = try decoder.decode(String.self, from:data)
            withAnimation(model.motion) { model.connection = status }
        case "library":
            let next = try decoder.decode(Library.self, from: data)
            model.library = next
        case "activity":
            let a = try decoder.decode(Activity.self, from: data)
            if !model.activity.recording && a.recording { model.meter.started = Date() }
            if model.activity.state != a.state { model.phaseStarted = Date() }
            model.activity = a
            host.activityChanged()
        case "question":
            host.showQuestion(try decoder.decode(Question.self, from: data))
        case "dismissQuestion": host.hideQuestion()
        case "toast":
            let info = try decoder.decode([String:String].self, from: data)
            host.notice(info["text"] ?? "", symbol: info["icon"] ?? "checkmark.circle.fill")
        case "result":
            let entry = try decoder.decode(Entry.self, from: data)
            withAnimation(model.motion) { model.detail = entry }
        case "navigate":
            if let page = Page(rawValue: try decoder.decode(String.self, from: data)) {
                model.go(page)
            }
        case "show": host.show()
        default: return 0
        }
        return 1
    } catch {
        NSLog("WhisperFlow could not decode a UI update: %@", String(describing: error))
        return 0
    }
}

@MainActor final class WindowHost: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: Studio
    let testing: Bool
    private(set) var window: NSWindow!
    private var icon: NSStatusItem?
    private var lastExternal: NSRunningApplication?
    private var overlay: NSPanel?
    private var clarify: FloatingPanel?
    private var monitor: Any?
    private var captureMonitor: Any?
    private var frameTimer: Timer?
    private var overlayID = 0
    private var showingMessage = false
    private var closeID = 0
    private var isClosing = false
    private var handoffPending = false

    init(_ studio: Studio, testing: Bool) {
        self.model = studio
        self.testing = testing
        super.init()
    }

    func configure() {
        applyAppearance(model.prefs.appearance)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:850)
        let size = NSSize(width: min(1080, screen.width - 24), height: min(744, screen.height - 20))
        window = NSWindow(contentRect: NSRect(origin:.zero,size:size),
                          styleMask: [.titled,.resizable,.miniaturizable,.closable,.fullSizeContentView],
                          backing:.buffered, defer:false)
        window.title = "WhisperFlow"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.backgroundColor = .windowBackgroundColor
        window.minSize = NSSize(width: 850, height: 620)
        window.delegate = self
        window.contentView = NSHostingView(rootView: StudioRoot().environmentObject(model))
        window.center()
        if !testing { window.setFrameAutosaveName("WhisperFlowStudio") }
        rememberTarget(NSWorkspace.shared.frontmostApplication)
        model.handoff = { [weak self] text in self?.insertBack(text) }
        model.locationChanged = { [weak self] in self?.refreshRecordingHUD() }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptions),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object:nil)
        buildMenu()
        window.contentView?.layoutSubtreeIfNeeded()
        captureMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self, event.window == self.window, self.window.attachedSheet == nil else { return event }
            let m = self.model
            if !m.activity.capture.isEmpty {
                if event.keyCode == 53 { m.send("cancelCapture") }
                return nil
            }
            guard !(self.window.firstResponder is NSTextView), m.detail == nil, !m.showWelcome else { return event }
            let command = event.modifierFlags.contains(.command)
            if command && event.charactersIgnoringModifiers == "z" && m.notice?.undo != nil {
                m.undoLastRemoval()
                return nil
            }
            guard m.page == .history || m.page == .words else { return event }
            if command && event.charactersIgnoringModifiers == "a" { m.listCommand.send(.selectAll) }
            else if command && event.charactersIgnoringModifiers == "c" { m.listCommand.send(.copy) }
            else if event.keyCode == 51 || event.keyCode == 117 { m.listCommand.send(.delete) }
            else if event.keyCode == 53 { m.listCommand.send(.escape) }
            else { return event }
            return nil
        }
        if testing { return }
        NSApp.applicationIconImage = brandIcon(size: 512)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(statusPressed)
        item.button?.sendAction(on: [.leftMouseUp,.rightMouseUp])
        icon = item
        activityChanged()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.relay(nil) }
        }
        frameTimer = timer
        RunLoop.main.add(timer, forMode:.common)
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        if testing { return }
        NSLog("WhisperFlow Studio ready. Microphone=%d InputMonitoring=%d Accessibility=%d",
              model.mic == .authorized ? 1 : 0, model.prefs.input_monitoring ? 1 : 0,
              model.prefs.accessibility ? 1 : 0)
        model.showWelcome = !model.prefs.onboarded
        show()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func applicationDidBecomeActive(_ note: Notification) {
        model.mic = AVCaptureDevice.authorizationStatus(for: .audio)
        model.send("refresh")
        refreshRecordingHUD()
    }
    func applicationDidResignActive(_ note: Notification) { refreshRecordingHUD() }
    func applicationWillTerminate(_ notification: Notification) {
        frameTimer?.invalidate()
        if let captureMonitor { NSEvent.removeMonitor(captureMonitor) }
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender == window {
            if !model.activity.capture.isEmpty { model.send("cancelCapture") }
            window.orderOut(nil)
            NSApp.hide(nil)
            activityChanged()
            return false
        }
        return true
    }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        let visible = window.occlusionState.contains(.visible)
        if visible != model.visible { model.visible = visible }
        refreshRecordingHUD()
    }
    func windowDidMiniaturize(_ notification: Notification) { activityChanged() }
    func windowDidDeminiaturize(_ notification: Notification) { activityChanged() }

    @objc func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        activityChanged()
    }
    @objc private func activated(_ n: Notification) {
        rememberTarget(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        activityChanged()
    }
    func applyAppearance(_ name: String) {
        switch name {
        case "light": NSApp.appearance = NSAppearance(named:.aqua)
        case "dark": NSApp.appearance = NSAppearance(named:.darkAqua)
        default: NSApp.appearance = nil
        }
    }
    @objc private func displayOptions() { model.systemReduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private func rememberTarget(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != getpid(), !app.isTerminated,
              app.activationPolicy == .regular else { return }
        lastExternal = app
        model.target = app.localizedName ?? ""
    }
    private func insertBack(_ text: String) {
        guard !handoffPending else { return }
        guard let dest = lastExternal, !dest.isTerminated, dest.processIdentifier != getpid(),
              model.prefs.accessibility, !model.prefs.copy_only else {
            model.copy(text)
            return
        }
        handoffPending = true
        let pid = dest.processIdentifier
        dest.activate(options: [])
        DispatchQueue.main.asyncAfter(deadline:.now() + 0.25) { [weak self] in
            guard let self else { return }
            self.handoffPending = false
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                self.model.send("insert", ["text":text, "pid":Int(pid)])
            } else {
                self.model.copy(text)
                self.show()
            }
        }
    }

    func buildMenu() {
        let base = NSMenu()
        func group(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            base.addItem(item)
            let menu = NSMenu(title:title)
            item.submenu = menu
            return menu
        }
        let t = model.t
        let app = group("WhisperFlow")
        app.addItem(withTitle:t("Settings…","設定…"),action:#selector(settings),keyEquivalent:",").target = self
        app.addItem(.separator())
        app.addItem(withTitle:t("Hide WhisperFlow","隱藏 WhisperFlow"),action:#selector(NSApp.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:t("Quit WhisperFlow","結束 WhisperFlow"),action:#selector(NSApp.terminate(_:)),keyEquivalent:"q")
        let edit = group(t("Edit","編輯"))
        for (title,action,key) in [(t("Undo","還原"),"undo:","z"),(t("Redo","重做"),"redo:","Z"),
                                  (t("Cut","剪下"),"cut:","x"),(t("Copy","複製"),"copy:","c"),
                                  (t("Paste","貼上"),"paste:","v"),(t("Select All","全選"),"selectAll:","a")] {
            edit.addItem(withTitle:title, action:Selector(action), keyEquivalent:key)
        }
        let view = group(t("View","顯示"))
        for (i, page) in Page.allCases.enumerated() {
            let item = view.addItem(withTitle:page.name(model.zh),action:#selector(jump(_:)),keyEquivalent:String(i + 1))
            item.tag = i
            item.target = self
        }
        let win = group(t("Window","視窗"))
        win.addItem(withTitle:t("Open WhisperFlow","開啟 WhisperFlow"),action:#selector(show),keyEquivalent:"0").target = self
        win.addItem(withTitle:t("Minimize","縮到最細"),action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        win.addItem(withTitle:t("Close","關閉"),action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        NSApp.mainMenu = base
    }
    @objc private func jump(_ sender: NSMenuItem) { show(); model.go(Page.allCases[sender.tag]) }
    @objc private func settings() { show(); model.go(.settings) }
    @objc private func handsFree() { model.send("toggle") }
    @objc private func statusPressed() {
        guard let button = icon?.button else { return }
        guard NSApp.currentEvent?.type == .rightMouseUp else { show(); return }
        let menu = NSMenu()
        let t = model.t
        menu.addItem(withTitle:t("Open WhisperFlow","開啟 WhisperFlow"),action:#selector(show),keyEquivalent:"").target = self
        menu.addItem(withTitle:model.activity.recording ? t("Finish recording","完成錄音") : t("Hands-free recording","免持錄音"),
                     action:#selector(handsFree),keyEquivalent:"").target = self
        menu.addItem(withTitle:t("Settings…","設定…"),action:#selector(settings),keyEquivalent:",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle:t("Quit WhisperFlow","結束 WhisperFlow"),action:#selector(NSApp.terminate(_:)),keyEquivalent:"q")
        icon?.menu = menu
        button.performClick(nil)
        icon?.menu = nil
    }

    func activityChanged() {
        let a = model.activity
        let symbol: String
        switch a.state {
        case "recording": symbol = "record.circle.fill"
        case "formatting", "generating", "clarifying": symbol = "sparkles"
        case "error": symbol = "exclamationmark.triangle"
        case "transcribing", "loading": symbol = "waveform.badge.magnifyingglass"
        default: symbol = "waveform"
        }
        let image = NSImage(systemSymbolName:symbol,accessibilityDescription:"WhisperFlow")
        image?.isTemplate = true
        icon?.button?.image = image
        icon?.button?.contentTintColor = a.recording ? .systemRed : nil
        icon?.button?.toolTip = "WhisperFlow · " + model.phaseLabel
        if a.recording || a.processing {
            refreshRecordingHUD()
        } else if a.state != "error" {
            hideHUD()
        }
        if a.state == "error" && !a.message.isEmpty && !isClosing {
            notice(a.message,symbol:"exclamationmark.triangle.fill")
        }
    }

    private func refreshRecordingHUD() {
        guard model.activity.recording || model.activity.processing else { return }
        let inStudio = window.isVisible && model.visible && !window.isMiniaturized &&
            NSApp.isActive && model.page == .studio && model.detail == nil && !model.showWelcome
        if inStudio {
            hideHUD()
        } else if overlay?.isVisible != true || showingMessage {
            presentHUD(message:nil, icon:nil)
        }
    }

    func notice(_ text: String, symbol: String) {
        if NSApp.isActive && window.isVisible {
            model.toast(text,symbol)
        } else {
            presentHUD(message:text, icon:symbol)
            let id = overlayID
            DispatchQueue.main.asyncAfter(deadline:.now() + 3) { [weak self] in
                if self?.overlayID == id { self?.hideHUD() }
            }
        }
    }
    func presentHUD(message: String?, icon: String?) {
        overlayID += 1
        let panel = overlay ?? floating(width:390, height:106, interactive:false)
        let view = RecordingHUD(message:message, symbol:icon).environmentObject(model)
        if !panel.isVisible || message != nil || showingMessage {
            panel.contentView = NSHostingView(rootView:view)
        }
        showingMessage = message != nil
        overlay = panel
        panel.orderFrontRegardless()
    }
    func hideHUD() {
        guard let panel = overlay else { return }
        overlayID += 1
        overlay = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = model.reduced ? 0 : 0.18
            panel.animator().alphaValue = 0
        } completionHandler: { panel.orderOut(nil) }
    }

    private func floating(width: CGFloat, height: CGFloat, interactive: Bool) -> FloatingPanel {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let area = screen?.visibleFrame ?? window.frame
        let frame = NSRect(x:area.midX - width/2, y:area.minY + 36, width:width,height:height)
        let p = FloatingPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.interactive = interactive
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.canHide = false
        p.isReleasedWhenClosed = false
        p.ignoresMouseEvents = !interactive
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        return p
    }
    func showQuestion(_ q: Question) {
        closeID += 1
        isClosing = false
        hideHUD()
        let panel = clarify ?? floating(width:500,height:410,interactive:true)
        clarify = panel
        model.question = q
        panel.ignoresMouseEvents = false
        panel.alphaValue = 1
        if !panel.isVisible {
            panel.contentView = NSHostingView(rootView: Clarification().environmentObject(model))
            panel.makeKeyAndOrderFront(nil)
        }
        panel.makeFirstResponder(panel.contentView)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
                guard let self, event.window == self.clarify, !self.isClosing, let q = self.model.question else { return event }
                if event.keyCode == 53 {
                    self.model.send("answer",["serial":q.serial,"choice":"skip"])
                    return nil
                }
                if !(self.clarify?.firstResponder is NSTextView), let key = event.characters,
                   let digit = Int(key), (1...q.options.count).contains(digit) {
                    self.model.send("answer",["serial":q.serial,"choice":"opt:\(digit - 1)"])
                    return nil
                }
                return event
            }
        }
    }
    func hideQuestion() {
        guard let panel = clarify else { model.send("closed"); return }
        isClosing = true
        closeID += 1
        let mark = closeID
        panel.ignoresMouseEvents = true
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        withAnimation(model.reduced ? nil : .easeIn(duration: 0.16)) { model.question = nil }
        DispatchQueue.main.asyncAfter(deadline:.now() + (model.reduced ? 0 : 0.18)) { [weak self] in
            guard let self, self.closeID == mark else { return }
            panel.orderOut(nil)
            self.clarify = nil
            self.isClosing = false
            self.model.send("closed")
        }
    }
}

private final class FloatingPanel: NSPanel {
    var interactive = false
    override var canBecomeKey: Bool { interactive }
    override var canBecomeMain: Bool { false }
}
