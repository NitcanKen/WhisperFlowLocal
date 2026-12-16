import Combine
import AppKit
import SwiftUI
import AVFoundation

typealias Payload = [String: Any]
public typealias StudioCallback = @convention(c) (UnsafePointer<CChar>?) -> Void

struct Entry: Identifiable, Decodable, Equatable {
    let id: Int
    let ts: Double
    let raw, formatted, app, profile: String
    let engine: String?
    var date: Date { Date(timeIntervalSince1970: ts) }
    var generated: Bool { profile == "Generate" }
    var symbol: String { generated ? "sparkles" : (profile == "Structured" ? "text.alignleft" : "waveform") }
    var tint: Color { generated ? .purple : (profile == "Structured" ? .teal : .flow) }
}

struct Word: Identifiable, Decodable, Equatable {
    let source, replacement: String
    var id: String { source + "\u{0}" + replacement }
}

struct Preferences: Decodable {
    let zh, llm_enabled, punctuation, copy_only, typing_effect, sounds, login: Bool
    let accessibility, input_monitoring, onboarded: Bool
    let language, output_language, ui_language, asr_engine, profile, vllm_model: String
    let ptt, toggle, generate: String
    let words: [Word]
    let theme, appearance, motion, qwen_asr_model: String
    let speech_hints, vllm_preset: String
    let traditional_hk: Bool
    let typing_cps: Double
}

struct Library: Decodable {
    var latest = [Entry]()
    var rows = [Entry]()
    var count = 0
    var more = false
    var matching = [Int]()
    var query = ""
}

struct Question: Decodable {
    let serial, index, count: Int
    let question: String
    let options: [String]
}

enum Page: String, CaseIterable, Identifiable {
    case studio, history, words, settings
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .studio: return "waveform"
        case .history: return "clock.arrow.circlepath"
        case .words: return "character.book.closed"
        case .settings: return "gearshape"
        }
    }
    func name(_ zh: Bool) -> String {
        switch self {
        case .studio: return zh ? "錄音室" : "Studio"
        case .history: return zh ? "歷史記錄" : "History"
        case .words: return zh ? "詞彙庫" : "Vocabulary"
        case .settings: return zh ? "設定" : "Settings"
        }
    }
}

struct Activity: Decodable, Equatable {
    var state = "loading"
    var mode = "dictate"
    var message = ""
    var local = false
    var fallback = false
    var capture = ""
    var recording: Bool { state == "recording" }
    var busy: Bool { !["error", "idle", "recording"].contains(state) }
    var processing: Bool { ["transcribing","formatting","generating"].contains(state) }
}

final class Meter {
    private var spring = Spring()
    private var last = CACurrentMediaTime()
    var envelope: Float { spring.value }
    var input: Float = 0 {
        didSet {
            let now = CACurrentMediaTime()
            spring.step(min(1,sqrt(max(input,0))*1.5), dt: Float(now - last), speed:19)
            last = now
        }
    }
    var started = Date()
}

struct Notice: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var symbol: String
    var undo: Int?
}

struct Removal: Decodable { let id, count: Int }
enum ListCommand { case selectAll, copy, delete, escape }

