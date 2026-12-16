import SwiftUI

struct EmptyState: View {
    let icon, title, description: String
    var body: some View {
        HStack(spacing:16) {
            Image(systemName:icon).font(.system(size:24,weight:.medium))
                .frame(width:52,height:52).foregroundStyle(.tint)
                .background(Color.flow.opacity(0.09),in:Circle())
            VStack(alignment:.leading,spacing:5) {
                Text(title).font(.system(size:15,weight:.semibold))
                Text(description).foregroundStyle(.secondary).font(.system(size:13))
            }
        }.padding(16).frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(.primary.opacity(0.027),in:RoundedRectangle(cornerRadius:20,style:.continuous))
    }
}

struct EntryRow: View {
    @EnvironmentObject var model: Studio
    let entry: Entry
    var marked:Bool? = nil
    var select:(()->Void)? = nil
    @State private var copied = false
    private var tint:Color {
        if model.theme == .prism { return entry.tint }
        if entry.generated { return model.theme.writing }
        return entry.profile == "Structured" ? .secondary : model.theme.accent
    }
    var body: some View {
        HStack(spacing:5) {
            Button {
                if let select, marked != nil || !Selection<Int>.modifiers.intersection([.command,.shift]).isEmpty {
                    select()
                } else {
                    withAnimation(model.motion) { model.detail = entry }
                }
            } label: {
                HStack(spacing:13) {
                    if let marked { CheckCircle(chosen:marked) }
                    Image(systemName:entry.symbol).font(.system(size:15,weight:.medium))
                        .foregroundStyle(tint).frame(width:33,height:33)
                        .background(tint.opacity(0.096),in:RoundedRectangle(cornerRadius:min(10,model.theme.radius)))
                    Text(entry.formatted.replacingOccurrences(of:"\n",with:" "))
                        .lineLimit(1).font(.system(size:14)).truncationMode(.tail)
                        .frame(maxWidth:.infinity,alignment:.leading)
                    Text(entry.date,format:.dateTime.hour().minute()).monospacedDigit()
                        .font(.system(size:12)).foregroundStyle(.secondary).fixedSize()
                }.frame(height:52).contentShape(Rectangle())
            }.buttonStyle(Press(down:0.985))
                .accessibilityAddTraits(marked == true ? .isSelected : [])
                .help(marked == nil ? model.t("View transcript","查看內容") : model.t("Select transcript","選取記錄"))
            if marked == nil {
                SymbolButton(copied ? "checkmark" : "doc.on.doc",model.t("Copy","複製"),tint:copied ? .green : .secondary) {
                model.copy(entry.formatted)
                withAnimation(model.motion) { copied = true }
                DispatchQueue.main.asyncAfter(deadline:.now() + 1.25) { withAnimation { copied = false } }
                }
            }
        }.padding(.horizontal,8)
            .background(marked == true ? model.theme.accent.opacity(0.095) : .clear,
                        in:RoundedRectangle(cornerRadius:model.theme.radius))
            .hoverPlate()
    }
}

private struct SearchBar: View {
    @EnvironmentObject var model:Studio
    let prompt: String
    @Binding var text: String
    let selecting:Bool
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing:9) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt,text:$text).textFieldStyle(.plain).focused($focused)
                .onSubmit { focused = false }
                .onChange(of:selecting) { _,active in
                    if active { focused = false }
                }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName:"xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(model.t("Clear","清除"))
            }
        }.padding(.horizontal,14).frame(height:39).background(.primary.opacity(0.045),in:Capsule())
            .overlay(Capsule().strokeBorder(model.theme.accent.opacity(focused ? 0.65 : 0),lineWidth:1.5))
            .animation(.snappy,value:focused)
            .background(Button("") { focused = true }.keyboardShortcut("f").hidden())
    }
}

