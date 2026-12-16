import SwiftUI

extension Studio {
    func presetLabel(_ key:String) -> String {
        switch key {
        case "fast": return t("Fast","快速")
        case "balanced": return t("Balanced","平衡")
        case "quality": return t("Quality","高質素")
        case "custom": return t("Custom","自訂")
        default: return t("Auto","自動")
        }
    }
}

struct ModelDraft: Identifiable, Decodable {
    let kind, credential: String
    let values, defaults: [String:String]
    var id:String { kind }
}

struct ModelReply: Decodable, Equatable {
    let id, status:String
    let models:[String]
}

struct ModelEditor:View {
    @EnvironmentObject var m:Studio
    let draft:ModelDraft
    @State private var fields:[String:String]
    @State private var keyAction = "keep"
    @State private var token = ""
    @State private var advanced = false
    @State private var checking = false
    @State private var saving = false
    @State private var request = ""
    @State private var status = ""
    @State private var models = [String]()
    @State private var reset = false

    init(draft:ModelDraft) {
        self.draft = draft
        _fields = State(initialValue:draft.values)
    }
    private var speech:Bool { draft.kind == "asr" }
    private var redirected:Bool {
        var url = (fields["url"] ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        while url.hasSuffix("/") { url.removeLast() }
        return url != draft.values["url"]
    }
    private var canSave:Bool {
        !saving && !checking && !m.activity.busy && !m.activity.recording &&
        !(fields["model"] ?? "").trimmingCharacters(in:.whitespaces).isEmpty &&
        !(redirected && draft.credential != "empty" && keyAction == "keep") &&
        !(keyAction == "replace" && token.isEmpty)
    }
    var body:some View {
        let t = m.t
        VStack(spacing:0) {
            HStack(spacing:14) {
                Image(systemName:speech ? "waveform" : "sparkles").font(.system(size:22,weight:.medium))
                    .foregroundStyle(.white).frame(width:44,height:44)
                    .background(m.theme.accent.gradient,in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:3) {
                    Text(speech ? t("Speech model","語音辨識模型") : t("Language model","語言模型"))
                        .font(.system(size:20,weight:.bold))
                    Text(speech ? t("Private audio transcription server","私人語音轉寫伺服器") :
                            t("Private vLLM server for cleanup, translation and writing","AI 清理、翻譯同生成用嘅私人 vLLM 伺服器"))
                        .foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
            }.padding(.horizontal,26).padding(.vertical,20)
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment:.leading,spacing:15) {
                        VStack(alignment:.leading,spacing:5) {
                            Text(t("Server URL","伺服器網址")).fontWeight(.medium)
                            TextField("http://127.0.0.1:18804/v1",text:binding("url")).textContentType(.URL)
                                .disabled(draft.credential == "environment")
                            Text(t("Use a trusted private base URL including /v1.","請輸入可信任嘅私人伺服器網址，連同 /v1。"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        credentials.id("credentials")
                        VStack(alignment:.leading,spacing:6) {
                            Text(t("Model ID","模型 ID")).fontWeight(.medium)
                            HStack {
                                TextField(t("Enter a custom model ID","輸入自訂模型 ID"),text:binding("model"))
                                    .font(.system(size:13,design:.monospaced))
                                if !models.isEmpty {
                                    Menu(t("Choose · \(models.count)","選擇 · \(models.count)")) {
                                        ForEach(models,id:\.self) { model in
                                            Button(model) { fields["model"] = model }
                                        }
                                    }.fixedSize()
                                }
                            }
                        }
                        HStack(spacing:12) {
                            Button { submit(check:true) } label: {
                                Label(t("Find models","測試並讀取模型"),systemImage:"arrow.clockwise")
                            }.disabled(checking || saving).controlSize(.regular)
                            if checking { ProgressView().controlSize(.small) }
                            Text(probeText).font(.callout).foregroundStyle(statusColor)
                                .fixedSize(horizontal:false,vertical:true)
                            Spacer(minLength:0)
                        }
                        Divider()
                        OptionsHeader(title:t("Advanced","進階設定"),expanded:$advanced).id("advanced")
                        if advanced {
                            VStack(spacing:10) {
                                if speech {
                                    number("temperature",t("Recognition temperature","語音辨識溫度"),"0–1")
                                    number("fallback_threshold",t("Failures before switching to local","連續失敗後轉用本機"),t("attempts","次"))
                                    number("fallback_cooldown",t("Retry remote after","再次嘗試遠端辨識"),t("seconds","秒"))
                                } else {
                                    sampling
                                    number("max_tokens",t("Output ceiling","輸出上限"),"tokens")
                                    HStack {
                                        Text(t("Reasoning effort","推理設定"))
                                        Spacer()
                                        Picker("",selection:binding("reasoning_effort")) {
                                            Text(t("Off (none)","停用（none）")).tag("none")
                                            Text(t("Omit parameter","略過參數")).tag("")
                                        }.labelsHidden().frame(width:177)
                                    }
                                }
                                number("connect_timeout",t("Connection timeout","連線逾時"),t("seconds","秒"))
                                if !speech { number("ttft_timeout",t("Read timeout","讀取逾時"),t("seconds","秒")) }
                                number("total_timeout",speech ? t("Read timeout","讀取逾時") : t("Request timeout","請求逾時"),t("seconds","秒"))
                            }.controlSize(.regular)
                        }
                    }.textFieldStyle(.roundedBorder).controlSize(.large).padding(26)
                }.disabled(saving)
                    .onChange(of:advanced) { _,show in
                        guard show else { return }
                        DispatchQueue.main.asyncAfter(deadline:.now() + (m.reduced ? 0.01 : 0.24)) {
                            withAnimation(m.motion) { scroll.scrollTo("advanced",anchor:.top) }
                        }
                    }
                    .onChange(of:status) { _,error in
                        if !error.isEmpty && error != "saved" {
                            withAnimation(m.motion) {
                                scroll.scrollTo(advancedKeys.contains(error) ? error : "credentials",anchor:.center)
                            }
                        }
                    }
            }
            Divider()
            HStack {
                Button(t("Restore defaults","還原預設值")) { reset = true }.disabled(saving)
                Spacer()
                if advancedKeys.contains(status) {
                    Text(probeText).font(.callout).foregroundStyle(.orange)
                }
                Button(t("Cancel","取消")) { m.editor = nil }.keyboardShortcut(.cancelAction).disabled(saving)
                Button(t("Save","儲存")) { submit(check:false) }.keyboardShortcut(.defaultAction).disabled(!canSave)
            }.padding(.horizontal,26).padding(.vertical,16)
        }.frame(width:568,height:534)
            .interactiveDismissDisabled()
            .alert(t("Restore default model settings?","還原預設模型設定？"),isPresented:$reset) {
                Button(t("Restore","還原")) {
                    fields = draft.defaults
                    if draft.credential == "environment" { fields["url"] = draft.values["url"] }
                    keyAction = redirected && draft.credential == "stored" ? "remove" : "keep"
                    token = ""
                }
                Button(t("Cancel","取消"),role:.cancel) {}
            } message: {
                Text(t("Review your changes before saving. Keys stay with their original server.",
                       "儲存前可以再檢查修改。金鑰只會用喺原本嘅伺服器。"))
            }
            .onChange(of:fields) { old,new in
                invalidate(clearCatalog:old["url"] != new["url"])
                if old["model"] != new["model"] && models.contains(new["model"] ?? "") { status = "online" }
            }
            .onChange(of:keyAction) { _,choice in
                if choice != "replace" { token = "" }
                invalidate()
            }
            .onChange(of:token) { _,_ in invalidate() }
            .onChange(of:m.modelReply) { _,reply in
                guard let reply, reply.id == request else { return }
                checking = false
                saving = false
                status = reply.status
                models = reply.models
                if status == "saved" {
                    token = ""
                    m.editor = nil
                    m.toast(t("Model settings saved","已儲存模型設定"))
                } else if advancedKeys.contains(status) {
                    withAnimation(m.motion) { advanced = true }
                }
            }
    }
    @ViewBuilder private var credentials:some View {
        let t = m.t
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(t("API key","API 金鑰")).fontWeight(.medium)
                Spacer()
                if draft.credential == "environment" {
                    Label(t("Managed by environment","由環境變數管理"),systemImage:"lock.fill")
                        .foregroundStyle(.secondary)
                } else if draft.credential == "stored" {
                    Picker("",selection:$keyAction) {
                        Text(t("Keep current","保留現有金鑰")).tag("keep")
                        Text(t("Replace","更換")).tag("replace")
                        Text(t("Remove","移除")).tag("remove")
                    }.labelsHidden().pickerStyle(.segmented).fixedSize().controlSize(.regular)
                }
            }
            if keyAction == "replace" || draft.credential == "empty" {
                SecureField(t("Enter a key if required","如有需要，輸入金鑰"),text:$token)
            } else if draft.credential == "stored" {
                if redirected && keyAction == "keep" {
                    Text(t("New server. Replace or remove the previous key.","已更換伺服器，請更換或移除舊金鑰。"))
                        .foregroundStyle(.orange).font(.callout)
                } else {
                    Text(keyAction == "remove" ? t("The saved key will be removed on save.","儲存後會移除金鑰。") :
                            t("A key is saved on this Mac.","金鑰已儲存喺呢部 Mac。")).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func binding(_ key:String) -> Binding<String> {
        Binding(get:{fields[key] ?? ""},set:{fields[key] = $0})
    }
    private var sampling:some View {
        let t = m.t
        let preset = fields["preset"] ?? "auto"
        let budget = ["fast":"1,024","balanced":"2,048","quality":"4,096"][preset]
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(t("Generation preset","生成模式"))
                Spacer()
                Picker(t("Generation preset","生成模式"),selection:binding("preset")) {
                    ForEach(["auto","fast","balanced","quality","custom"],id:\.self) { key in
                        Text(m.presetLabel(key)).tag(key)
                    }
                }.labelsHidden().frame(width:177).id("preset")
            }
            if preset == "custom" {
                number("temperature",t("Temperature","生成溫度"),"0–2")
                number("top_p","Top P","0.01–1")
                number("top_k",t("Top K · 0 omits this option","Top K · 0 代表略過此參數"),"0–64")
                Text(t("Verbatim cleanup and question planning always use temperature 0.",
                       "原文清理同規劃補充問題會固定用溫度 0。"))
            } else if let budget {
                Text(t("Writing gets up to \(budget) tokens. Long transcripts can use more, within your ceiling.",
                       "生成內容最多用 \(budget) tokens。長篇聽寫可以用多啲，最高去到你設定嘅上限。"))
            } else {
                Text(t("Adjusts sampling and length to the task. Writing and translation get more room than short edits.",
                       "按任務調節採樣同長度。生成同翻譯會比短句清理預留更多輸出空間。"))
            }
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
    }
    private func number(_ key:String,_ title:String,_ unit:String) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title,text:binding(key)).labelsHidden().multilineTextAlignment(.trailing)
                .frame(width:96).foregroundStyle(status == key ? Color.red : .primary)
            Text(unit).font(.callout).foregroundStyle(.secondary).frame(width:58,alignment:.leading)
        }.id(key)
    }
    private func invalidate(clearCatalog:Bool = true) {
        checking = false
        request = ""
        status = ""
        if clearCatalog { models.removeAll() }
    }
    private func submit(check:Bool) {
        var input = fields
        input["keyAction"] = !token.isEmpty ? "replace" : keyAction
        if input["keyAction"] == "replace" { input["token"] = token }
        request = UUID().uuidString
        checking = check
        saving = !check
        status = ""
        m.send(check ? "probeModel" : "saveModel",["key":draft.kind,"fields":input,"id":request])
    }
    private var advancedKeys:[String] {
        ["fallback_threshold","fallback_cooldown","connect_timeout","total_timeout","ttft_timeout","max_tokens",
         "reasoning_effort","preset","temperature","top_p","top_k"]
    }
    private var statusColor:Color {
        status.isEmpty ? .secondary : status == "online" ? .green : .orange
    }
    private var probeText:String {
        let t = m.t
        if m.activity.busy || m.activity.recording { return t("Finish the current task to save.","完成目前工作後可以儲存。") }
        if checking { return t("Checking server…","檢查伺服器中…") }
        switch status {
        case "": return t("Reads the model list without sending speech.","只讀取模型清單，唔會傳送語音或文字。")
        case "online": return t("Connected. \(models.count) models available.","已連線，有 \(models.count) 個可用模型。")
        case "missing": return t("Connected. Pick a listed ID or check the custom ID.","已連線。請核對自訂 ID，或從清單揀選模型。")
        case "unauthorized": return t("Access denied. Check your key.","未獲授權，請檢查金鑰。")
        case "catalog": return t("No model list. You can still enter an ID.","未能讀取清單，可以手動輸入 ID。")
        case "url": return t("Use an HTTP(S) URL without credentials or query.","請使用 HTTP(S) 網址，唔好包含帳密或查詢參數。")
        case "model": return t("Enter a valid model ID.","請輸入有效嘅模型 ID。")
        case "token", "keyChanged", "environment": return t("Check the API key and server address.","請檢查 API 金鑰同伺服器網址。")
        case "storage": return t("Couldn’t save to disk.","未能寫入設定檔。")
        case "busy": return t("Please save again once idle.","請稍後再儲存。")
        case "timeout": return t("Timed out. Check the network or SSH tunnel.","連線逾時，請檢查網絡或 SSH 通道。")
        case "max_tokens", "fallback_threshold": return t("Use a positive whole number.","請輸入大過零嘅整數。")
        case let key where advancedKeys.contains(key): return t("Check the highlighted advanced setting.","請檢查標示嘅進階設定。")
        default: return t("Unavailable. Check the URL or tunnel.","未能連線，請檢查網址或 SSH 通道。")
        }
    }
}