@MainActor final class Studio: ObservableObject {
    @Published var prefs: Preferences
    @Published var library = Library()
    @Published var activity = Activity()
    var phaseStarted = Date()
    @Published var performance: Performance?
    @Published var hintInfo: HintInfo?
    @Published var hintResult: HintResult?
    @Published var hintRequest: String?
    @Published var page = Page.studio
    @Published var settingsTab = "general"
    @Published var writing = false
    @Published var detail: Entry?
    @Published var notice: Notice?
    @Published var target = ""
    @Published var connection = "unknown"
    @Published var mic = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published var question: Question?
    @Published var showWelcome = false
    @Published var visible = true
    @Published var systemReduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    @Published var editor: ModelDraft?
    @Published var modelReply: ModelReply?
    let listCommand = PassthroughSubject<ListCommand,Never>()
    var reduced: Bool { systemReduced || prefs.motion == "reduced" }
    var theme: StudioTheme { StudioTheme(rawValue:prefs.theme) ?? .prism }
    @Published var search = "" {
        didSet {
            searchWork?.cancel()
            let task = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.send("search", ["value": self.search])
            }
            searchWork = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: task)
        }
    }
    let meter = Meter()
    var relay: StudioCallback
    var handoff: ((String) -> Void)?
    var locationChanged: (() -> Void)?
    private var searchWork: DispatchWorkItem?
    var zh: Bool { prefs.zh }
    var studioVisible: Bool { visible && page == .studio && detail == nil && !showWelcome }
    var liveWriting: Bool { activity.recording || activity.processing ? activity.mode == "generate" : writing }
    var tint: Color { liveWriting ? theme.writing : theme.accent }
    var motion: Animation? { reduced ? nil : .spring(response: 0.43, dampingFraction: 0.8) }

    init(prefs: Preferences, relay: @escaping StudioCallback) {
        self.prefs = prefs
        self.relay = relay
    }
    func t(_ english: String, _ chinese: String) -> String { zh ? chinese : english }
    func send(_ action: String, _ params: Payload = [:]) {
        var event = params
        event["action"] = action
        guard let data = try? JSONSerialization.data(withJSONObject: event) else { return }
        String(decoding: data, as: UTF8.self).withCString { relay($0) }
    }
    func set(_ name: String, _ value: Any) { send("set", ["key": name, "value": value]) }
    func go(_ dest: Page, tab: String? = nil) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        if !activity.capture.isEmpty { send("cancelCapture") }
        withAnimation(motion) {
            if let tab { settingsTab = tab }
            detail = nil
            page = dest
        }
    }
    func toast(_ message: String, _ symbol: String = "checkmark.circle.fill", undo: Int? = nil) {
        let fresh = Notice(title: message, symbol: symbol, undo: undo)
        withAnimation(motion) { notice = fresh }
        DispatchQueue.main.asyncAfter(deadline: .now() + (undo == nil ? 3.0 : 9.5)) { [weak self] in
            guard let self, self.notice?.id == fresh.id else { return }
            withAnimation(self.motion) { self.notice = nil }
        }
    }
    func undoLastRemoval() {
        guard let id = notice?.undo else { return }
        send("undoRemoval",["id":id])
        withAnimation(motion) { notice = nil }
    }
    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) {
            toast(t("Copied", "已複製"), "doc.on.doc.fill")
        }
    }
    func record() {
        guard !activity.busy, activity.capture.isEmpty else { return }
        if !activity.recording && (mic == .denied || mic == .restricted) {
            go(.settings, tab: "access")
            toast(t("Allow microphone access to record.", "請先允許咪高峰存取權限。"), "mic.slash.fill")
            return
        }
        if !activity.recording && mic == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { allowed in
                DispatchQueue.main.async {
                    self.mic = AVCaptureDevice.authorizationStatus(for: .audio)
                    if allowed && NSApp.isActive { self.record() }
                    else if !allowed { self.go(.settings, tab: "access") }
                }
            }
            return
        }
        send(activity.recording ? "stop" : "record", ["mode": writing ? "generate" : "dictate"])
    }
    var phaseLabel: String {
        switch activity.state {
        case "recording": return liveWriting ? t("Listening to your request", "聆聽緊你嘅要求") : t("Listening", "聆聽中")
        case "transcribing": return t("Transcribing…", "轉寫中…")
        case "formatting": return prefs.output_language == "auto" ? t("Polishing…","整理文字中…") : t("Translating…","翻譯中…")
        case "generating": return t("Writing…","撰寫中…")
        case "clarifying": return t("A quick question","補充資料")
        case "loading": return t("Preparing speech recognition…","準備語音辨識中…")
        case "error": return t("Try again", "再試一次")
        default: return writing ? t("Start writing", "開始生成") : t("Start dictating", "開始聽寫")
        }
    }
    var shortcuts: [(String,String)] {
        [(t("Dictate","按住聽寫"), prefs.ptt), (t("Write","按住生成"), prefs.generate),
         (t("Hands-free","免持錄音"), prefs.toggle)].filter { !$0.1.isEmpty }
    }
    var formats: [(String,String)] {
        [("Verbatim", t("Verbatim","原文口語")), ("Structured", t("Structured","書面結構化"))]
    }
    var inputs: [(String,String)] {
        [("auto",t("Automatic","自動辨識")), ("yue",t("Cantonese","廣東話")),
         ("en",t("English","英文")), ("mixed",t("Mixed","中英夾雜"))]
    }
    var outputs: [(String,String)] {
        [("auto", t("Same as speech","跟隨語音")), ("en",t("English","英文")),
         ("zh-Hant", t("Traditional Chinese","繁體中文")), ("zh-Hans",t("Simplified Chinese","簡體中文"))]
    }
}
