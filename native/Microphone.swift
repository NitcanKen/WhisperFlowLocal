import SwiftUI

struct MicrophonePage: View {
    @EnvironmentObject private var model: Studio
    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 676
            let margin: CGFloat = geo.size.width < 710 ? 29 : 42
            let room = geo.size.height - (compact ? 430 : 496)
            VStack(spacing:0) {
                Heading(model.page.name(model.zh)) {
                    Segments(options:[("dictate",model.t("Dictate","聽寫"),"waveform"),
                                      ("write",model.t("Write","生成"),"sparkles")],
                             selected:Binding(get:{ model.liveWriting ? "write" : "dictate" },set:{ model.writing = $0 == "write" }))
                        .disabled(model.activity.busy || model.activity.recording)
                }
                let dimension = min(340,max(180,room))
                Group {
                    switch model.theme {
                    case .ink:
                        InkLandscape { controls }.frame(height:dimension+64).padding(.horizontal,-margin)
                    case .prism:
                        VocalLens().frame(height:dimension).padding(.horizontal,-margin)
                        controls
                    case .tape:
                        TapeDeck().frame(height:dimension-18).padding(.bottom,18)
                        controls
                    }
                }.transition(.opacity)
                Spacer(minLength:compact ? 10 : 18)
                HStack(spacing:0) {
                    if !model.writing {
                        Choice(icon:"text.alignleft",label:model.t("Format","格式"),name:"profile",key:model.prefs.profile,options:model.formats)
                        Divider().frame(height:32)
                    }
                    Choice(icon:"waveform",label:model.t("Speech","辨識語言"),name:"language",key:model.prefs.language,options:model.inputs)
                    Divider().frame(height:32)
                    Choice(icon:"globe",label:model.t("Output","輸出語言"),name:"output_language",key:model.prefs.output_language,options:model.outputs)
                }.padding(.vertical,10).padding(.horizontal,9)
                    .well(21).rise(2).disabled(model.activity.busy || model.activity.recording)
                    .animation(model.motion,value:model.writing)
                Spacer(minLength:20)
                HStack {
                    Text(model.t("Recents","最近記錄")).font(model.theme.heading(17,model.zh))
                    Spacer()
                    Button { model.go(.history) } label: {
                        HStack(spacing:5) {
                            Text(model.t("View all","查看全部"))
                            Image(systemName:"chevron.right").font(.system(size:10.5,weight:.bold))
                        }.font(.system(size:13,weight:.medium)).foregroundStyle(.tint).padding(.vertical,7)
                    }.buttonStyle(Press())
                }.padding(.bottom,6)
                Group {
                    if model.library.latest.isEmpty {
                        EmptyState(icon:"waveform",title:model.t("No recordings yet","暫時未有記錄"),
                                   description:model.t("Your first transcript will appear here.","完成第一段聽寫後，文字會喺呢度顯示。"))
                    } else {
                        VStack(spacing:0) {
                            ForEach(model.library.latest.prefix(compact ? 2 : 3)) { entry in
                                EntryRow(entry:entry)
                                if entry.id != model.library.latest.prefix(compact ? 2 : 3).last?.id {
                                    Divider().padding(.leading,53).opacity(0.55)
                                }
                            }
                            Spacer(minLength:0)
                        }
                    }
                }.frame(height:compact ? 107 : 160).rise(3)
                    .animation(model.motion,value:model.library.latest.first?.id)
            }.padding(.horizontal,margin).padding(.bottom,compact ? 16 : 23)
                .frame(width:geo.size.width,height:geo.size.height,alignment:.top)
        }
    }

    @ViewBuilder private var controls:some View {
        Button(action:model.record) {
            HStack(spacing:10) {
                if model.activity.recording {
                    Circle().fill(.red).frame(width:9,height:9)
                    TimerLabel(start:model.meter.started)
                    if model.reduced && model.theme != .tape {
                        TimelineView(.animation(minimumInterval:0.16,paused:!model.studioVisible)) { _ in
                            LevelMeter(value:Double(model.meter.envelope))
                        }.frame(width:90,height:11).padding(5).background(.black.opacity(0.85),in:RoundedRectangle(cornerRadius:5))
                    }
                } else { Text(model.phaseLabel).contentTransition(.interpolate) }
            }.font(model.theme.heading(model.theme == .ink ? 28 : 21,model.zh)).tracking(-0.25)
                .frame(height:model.theme == .ink ? 37 : 29)
        }.buttonStyle(Press()).disabled(model.activity.busy)
        hint.frame(height:31).padding(.top,4)
    }

    @ViewBuilder private var hint: some View {
        let a = model.activity
        if a.recording {
            HStack(spacing:12) {
                Text(model.t("Click to finish","撳一下完成錄音")).foregroundStyle(.secondary)
                Button(model.t("Discard","放棄錄音")) { model.send("discard") }.buttonStyle(.link)
            }
        } else if a.processing {
            Text(a.local ? model.t("Review the result here when it’s ready.", "完成後可以喺呢度核對文字。")
                         : model.t("Keep the destination app in front.", "請將原本輸入文字嘅 App 保持喺前台。"))
                .foregroundStyle(.secondary)
        } else if a.state == "error" || a.busy {
            Text(a.message).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).help(a.message)
        } else if ["offline","unauthorized","missing"].contains(model.connection) && (model.writing || model.prefs.output_language != "auto") {
            Button { model.go(.settings,tab:"models") } label: {
                Label(model.t("AI unavailable · Check connection", "AI 暫時未能連線 · 檢查連線"),systemImage:"exclamationmark.circle")
            }.buttonStyle(.link)
        } else {
            let keys = model.writing ? model.prefs.generate : model.prefs.ptt
            HStack(spacing:6) {
                if keys.isEmpty {
                    Text(model.t("Click the record button and say what to write.","撳錄音掣，講低你想寫嘅內容。"))
                } else {
                    Text(model.t("Hold","按住"))
                    KeyBadge(text:keys)
                    Text(model.writing ? model.t("to write in any app","喺任何 App 生成文字") : model.t("to dictate in any app","喺任何 App 直接聽寫"))
                }
            }.font(.system(size:13)).foregroundStyle(.secondary)
        }
    }
}

