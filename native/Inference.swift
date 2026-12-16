import SwiftUI

struct PhaseLabel: View {
    @EnvironmentObject var m: Studio
    var body: some View {
        if m.activity.processing {
            TimelineView(.periodic(from:m.phaseStarted, by:1)) { ctx in
                let seconds = max(0, Int(ctx.date.timeIntervalSince(m.phaseStarted)))
                Text(m.phaseLabel + (seconds < 2 ? "" : "  \(seconds)s"))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }
        } else { Text(m.phaseLabel) }
    }
}

struct HintInfo: Decodable {
    let sample: String
    let recorded: Double
}

struct HintResult: Decodable {
    let id, status: String
    let before, after: String?
    let terms: [String]?
}

struct HintComparison: View {
    @EnvironmentObject private var m: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var expanded = false

    private var ready: Bool {
        m.hintRequest == nil && !m.activity.busy && !m.activity.recording
            && m.hintInfo?.sample.isEmpty == false && !m.prefs.words.isEmpty
            && m.prefs.speech_hints != "off" && m.prefs.asr_engine == "qwen3"
    }

    var body: some View {
        let t = m.t
        VStack(alignment:.leading,spacing:17) {
            Label(t("Compare Qwen hints","比較 Qwen 提示效果"),systemImage:"waveform")
                .font(m.theme.heading(23,m.zh))
            Text(t("Compare sends your last recording to your speech server twice at temperature 0. You’ll see raw transcripts only. Nothing is pasted or saved to History.",
                   "撳「比較」會將最近一次錄音傳去你設定嘅語音伺服器兩次，兩次溫度都係 0。只顯示原始轉錄，唔會貼上或寫入歷史記錄。"))
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let info = m.hintInfo, !info.sample.isEmpty {
                HStack {
                    Label(t("Last recording","最近錄音"),systemImage:"clock")
                    Spacer()
                    Text(Date(timeIntervalSince1970:info.recorded),format:.dateTime.year().month().day().hour().minute().second())
                        .monospacedDigit()
                }
            }
            Divider()
            if let result = m.hintResult, result.status == "ok" {
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        sample(t("Without hints","無提示"),result.before)
                        sample(t("With hints","有提示"),result.after)
                        if result.before == result.after {
                            Text(t("Both runs produced the same text for this recording.","兩次辨識呢段錄音嘅結果相同。"))
                                .foregroundStyle(.secondary)
                        }
                        if let terms = result.terms {
                            DisclosureGroup(t("Hints sent · \(terms.count)","已傳送嘅提示詞 · \(terms.count)"),isExpanded:$expanded) {
                                Text(terms.joined(separator:" · ")).textSelection(.enabled)
                                    .frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)
                            }
                        }
                    }.padding(.trailing,10)
                }
            } else {
                VStack(spacing:12) {
                    if m.hintRequest != nil { ProgressView().controlSize(.small) }
                    else { Image(systemName:"waveform.path").font(.title).foregroundStyle(m.theme.accent) }
                    Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            Divider()
            HStack {
                Button(t("Refresh recording","更新錄音資料")) { refresh() }.disabled(m.hintRequest != nil)
                Spacer()
                Button(t("Close","關閉")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("Compare","比較")) {
                    guard ready, let info = m.hintInfo else { return }
                    let id = UUID().uuidString
                    m.hintRequest = id
                    m.hintResult = nil
                    expanded = false
                    m.send("compareHints",["id":id,"sample":info.sample])
                }.keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }.padding(26).frame(width:558,height:488)
            .onAppear { refresh() }
            .onDisappear { m.hintRequest = nil; m.hintResult = nil; m.hintInfo = nil }
    }
    private func refresh() {
        m.hintResult = nil
        m.hintInfo = nil
        m.send("hintInfo")
    }
    private func sample(_ title:String,_ text:String?) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.headline).foregroundStyle(m.theme.accent)
            Text(text.flatMap { $0.isEmpty ? nil : $0 } ?? m.t("No speech detected","未辨識到說話"))
                .font(.body).lineSpacing(3).textSelection(.enabled)
                .frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private var message: String {
        let t = m.t
        if m.hintRequest != nil { return t("Comparing the same audio…","用同一段錄音比較中…") }
        if m.prefs.speech_hints == "off" { return t("Turn on Qwen hints first.","請先啟用 Qwen 提示。") }
        if m.prefs.words.isEmpty || m.hintResult?.status == "empty" {
            return t("Add a short name or term to try.","請先加入簡短嘅人名或術語。")
        }
        if m.hintInfo?.sample.isEmpty == true { return t("Record a phrase in Studio first.","請先喺錄音室錄低一句說話。") }
        switch m.hintResult?.status {
        case "changed": return t("The recording changed. Check the time before comparing.","錄音已變更，請核對時間再比較。")
        case "busy": return t("Another task is running. Try again shortly.","仲有工作進行中，請稍後再試。")
        case "offline": return t("Can’t reach Qwen. Check the speech server.","未能取得 Qwen 結果，請檢查語音伺服器。")
        default: return t("Compare the same audio with and without your vocabulary.","比較同一段錄音有提示同冇提示嘅分別。")
        }
    }
}

struct Performance: Decodable {
    let count, failed, fallback: Int
    let stages: [String:[Int]]
}

struct PerformanceView: View {
    @EnvironmentObject var m: Studio
    @Binding var expanded: Bool
    var body: some View {
        let t = m.t
        VStack(alignment:.leading,spacing:14) {
            OptionsHeader(title:t("Processing times","處理時間"),expanded:$expanded)
            if expanded {
                if let stats = m.performance, stats.count > 0 {
                    Grid(alignment:.trailing,horizontalSpacing:36,verticalSpacing:9) {
                        GridRow {
                            Text(t("Stage","步驟")).gridColumnAlignment(.leading)
                            Text("P50")
                            Text("P95")
                        }.foregroundStyle(.secondary)
                        row("asr",t("Recognition","語音辨識"),stats)
                        row("ai",t("Language model","語言模型"),stats)
                        row("delivery",t("Delivery","輸入文字"),stats)
                        row("total",t("Total","總耗時"),stats).bold()
                    }.monospacedDigit()
                    Text(t("Last \(stats.count) runs · \(stats.fallback) local fallbacks · \(stats.failed) errors",
                           "最近 \(stats.count) 次 · 轉用本機 \(stats.fallback) 次 · 錯誤 \(stats.failed) 次"))
                } else {
                    Text(t("Your first recording will appear here.","完成錄音後就會見到統計。"))
                }
                Text(t("Last 100 runs this session, excluding time spent answering questions. P50 is the median. 95% finish within P95.",
                       "只計今次開啟後最近 100 次，扣除等候你回答嘅時間。P50 係中位數，95% 嘅處理時間都喺 P95 以內。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(18).well()
    }
    @ViewBuilder private func row(_ key:String,_ title:String,_ stats:Performance) -> some View {
        if let times = stats.stages[key], times.count == 2 {
            GridRow {
                Text(title)
                Text(duration(times[0]))
                Text(duration(times[1]))
            }
        }
    }
    private func duration(_ ms:Int) -> String {
        ms < 1000 ? "\(ms) ms" : String(format:"%.2f s",Double(ms)/1000)
    }
}
