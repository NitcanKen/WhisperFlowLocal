import SwiftUI
import AVFoundation

struct SettingRow<Accessory:View>: View {
    let title, subtitle, icon: String
    var color: Color = .flow
    @ViewBuilder var accessory: () -> Accessory
    init(_ title:String, _ subtitle:String = "", _ icon:String, _ color:Color = .flow,
         @ViewBuilder accessory:@escaping ()->Accessory) {
        self.title = title; self.subtitle = subtitle; self.icon = icon; self.color = color; self.accessory = accessory
    }
    var body: some View {
        HStack(spacing:13) {
            Image(systemName:icon).font(.system(size:15,weight:.medium)).foregroundStyle(.white)
                .frame(width:31,height:31).background(color.gradient,in:RoundedRectangle(cornerRadius:9))
                .shadow(color:color.opacity(0.16),radius:4,y:2)
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:14,weight:.medium))
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            Spacer()
            accessory().accessibilityLabel(title)
        }.padding(.horizontal,15).padding(.vertical,11).frame(minHeight:57).hoverPlate(12)
    }
}

struct OptionsHeader:View {
    @EnvironmentObject var m:Studio
    let title:String
    @Binding var expanded:Bool
    var body:some View {
        Button {
            NSApp.keyWindow?.makeFirstResponder(nil)
            withAnimation(m.motion) { expanded.toggle() }
        } label: {
            HStack(spacing:9) {
                Image(systemName:"chevron.right").font(.caption.bold())
                    .rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(.secondary)
                Text(title).font(.headline)
                Spacer()
            }.frame(minHeight:27).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityValue(expanded ? m.t("Expanded","已展開") : m.t("Collapsed","已收起"))
    }
}

struct SettingsPage: View {
    @State private var resetKeys = false
    @State private var showTextOptions = false
    @State private var showPerformance = false
    @State private var rate:Double?
    @State private var typedRate:String?
    @FocusState private var editingRate:Bool
    @EnvironmentObject private var m: Studio
    var body: some View {
        let t = m.t
        VStack(spacing:0) {
            Heading(Page.settings.name(m.zh)) {
                Segments(options:[("general",t("General","一般"),""),("appearance",t("Appearance","外觀"),""),("keys",t("Shortcuts","快捷鍵"),""),
                                  ("models",t("Models","模型"),""),("access",t("Access","權限"),"")],
                         selected:$m.settingsTab)
            }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing:16) {
                        switch m.settingsTab {
                        case "appearance": AppearancePane()
                        case "keys": keys
                        case "models": models
                        case "access": AccessRows()
                        default: general
                        }
                    }.padding(.horizontal,4).padding(.vertical,16)
                        .id(m.settingsTab).transition(.opacity.combined(with:.offset(y:8)))
                }.padding(.horizontal,-4)
                    .onChange(of:showPerformance) { _,open in
                        if open {
                            DispatchQueue.main.asyncAfter(deadline:.now() + (m.reduced ? 0.01 : 0.24)) {
                                withAnimation(m.motion) { scroll.scrollTo("performance",anchor:.bottom) }
                            }
                        }
                    }
                    .onChange(of:showTextOptions) { _,open in
                        guard open else { return }
                        DispatchQueue.main.asyncAfter(deadline:.now() + (m.reduced ? 0.01 : 0.24)) {
                            withAnimation(m.motion) { scroll.scrollTo("languages",anchor:.bottom) }
                        }
                    }
            }
        }.padding(.horizontal,40)
            .onChange(of:m.settingsTab) { _,_ in m.send("cancelCapture") }
            .alert(t("Restore all default shortcuts?","還原全部預設快捷鍵？"),isPresented:$resetKeys) {
                Button(t("Restore","還原")) { m.send("resetKeys") }
                Button(t("Cancel","取消"),role:.cancel) {}
            }
    }
    @ViewBuilder private var general: some View {
        let t = m.t
        VStack(spacing:0) {
            SettingRow(t("Interface language","介面語言"), "", "globe") {
                picker("ui_language",m.prefs.ui_language,[("auto",t("System","跟隨系統")),("zh-HK","繁體中文（香港）"),("en","English")])
            }
            SettingRow(t("Open at login","登入時自動啟動"), "", "power", .green) { toggle("login",m.prefs.login) }
            SettingRow(t("Sound cues","提示音"), "", "speaker.wave.2.fill", .orange) { toggle("sounds",m.prefs.sounds) }
        }.padding(5).well().rise(1)
        VStack(spacing:0) {
            SettingRow(t("Copy only","只複製"),t("Keep text on the clipboard instead of inserting it.","將文字留喺剪貼簿，方便手動貼上。"),"doc.on.doc.fill",.indigo) {
                toggle("copy_only",m.prefs.copy_only)
            }
            SettingRow(t("Typing effect","打字機效果"),t("Turn off for a single paste.","關閉後會一次過貼上。"),"keyboard",.teal) {
                toggle("typing_effect",m.prefs.typing_effect).disabled(m.prefs.copy_only)
            }
            if !m.prefs.copy_only && m.prefs.typing_effect {
                SettingRow(t("Typing speed","輸入速度"),t("Characters per second for short passages.","短句每秒輸入嘅字元數。"),"speedometer",.teal) {
                    HStack {
                        Slider(value:Binding(get:{rate ?? m.prefs.typing_cps},set:{rate = $0}),in:1...500,step:1) { editing in
                            if editing { editingRate = false }
                            if !editing, let rate { m.set("typing_cps",rate); self.rate = nil }
                        }.frame(width:135)
                        TextField(t("Speed","速度"),text:Binding(
                            get:{typedRate ?? String(Int(rate ?? m.prefs.typing_cps))},
                            set:{typedRate = $0}))
                            .monospacedDigit().multilineTextAlignment(.trailing)
                            .frame(width:48).focused($editingRate)
                            .onSubmit { commitRate(); editingRate = false }
                            .onChange(of:editingRate) { _,editing in
                                if !editing { commitRate() }
                            }
                    }
                }
            }
            SettingRow(t("Punctuation","標點符號"),t("Applies to Verbatim dictation.","適用於原文口語模式。"),"quote.opening",.pink) {
                toggle("punctuation",m.prefs.punctuation)
            }
        }.padding(5).well().rise(1)
        VStack(spacing:0) {
            OptionsHeader(title:t("Dictation and language","聽寫同語言"),expanded:$showTextOptions)
            if showTextOptions {
                SettingRow(t("Format","格式"),"","text.alignleft",m.theme.accent) {
                    picker("profile",m.prefs.profile,m.formats)
                }
                SettingRow(t("Spoken language","辨識語言"),"","waveform",.teal) {
                    picker("language",m.prefs.language,m.inputs)
                }
                SettingRow(t("Output language","輸出語言"),"","globe",.indigo) {
                    picker("output_language",m.prefs.output_language,m.outputs)
                }
                SettingRow(t("Hong Kong Traditional Chinese","香港繁體中文"),
                           t("Applies when the output follows your speech.","輸出語言跟隨語音時適用。"),"character.book.closed",.orange) {
                    toggle("traditional_hk",m.prefs.traditional_hk).disabled(m.prefs.output_language != "auto")
                }
            }
        }.padding(18).well().id("languages")
        HStack {
            Spacer()
            Button(t("Quit WhisperFlow","結束 WhisperFlow")) { NSApp.terminate(nil) }
        }.padding(.horizontal,5)
    }
    private func commitRate() {
        guard let text = typedRate else { return }
        typedRate = nil
        if let exact = Int(text.trimmingCharacters(in:.whitespaces)), (1...500).contains(exact) {
            if Double(exact) != m.prefs.typing_cps { m.set("typing_cps",exact) }
        } else {
            m.toast(m.t("Enter a speed from 1 to 500.","請輸入 1 至 500 之間嘅速度。"),"speedometer")
        }
    }
    @ViewBuilder private var keys: some View {
        let t = m.t
        VStack(spacing:0) {
            SettingRow(t("Hold to dictate","按住聽寫"), t("Click the key to change it.","撳右邊按鍵重新設定。"),"mic.fill") {
                key("ptt",m.prefs.ptt)
            }
            SettingRow(t("Hold to write","按住生成"), t("Hold your combination, then release.","按住你想用嘅組合鍵，再放手。"),"sparkles",.violet) {
                key("generate",m.prefs.generate)
            }
            SettingRow(t("Hands-free","免持錄音"),t("Press once to start and again to finish.","撳一次開始，再撳一次完成。"),"keyboard",.teal) {
                key("toggle",m.prefs.toggle)
            }
        }.padding(5).well().rise(1)
        if !m.activity.capture.isEmpty {
            Label(t("Press your new shortcut. Esc cancels.","撳低新快捷鍵，按 Esc 取消。"),systemImage:"keyboard")
                .foregroundStyle(.tint).padding().transition(.opacity.combined(with:.scale))
        }
        HStack {
            Button(t("Restore default shortcuts","還原預設快捷鍵")) { resetKeys = true }
                .disabled(m.activity.recording || m.activity.busy)
            Spacer()
        }
        if !m.prefs.input_monitoring {
            Button(t("Review Input Monitoring access","檢查輸入監控權限")) { m.go(.settings,tab:"access") }.buttonStyle(.link)
        }
    }
    @ViewBuilder private var models: some View {
        let t = m.t
        VStack(spacing:0) {
            SettingRow(t("Speech recognition","語音辨識"), t("SenseVoice runs on this Mac. Remote ASR sends audio to your configured server.","SenseVoice 喺呢部 Mac 處理。遠端辨識會傳送錄音至你設定嘅伺服器。"),"waveform") {
                picker("asr_engine",m.prefs.asr_engine,[("sensevoice","SenseVoice"),("qwen3","Qwen3-ASR")])
                    .disabled(m.activity.busy || m.activity.recording)
            }
            if m.activity.fallback { Text(t("Using local fallback","暫用本機辨識")).foregroundStyle(.orange).padding(8) }
            SettingRow(t("Remote speech model","遠端辨識模型"),m.prefs.qwen_asr_model,"mic.fill",.teal) {
                edit("asr")
            }
        }.padding(5).well().rise()
        VStack(spacing:0) {
            SettingRow(t("AI cleanup","AI 清理"),t("Translation and writing always use the private model.","翻譯同生成會繼續使用私人模型。"),"sparkles",.violet) {
                toggle("llm_enabled",m.prefs.llm_enabled)
            }
            SettingRow(t("Language model","語言模型"), m.presetLabel(m.prefs.vllm_preset) + " · " + m.prefs.vllm_model,"cpu",.indigo) {
                edit("llm")
            }
        }.padding(5).well().rise(1)
        VStack(spacing:0) {
            SettingRow(t("AI connection","AI 連線"),connectionText,"network",connectionColor) {
                if m.connection == "checking" {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        m.connection = "checking"
                        m.send("checkConnection")
                    } label: {
                        Label(t("Test connection","測試連線"),systemImage:"arrow.clockwise")
                    }
                }
            }
        }.padding(5).well().rise(1)
        PerformanceView(expanded:$showPerformance).id("performance")
    }
    private func edit(_ kind:String) -> some View {
        Button { m.send("editModel",["key":kind]) } label: {
            Label(m.t("Configure…","設定模型…"),systemImage:"slider.horizontal.3")
        }
    }
    private var connectionText: String {
        switch m.connection {
        case "online": return m.t("Private model reachable","已連接私人模型")
        case "offline": return m.t("Unavailable. Check your SSH tunnel and access token.","暫時未能連線，請檢查 SSH 通道同存取權杖。")
        case "missing": return m.t("Connected. Choose a model listed on the server.","已連線，請選擇伺服器提供嘅模型。")
        case "unauthorized": return m.t("Access denied. Check the API key.","未獲授權，請檢查 API 金鑰。")
        case "catalog": return m.t("Connected. No model list available.","已連線，伺服器未有提供模型清單。")
        case "checking": return m.t("Checking…","檢查中…")
        default: return m.t("Test the private endpoint without sending speech.","檢查私人伺服器連線，唔會傳送語音。")
        }
    }
    private var connectionColor: Color {
        switch m.connection {
        case "online": return .green
        case "offline","missing","unauthorized","catalog": return .orange
        default: return .flow
        }
    }
    private func key(_ name: String, _ value: String) -> some View {
        let waiting = m.activity.capture == name
        return HStack(spacing:2) {
            Button { m.send(waiting ? "cancelCapture" : "capture",["key":name]) } label: {
                KeyBadge(text:waiting ? m.t("Listening…","等待按鍵…") : value.isEmpty ? m.t("Set","設定") : value)
                    .foregroundStyle(waiting ? Color.orange : m.theme.accent).padding(5)
            }.buttonStyle(Press())
            if name != "ptt" && !value.isEmpty && !waiting {
                SymbolButton("xmark.circle",m.t("Disable shortcut","停用快捷鍵")) { m.send("disableKey",["key":name]) }
            }
        }.disabled(m.activity.recording || m.activity.busy)
    }
    private func picker(_ name:String,_ current:String,_ list:[(String,String)]) -> some View {
        Picker("",selection:Binding(get:{current},set:{m.set(name,$0)})) {
            ForEach(list,id:\.0) { option in Text(option.1).tag(option.0) }
        }.labelsHidden().frame(width:161)
    }
    private func toggle(_ name:String, _ value:Bool) -> some View {
        Toggle("", isOn:Binding(get:{ value },set:{ m.set(name,$0) }))
            .toggleStyle(.switch).labelsHidden().controlSize(.regular)
    }
}