struct TimerLabel: View {
    var start: Date
    var body: some View {
        TimelineView(.periodic(from:start,by:1)) { ctx in
            let elapsed = max(0,Int(ctx.date.timeIntervalSince(start)))
            Text(String(format:"%02d:%02d",elapsed/60,elapsed%60)).monospacedDigit()
                .contentTransition(.numericText()).animation(.snappy,value:elapsed)
        }
    }
}

private struct Choice: View {
    let icon, label, name, key: String
    let options: [(String,String)]
    @EnvironmentObject var model: Studio
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing:12) {
                Image(systemName:icon).font(.system(size:19,weight:.medium)).foregroundStyle(model.tint)
                    .frame(width:25).symbolEffect(.bounce,value:open && !model.reduced)
                VStack(alignment:.leading, spacing:4) {
                    Text(label).font(.system(size:11.5,weight:.medium)).foregroundStyle(.secondary)
                    Text(options.first(where:{$0.0==key})?.1 ?? key)
                        .font(.system(size:14,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .contentTransition(.interpolate).animation(model.motion,value:key)
                }
                Spacer(minLength:2)
                Image(systemName:"chevron.down").font(.system(size:11,weight:.semibold))
                    .foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180 : 0)).animation(model.motion,value:open)
            }.padding(.horizontal,16).frame(maxWidth:.infinity).frame(height:55).hoverPlate(13)
        }.buttonStyle(Press(down:0.96))
            .popover(isPresented:$open,arrowEdge:.bottom) {
                VStack(alignment:.leading,spacing:3) {
                    ForEach(options,id:\.0) { opt in
                        Button {
                            model.set(name,opt.0)
                            open = false
                        } label: {
                            HStack {
                                Text(opt.1)
                                Spacer()
                                if key == opt.0 { Image(systemName:"checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
                            }.padding(.horizontal,12).frame(height:33).hoverPlate(9)
                        }.buttonStyle(Press())
                    }
                }.padding(7).frame(width:202)
            }
    }
}