struct HistoryPage: View {
    @EnvironmentObject var model: Studio
    @State private var confirm = false
    @State private var selection = Selection<Int>()
    private var ready:Bool { model.library.query == model.search }
    private var groups: [(Date,[Entry])] {
        let calendar = Calendar.current
        return Dictionary(grouping:model.library.rows) { calendar.startOfDay(for:$0.date) }
            .sorted { $0.key > $1.key }
    }
    var body: some View {
        VStack(spacing:0) {
            Heading(Page.history.name(model.zh)) {
                HStack(spacing:12) {
                    SelectionButton(selection:$selection)
                        .disabled((!ready || model.library.matching.isEmpty) && !selection.active)
                    if !selection.active && model.search.isEmpty {
                        SymbolButton("trash",model.t("Clear history","清除歷史記錄")) { confirm = true }
                            .disabled(model.library.count == 0)
                    }
                }
            }
            SearchBar(prompt:model.t("Search transcripts, requests and apps","搜尋轉寫、要求或 App"),
                      text:$model.search,selecting:selection.active)
                .padding(.vertical,10)
            SelectionBar(selection:$selection,order:ready ? model.library.matching : [],copy:{
                model.send("copyMany",["ids":Array(selection.ids)])
            },remove:{
                model.send("deleteMany",["ids":Array(selection.ids)])
            })
            if !ready {
                Spacer()
                ProgressView().controlSize(.small)
                Spacer()
            } else if groups.isEmpty {
                EmptyState(icon:"clock.arrow.circlepath",title:model.t("No entries","未有記錄"),
                           description:model.search.isEmpty ? model.t("Recordings will appear here.","聽寫同生成嘅內容會喺呢度顯示。") : model.t("Try another search.","試下另一個關鍵字。"))
                    .padding(.vertical,26)
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(groups,id:\.0) { group in
                            Text(group.0,format:.dateTime.year().month(.wide).day().weekday(.wide))
                                .font(.system(size:13,weight:.semibold)).foregroundStyle(.secondary)
                                .padding(.top,20).padding(.bottom,9).padding(.leading,8)
                            ForEach(group.1) { row in
                                EntryRow(entry:row,marked:selection.active ? selection.ids.contains(row.id) : nil) {
                                    withAnimation(model.motion) { selection.toggle(row.id,in:model.library.matching) }
                                }.rise(2)
                                Divider().padding(.leading,54).opacity(0.53)
                            }
                        }
                        if model.library.more {
                            Button(model.t("Load more","載入更多")) { model.send("more") }
                                .buttonStyle(.link).frame(maxWidth:.infinity).padding()
                        }
                    }.padding(.bottom,26)
                }.scrollIndicators(.automatic).id(model.search)
            }
        }.padding(.horizontal,40)
            .onChange(of:model.search) { _,_ in selection.reset() }
            .alert(model.t("Clear all history?","清除所有歷史記錄？"),isPresented:$confirm) {
                Button(model.t("Clear all","全部清除"),role:.destructive) { model.send("clear") }
                Button(model.t("Cancel","取消"),role:.cancel) {}
            } message: {
                Text(model.t("All saved transcripts will be deleted permanently. This does not remove the log or last audio file.",
                             "所有文字記錄將會永久刪除。日誌同最近一次錄音檔會保留。"))
            }
    }
}

struct DetailPage: View {
    @EnvironmentObject var model: Studio
    @Environment(\.colorScheme) var scheme
    let entry: Entry
    @State private var raw = "final"
    @State private var confirm = false
    private var text:String { raw == "raw" ? entry.raw : entry.formatted }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:13) {
                SymbolButton("chevron.left",model.t("Back","返回")) { withAnimation(model.motion) { model.detail = nil } }
                Text(entry.generated ? model.t("Writing","生成內容") : model.t("Transcript","聽寫內容"))
                    .font(model.theme.heading(24,model.zh))
                Spacer()
                SymbolButton("trash",model.t("Delete","刪除")) { confirm = true }
            }.padding(.top,42)
            HStack(spacing:8) {
                Image(systemName:entry.symbol).foregroundStyle(entry.generated ? model.theme.writing : model.theme.accent)
                Text(entry.app).lineLimit(1)
                if let engine = entry.engine, !engine.isEmpty {
                    Text(engine == "qwen3" ? "Qwen3-ASR" : "SenseVoice")
                        .font(.caption.weight(.medium)).fixedSize()
                        .padding(.horizontal,8).padding(.vertical,3).background(.quaternary,in:Capsule())
                }
                Text("·")
                Text(entry.date,format:.dateTime.year().month().day().hour().minute())
                Spacer()
                Segments(options:[("final",model.t("Result","結果"),""),("raw",entry.generated ? model.t("Request","要求") : model.t("Original","原文"),"")],
                         selected:$raw)
            }.foregroundStyle(.secondary).padding(.vertical,24)
            ScrollView {
                Text(text).font(.system(size:18,design:model.theme == .prism ? .default : model.theme.typeface)).lineSpacing(7).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.topLeading).padding(24)
                    .id(raw).transition(.opacity)
            }.frame(maxWidth:.infinity,maxHeight:.infinity).well()
            HStack {
                Text(model.t("\(text.count) characters","\(text.count) 字元")).foregroundStyle(.secondary)
                Spacer()
                if !model.target.isEmpty && model.prefs.accessibility && !model.prefs.copy_only {
                    Button { model.handoff?(text) } label: {
                        ActionLabel(text:model.t("Insert in \(model.target)","插入到 \(model.target)"),icon:"arrow.up.forward.app",primary:false)
                            .lineLimit(1)
                    }.buttonStyle(Press()).disabled(model.activity.busy || model.activity.recording)
                }
                Button { model.copy(text) } label: { ActionLabel(text:model.t("Copy","複製"),icon:"doc.on.doc") }
                    .buttonStyle(Press()).keyboardShortcut("c",modifiers:[.command,.shift])
            }.padding(.vertical,27)
        }.padding(.horizontal,40).background(model.theme.background(scheme == .dark))
            .alert(model.t("Delete this entry?","刪除呢條記錄？"),isPresented:$confirm) {
                Button(model.t("Delete","刪除"),role:.destructive) {
                    model.send("deleteMany",["ids":[entry.id]])
                    withAnimation(model.motion) { model.detail = nil }
                }
                Button(model.t("Cancel","取消"),role:.cancel) {}
            }
    }
}

