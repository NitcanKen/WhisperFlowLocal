import SwiftUI

// The reel holes rotate over the darker tape pack. The highlights are
// fixed in the room, so the polished metal stays legible while it winds.
struct Reel:View {
    var turn:Double = 0
    var body:some View {
        GeometryReader { g in
            let n = min(g.size.width,g.size.height)
            ZStack {
                Circle().fill(.black.shadow(.inner(color:.black,radius:5))).shadow(color:.black.opacity(0.72),radius:5,y:5)
                Circle().fill(Color(red:0.22,green:0.14,blue:0.105)).padding(n*0.086)
                ForEach(0..<7,id:\.self) { i in
                    Circle().stroke(.black.opacity(0.56),lineWidth:n*0.008).padding(n*(0.09+Double(i)*0.033))
                }
                AngularGradient(colors:[.white,Color(white:0.47),Color(white:0.91),Color(white:0.52),.white,
                                        Color(white:0.54),Color(white:0.87),Color(white:0.6),.white],center:.center)
                    .mask {
                        ZStack {
                            Circle()
                            ForEach(0..<3,id:\.self) { i in
                                Capsule().frame(width:n*0.41,height:n*0.225).offset(y:-n*0.288)
                                    .rotationEffect(.degrees(120*Double(i))).blendMode(.destinationOut)
                            }
                        }.compositingGroup().rotationEffect(.degrees(turn))
                    }
                Circle().strokeBorder(.white.opacity(0.66),lineWidth:n*0.014)
                Circle().strokeBorder(.black.opacity(0.31),lineWidth:n*0.006).padding(n*0.03)
                Circle().fill(Color(white:0.14).gradient).frame(width:n*0.28)
                    .overlay { Circle().stroke(.white.opacity(0.5),lineWidth:n*0.012) }
                ForEach(0..<3,id:\.self) { i in
                    Circle().fill(.black.opacity(0.65)).frame(width:n*0.034).offset(y:n*0.105)
                        .rotationEffect(.degrees(turn+Double(i)*120))
                }
                Circle().fill(Color(white:0.81).gradient).frame(width:n*0.115)
                Capsule().fill(.black.opacity(0.77)).frame(width:n*0.08,height:n*0.018).rotationEffect(.degrees(turn))
            }.frame(width:n,height:n)
        }.aspectRatio(1,contentMode:.fit).accessibilityHidden(true)
    }
}

// Integrate speed instead of changing animation duration mid-spin. The
// capstan accelerates the two tape packs together and coasts on release.
private final class Transport {
    var angle:Double = 0, speed:Double = 0
    var last = CACurrentMediaTime()
    func advance(running:Bool, reduced:Bool) -> Double {
        let now = CACurrentMediaTime()
        let dt = min(0.06,now-last)
        last = now
        if reduced { speed = 0; return angle }
        speed += ((running ? 126.0 : 0)-speed)*(1-exp(-dt*(running ? 7.5 : 4.3)))
        angle += speed*dt
        return angle
    }
}

struct LevelMeter:View {
    let value:Double
    var body:some View {
        Canvas { ctx,s in
            let step = s.width/24
            for i in 0..<24 {
                let on = Double(i) < value*24
                let color:Color = i >= 21 ? .red : i >= 16 ? .orange : .mint
                let r = CGRect(x:step*Double(i),y:0,width:step*0.65,height:s.height)
                ctx.fill(Path(roundedRect:r,cornerRadius:1),with:.color(on ? color : color.opacity(0.19)))
            }
        }.accessibilityHidden(true)
    }
}