private struct VocalLens: View {
    @EnvironmentObject private var model: Studio
    @State private var hover = false
    @State private var pointer = CGPoint.zero
    @State private var pulse = false
    @State private var breathing = false
    private var active: Bool { model.activity.recording }
    var body: some View {
        GeometryReader { g in
            let size = min(g.size.height * 0.82,216)
            let color = active ? Color.red : model.tint
            ZStack {
                Ribbon().allowsHitTesting(false)
                Circle().fill(color.opacity(0.21)).blur(radius:34).frame(width:size*1.05,height:size*0.92).offset(y:7)
                Ellipse().fill(color.opacity(0.18)).frame(width:size*0.61,height:7)
                    .blur(radius:8).offset(y:size*0.51)
                if active && !model.reduced {
                    ForEach(0..<3,id:\.self) { i in
                        Circle().stroke(color.opacity(pulse ? 0 : 0.29),lineWidth:1)
                            .frame(width:size,height:size).scaleEffect(pulse ? 1.36 : 0.95)
                            .animation(.easeOut(duration:1.8).repeatForever(autoreverses:false).delay(Double(i)*0.6),value:pulse)
                    }.onAppear { pulse = true }.onDisappear { pulse = false }
                }
                Button(action:model.record) {
                    ZStack {
                        Circle().fill(LinearGradient(colors:[.cyan,color,.violet],startPoint:.topLeading,endPoint:.bottomTrailing))
                            .scaleEffect(0.89)
                        MetalSurface(meter:model.meter,recording:active,writing:model.liveWriting,reduceMotion:model.reduced,
                                   paused:!model.studioVisible,hover:hover,pointer:pointer)
                            .allowsHitTesting(false)
                        if model.activity.busy {
                            ProgressView().controlSize(.large).colorScheme(.dark)
                        } else {
                            Image(systemName:active ? "stop.fill" : (model.liveWriting ? "sparkles" : "mic.fill"))
                                .font(.system(size:size*0.285, weight:.medium)).foregroundStyle(.white)
                                .shadow(color:.indigo.opacity(0.42),radius:9,y:3)
                                .offset(x:model.reduced ? 0 : pointer.x*6,y:model.reduced ? 0 : pointer.y*6)
                                .animation(.spring(response:0.35,dampingFraction:0.73),value:pointer)
                                .contentTransition(.symbolEffect(.replace))
                                .symbolEffect(.bounce,value:hover && !model.reduced)
                        }
                    }.frame(width:size,height:size)
                        .contentShape(Circle())
                }.buttonStyle(Press(down:0.89))
                    .allowsHitTesting(!model.activity.busy)
                    .scaleEffect(model.reduced ? 1 : (hover ? 1.055 : 1))
                    .animation(model.motion,value:hover)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let pos):
                            hover = true
                            pointer = CGPoint(x:pos.x/size*2-1,y:pos.y/size*2-1)
                        case .ended: hover = false; pointer = .zero
                        }
                    }
                    .offset(y:breathing && !model.reduced ? -3 : 0)
                    .animation(model.reduced ? nil : .easeInOut(duration:2.4).repeatForever(autoreverses:true),value:breathing)
                    .accessibilityLabel(active ? model.t("Finish recording","完成錄音") : model.phaseLabel)
            }.frame(width:g.size.width,height:g.size.height).onAppear { breathing = true }
                .animation(model.motion,value:active).animation(model.motion,value:model.liveWriting)
        }
    }
}
