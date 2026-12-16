import SwiftUI

struct RecordingHUD: View {
    @EnvironmentObject private var m: Studio
    let message: String?
    let symbol: String?
    @State private var shown = false
    var body: some View {
        HStack(spacing:13) {
            if let message {
                Image(systemName:symbol ?? "info.circle.fill").font(.system(size:18))
                Text(message).lineLimit(3).font(.system(size:13,weight:.medium))
            } else if m.activity.recording {
                Image(systemName:m.liveWriting ? "sparkles" : "mic.fill").font(.system(size:17,weight:.medium))
                    .foregroundStyle(m.liveWriting ? m.theme.writing : Color.red)
                if m.theme == .tape {
                    TimelineView(.animation(minimumInterval:m.reduced ? 0.16 : 1/32)) { _ in
                        LevelMeter(value:Double(m.meter.envelope))
                    }.frame(width:134,height:14).padding(6).background(.black,in:RoundedRectangle(cornerRadius:5))
                } else {
                    LiveBars(meter:m.meter,reduced:m.reduced,writing:m.liveWriting,theme:m.theme)
                }
                TimerLabel(start:m.meter.started).font(.system(size:13,weight:.semibold,design:m.theme.typeface))
            } else {
                ProgressView().controlSize(.small)
                Text(m.phaseLabel).font(.system(size:14,weight:.medium))
            }
        }.padding(.horizontal,19).padding(.vertical,12).frame(minHeight:52)
            .glass(RoundedRectangle(cornerRadius:m.theme == .prism ? 26 : m.theme.radius,style:.continuous))
            .overlay {
                if m.theme == .ink {
                    RoundedRectangle(cornerRadius:4).inset(by:3).stroke(m.tint.opacity(0.38),lineWidth:0.7)
                }
            }
            .shadow(color:.black.opacity(0.14),radius:14,y:6)
            .scaleEffect(x:shown || m.reduced ? 1 : 0.54,y:shown || m.reduced ? 1 : 0.81)
            .opacity(shown ? 1 : 0).padding(.horizontal,22)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .animation(m.motion,value:m.activity.state)
            .onAppear { withAnimation(m.motion) { shown = true } }
    }
}

private struct LiveBars: View {
    let meter: Meter
    let reduced: Bool
    let writing: Bool
    let theme:StudioTheme
    private var colors:[Color] {
        if theme == .ink { return [.secondary,theme.writing,theme.accent] }
        return writing ? [.blue,.purple,.pink] : [.cyan,.flow,.indigo]
    }
    @State private var bars = Array(repeating:CGFloat(0),count:26)
    private let ticks = Timer.publish(every:1.0/32,on:.main,in:.common).autoconnect()
    var body:some View {
        HStack(alignment:.center,spacing:2.6) {
            ForEach(bars.indices,id:\.self) { i in
                Capsule().frame(width:2.7,height:3+23*bars[i])
            }
        }.frame(height:26)
            .foregroundStyle(LinearGradient(colors:colors,
                                            startPoint:.leading,endPoint:.trailing))
            .onReceive(ticks) { _ in
                let input = CGFloat(min(1,sqrt(max(meter.input-0.01,0))*1.7))
                withAnimation(reduced ? nil : .spring(response:0.14,dampingFraction:0.8)) {
                    bars.removeFirst()
                    bars.append(input)
                }
            }
    }
}

struct Clarification: View {
    @EnvironmentObject var model: Studio
    var body: some View {
        ZStack(alignment:.bottom) {
            if let question = model.question {
                AnswerCard(q:question).id(question.serial)
                    .transition(model.reduced ? .opacity : .scale(scale:0.82,anchor:.bottom).combined(with:.opacity))
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
            .padding(25).animation(model.motion,value:model.question?.serial)
    }
}

private struct AnswerCard: View {
    @EnvironmentObject var m: Studio
    let q: Question
    @State private var answer = ""
    @State private var shown = false
    @FocusState private var editing: Bool
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:7) {
                Image(systemName:"sparkles").foregroundStyle(m.theme.writing)
                Text(m.t("Writing","生成內容")).fontWeight(.semibold)
                Text("\(q.index) / \(q.count)").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button { send("skip") } label: {
                    HStack { Text(m.t("Write now","直接寫")).foregroundStyle(.secondary); KeyBadge(text:"esc") }
                }.buttonStyle(Press())
            }
            Text(q.question).font(.system(size:17,weight:.semibold)).lineLimit(3)
                .fixedSize(horizontal:false,vertical:true).padding(.vertical,5).help(q.question)
            ForEach(q.options.indices,id:\.self) { i in
                Button { send("opt:\(i)") } label: {
                    HStack(spacing:11) {
                        KeyBadge(text:String(i+1))
                        Text(q.options[i]).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer()
                    }.padding(.horizontal,10).frame(height:40)
                        .background(.primary.opacity(0.043),in:RoundedRectangle(cornerRadius:11)).hoverPlate(11)
                }.buttonStyle(Press(down:0.98))
                    .offset(y:shown || m.reduced ? 0 : 8).opacity(shown ? 1 : 0)
                    .animation(m.motion?.delay(Double(i)*0.043),value:shown)
                    .help(q.options[i])
            }
            HStack {
                TextField(m.t("Type your answer…","輸入其他答案…"),text:$answer)
                    .textFieldStyle(.plain).focused($editing).onSubmit(submit)
                SymbolButton("arrow.up.circle.fill",m.t("Submit","確認"),tint:.flow,action:submit)
            }.padding(.leading,14).padding(.trailing,4).frame(height:40)
                .background(.background.opacity(0.75),in:Capsule())
                .overlay(Capsule().strokeBorder(Color.flow.opacity(editing ? 0.7 : 0.1)))
        }.padding(21).glass(RoundedRectangle(cornerRadius:27,style:.continuous))
            .shadow(color:.black.opacity(0.17),radius:18,y:8)
            .onAppear { editing = false; shown = true }
    }
    private func send(_ choice:String) { m.send("answer",["serial":q.serial,"choice":choice]) }
    private func submit() {
        let text = answer.trimmingCharacters(in:.whitespacesAndNewlines)
        send(text.isEmpty ? "skip" : "other:" + text)
    }
}