struct TapeDeck:View {
    @EnvironmentObject var m:Studio
    @State private var drive = Transport()
    @State private var hovered = false
    @State private var coasting = false
    private var active:Bool { m.activity.recording }
    var body:some View {
        GeometryReader { geo in
            let width = geo.size.width, height = geo.size.height
            let wheel = min(height*0.70,width*0.237)
            let gap = min(width*0.29,197)
            let center = height*0.485
            let left = width/2 - gap
            let right = width/2 + gap
            let knob = min(height*0.37,89)
            ZStack {
                RoundedRectangle(cornerRadius:19).fill(LinearGradient(colors:[Color(white:0.21),Color(white:0.105)],
                                                        startPoint:.top,endPoint:.bottom))
                    .overlay(RoundedRectangle(cornerRadius:19).strokeBorder(.black.opacity(0.72)))
                    .overlay(RoundedRectangle(cornerRadius:18).inset(by:1).strokeBorder(.white.opacity(0.22)))
                    .shadow(color:.black.opacity(0.12),radius:7,y:4)
                ForEach(0..<4,id:\.self) { i in
                    ZStack {
                        Circle().fill(Color(white:0.32).gradient).shadow(color:.black,radius:1,y:1)
                        Capsule().fill(.black.opacity(0.85)).frame(width:7,height:1.8).rotationEffect(.degrees(i%2 == 0 ? 30 : -25))
                    }.frame(width:10,height:10)
                        .position(x:i < 2 ? 17 : width-17,y:i%2 == 0 ? 17 : height-17)
                }
                Path { p in
                    p.move(to:CGPoint(x:left-wheel*0.4,y:center))
                    p.addLine(to:CGPoint(x:left-wheel*0.31,y:height*0.91))
                    p.addLine(to:CGPoint(x:right+wheel*0.31,y:height*0.91))
                    p.addLine(to:CGPoint(x:right+wheel*0.4,y:center))
                }.stroke(Color(red:0.051,green:0.043,blue:0.04),style:StrokeStyle(lineWidth:4,lineJoin:.round))
                ForEach([left-wheel*0.31,right+wheel*0.31],id:\.self) { pos in
                    Circle().fill(.gray.gradient).frame(width:12).overlay(Circle().stroke(.black,lineWidth:3))
                        .position(x:pos,y:height*0.888)
                }
                TimelineView(.animation(minimumInterval:1/60,paused:!m.studioVisible || m.reduced || (!active && !coasting))) { _ in
                    let turn = drive.advance(running:active,reduced:m.reduced)
                    ZStack {
                        Reel(turn:turn).frame(width:wheel,height:wheel).position(x:left,y:center)
                        Reel(turn:turn+42).frame(width:wheel,height:wheel).position(x:right,y:center)
                    }
                }.allowsHitTesting(false)
                VStack(spacing:7) {
                    HStack(spacing:7) {
                        Circle().fill(active ? .red : m.tint).frame(width:7).shadow(color:m.tint,radius:4)
                        Text(active ? "REC" : m.liveWriting ? "WRITE" : "DICTATE")
                            .font(.system(size:11,weight:.bold,design:.monospaced)).tracking(1.6)
                    }.foregroundStyle(.white.opacity(0.87))
                    ZStack {
                        RoundedRectangle(cornerRadius:6).fill(Color(white:0.055))
                        TimelineView(.animation(minimumInterval:1/30,paused:!active || !m.studioVisible)) { _ in
                            LevelMeter(value:active ? Double(m.meter.envelope) : 0)
                        }.padding(.horizontal,10).padding(.vertical,6)
                    }.frame(width:min(174,width*0.256),height:25)
                    Button(action:m.record) {
                        ZStack {
                            Circle().fill(Color(white:0.075)).shadow(color:.white.opacity(0.29),radius:1,y:1)
                            Circle().fill((active ? Color.red : m.tint).gradient).padding(6)
                                .shadow(color:m.tint.opacity(hovered ? 0.75 : 0.25),radius:hovered ? 14 : 6)
                            Circle().strokeBorder(.white.opacity(0.34)).padding(9)
                            if m.activity.busy { ProgressView().colorScheme(.dark) }
                            else {
                                Image(systemName:active ? "stop.fill" : m.liveWriting ? "sparkles" : "mic.fill")
                                    .foregroundStyle(.white).font(.system(size:knob*0.34,weight:.semibold))
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }.frame(width:knob,height:knob)
                    }.buttonStyle(Press(down:0.90)).onHover { hovered = $0 }.animation(m.motion,value:hovered)
                        .accessibilityLabel(active ? m.t("Finish recording","完成錄音") : m.phaseLabel)
                }
            }.onChange(of:active) { _,now in
                if !now {
                    coasting = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+1.45) { coasting = false }
                }
            }
        }
    }
}