struct AccessRows: View {
    @EnvironmentObject var m: Studio
    var body: some View {
        let t = m.t
        VStack(spacing:0) {
            SettingRow(t("Microphone","咪高峰"),t("Record your voice.","擷取你嘅聲音。"),"mic.fill",.red) {
                access("mic",m.mic == .authorized)
            }
            SettingRow(t("Input Monitoring","輸入監控"),t("Listen for your global shortcuts.","喺其他 App 使用快捷鍵。"),"keyboard",.indigo) {
                access("keys",m.prefs.input_monitoring)
            }
            SettingRow(t("Accessibility","輔助使用"),t("Insert text directly in other apps.","直接喺其他 App 輸入文字。"),"accessibility") {
                access("access",m.prefs.accessibility)
            }
        }.padding(5).well().rise(1)
        Text(t("After granting access in System Settings, quit and reopen WhisperFlow.",
               "喺系統設定授權之後，請結束再重開 WhisperFlow。"))
            .font(.system(size:12.5)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
    @ViewBuilder func access(_ name: String, _ allowed:Bool) -> some View {
        if allowed {
            Label(m.t("Allowed","已允許"),systemImage:"checkmark.circle.fill").foregroundStyle(.green)
        } else {
            Button(m.t("Allow…","允許…")) {
                if name == "mic" && m.mic == .notDetermined {
                    AVCaptureDevice.requestAccess(for:.audio) { _ in
                        DispatchQueue.main.async { m.mic = AVCaptureDevice.authorizationStatus(for:.audio) }
                    }
                } else { m.send("access",["key":name]) }
            }
        }
    }
}

struct Welcome: View {
    @EnvironmentObject var m:Studio
    var body:some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            VStack(spacing:18) {
                Image(nsImage:brandIcon(size:180)).resizable().frame(width:78,height:78).shadow(color:.blue.opacity(0.18),radius:12,y:6)
                Text(m.t("Welcome to WhisperFlow","歡迎使用 WhisperFlow")).font(.system(size:25,weight:.bold))
                AccessRows()
                Button {
                    m.set("onboarded",true)
                    withAnimation(m.motion) { m.showWelcome = false }
                } label: { ActionLabel(text:m.t("Open Studio","進入錄音室"),icon:"arrow.right") }.buttonStyle(Press())
            }.frame(width:465).padding(32).glass(RoundedRectangle(cornerRadius:33))
                .shadow(color:.black.opacity(0.1),radius:32,y:10)
        }
    }
}