struct WordsPage: View {
    @EnvironmentObject var model: Studio
    @State private var source = ""
    @State private var replacement = ""
    @State private var query = ""
    @State private var removing: Word?
    @State private var editing: Word?
    @State private var comparing = false
    @State private var selection = Selection<String>()
    @FocusState private var focus: Bool
    private var words:[Word] {
        model.prefs.words.filter {
            query.isEmpty || $0.source.localizedCaseInsensitiveContains(query) || $0.replacement.localizedCaseInsensitiveContains(query)
        }
    }
    private var selected:[Word] { words.filter { selection.ids.contains($0.id) } }
    private func payload(_ word:Word) -> [String:String] { ["source":word.source,"replacement":word.replacement] }
    var body: some View {
        let t = model.t
        let filtered = words
        let ids = filtered.map(\.id)
        VStack(alignment:.leading,spacing:0) {
            Heading(Page.words.name(model.zh)) {
                HStack(spacing:12) {
                    SearchBar(prompt:t("Find a term","搜尋詞彙"),text:$query,selecting:selection.active).frame(width:190)
                    SelectionButton(selection:$selection).disabled(filtered.isEmpty && !selection.active)
                }
            }
            if !selection.active { form }
            HStack(spacing:14) {
                Text(t("Saved terms · \(filtered.count)","已儲存詞彙 · \(filtered.count)"))
                    .font(model.theme.heading(15,model.zh))
                Spacer()
                if !selection.active {
                    if model.prefs.asr_engine == "qwen3" {
                        Picker(t("Qwen hints","Qwen 提示"),selection:Binding(
                            get:{model.prefs.speech_hints},set:{model.set("speech_hints",$0)})) {
                            Text(t("Smart · 24","智能 · 24")).tag("smart")
                            Text(t("Extended · 100","擴展 · 100")).tag("all")
                            Text(t("Off","關閉")).tag("off")
                        }.fixedSize().help(t("Maximum terms per request","每次辨識嘅提示詞上限"))
                        Button { comparing = true } label: {
                            Label(t("Compare","比較提示"),systemImage:"waveform")
                        }.disabled(model.activity.busy || model.activity.recording)
                    } else {
                        Button(t("SenseVoice · After recognition","SenseVoice · 辨識後修正")) {
                            model.go(.settings,tab:"models")
                        }.buttonStyle(.link)
                    }
                }
            }.padding(.top,selection.active ? 10 : 24).padding(.bottom,10)
            SelectionBar(selection:$selection,order:ids,copy:{
                model.copy(selected.map { $0.replacement.isEmpty ? $0.source : $0.source + " → " + $0.replacement }
                    .joined(separator:"\n"))
            },remove:{
                model.send("removeWords",["words":selected.map(payload)])
            })
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(filtered) { term in
                        wordRow(term,ids)
                        Divider().padding(.leading,52).opacity(0.5)
                    }
                    if filtered.isEmpty {
                        EmptyState(icon:"text.book.closed",title:t("No terms","未有詞彙"),
                                   description:t("Add a term or change your search.","新增詞彙或試下另一個關鍵字。"))
                    }
                }.padding(.bottom,20)
            }.animation(model.motion,value:filtered)
        }.padding(.horizontal,40)
            .sheet(isPresented:$comparing) { HintComparison().environmentObject(model) }
            .onChange(of:query) { _,_ in selection.reset() }
            .onChange(of:selection.active) { _,yes in if yes && editing != nil { clearForm() } }
            .alert(t("Remove this term?","移除呢個詞彙？"),isPresented:Binding(get:{removing != nil},set:{if !$0 { removing = nil }}),presenting:removing) { word in
                Button(t("Remove","移除"),role:.destructive) {
                    if editing == word { clearForm() }
                    model.send("removeWords",["words":[payload(word)]])
                }
                Button(t("Cancel","取消"),role:.cancel) {}
            } message: { Text($0.source) }
    }
    private var form:some View {
        let t = model.t
        return VStack(alignment:.leading,spacing:13) {
            HStack {
                Text(editing == nil ? t("Add a name or correct a spelling","新增專有名詞或設定替換規則") : t("Edit term","編輯詞彙"))
                    .font(.system(size:16,weight:.semibold))
                Spacer()
                if editing != nil {
                    Button(t("Cancel","取消")) { clearForm() }.buttonStyle(.link)
                }
            }
            HStack(spacing:12) {
                TextField(t("Term or original spelling","詞彙或原本寫法"),text:$source).focused($focus)
                Image(systemName:"arrow.right").foregroundStyle(.secondary)
                TextField(t("Replace with (optional)","替換成（選填）"),text:$replacement)
                Button(action:save) {
                    ActionLabel(text:editing == nil ? t("Add","新增") : t("Save","儲存"),icon:editing == nil ? "plus" : "checkmark")
                }.buttonStyle(Press()).disabled(source.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.textFieldStyle(.roundedBorder).controlSize(.large).onSubmit(save)
            Text(t("Leave the second field blank for a hint. Filling it in also creates a replacement rule.",
                   "留空第二欄可以加入提示詞。填埋第二欄就會同時設定替換規則。"))
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(21).well(19).padding(.top,14).rise(1)
    }
    private func wordRow(_ term:Word,_ ids:[String]) -> some View {
        let chosen = selection.ids.contains(term.id)
        let pair = !term.replacement.isEmpty
        return HStack(spacing:12) {
            Button {
                if selection.active || !Selection<String>.modifiers.intersection([.command,.shift]).isEmpty {
                    withAnimation(model.motion) { selection.toggle(term.id,in:ids) }
                } else { edit(term) }
            } label: {
                HStack(spacing:12) {
                    if selection.active { CheckCircle(chosen:chosen) }
                    Image(systemName:pair ? "arrow.right.arrow.left" : "character.book.closed")
                        .font(.system(size:14,weight:.medium)).foregroundStyle(pair ? model.theme.accent : Color.teal)
                        .frame(width:32,height:32).background((pair ? model.theme.accent : Color.teal).opacity(0.092),in:RoundedRectangle(cornerRadius:10))
                    Text(term.source).fontWeight(.medium)
                    if pair {
                        Image(systemName:"arrow.right").font(.caption).foregroundStyle(.secondary)
                        Text(term.replacement).fontWeight(.semibold)
                    }
                    Spacer()
                }.frame(minHeight:53).contentShape(Rectangle())
            }.buttonStyle(Press(down:0.99)).accessibilityAddTraits(chosen ? .isSelected : [])
            if !selection.active {
                SymbolButton("pencil",model.t("Edit","編輯")) { edit(term) }
                SymbolButton("trash",model.t("Remove term","移除詞彙")) { removing = term }
            }
        }.font(.system(size:14)).padding(.horizontal,8)
            .background(chosen || editing == term ? model.theme.accent.opacity(0.095) : .clear,
                        in:RoundedRectangle(cornerRadius:model.theme.radius)).hoverPlate()
            .transition(.opacity.combined(with:.move(edge:.leading)))
    }
    private func edit(_ term:Word) {
        editing = term
        source = term.source
        replacement = term.replacement
        focus = true
    }
    private func clearForm() {
        editing = nil
        source = ""
        replacement = ""
    }
    private func save() {
        let raw = source.trimmingCharacters(in:.whitespacesAndNewlines)
        let output = replacement.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        let next = Word(source:raw,replacement:output)
        if let editing {
            if model.prefs.words.contains(where:{ $0 != editing && $0.source == raw && $0.replacement.isEmpty == output.isEmpty }) {
                model.toast(model.t("This term already exists.","呢個詞彙已經存在。"),"exclamationmark.circle")
                return
            }
            model.send("editWord",["words":[payload(editing)],"new":payload(next)])
        } else {
            model.send("word",payload(next))
        }
        clearForm()
        query = ""
        focus = true
    }
}
