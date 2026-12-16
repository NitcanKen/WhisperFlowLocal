import SwiftUI

// A long valley, drawn in successive washes. Only the atmosphere, water
// and birds move. Voice energy disturbs the water below the listening sun.
struct InkScenery: View {
    let dark: Bool
    let time, energy: Double
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let pigment = dark ? Color(red:0.65,green:0.82,blue:0.78) : Color(red:0.07,green:0.23,blue:0.24)
            let water = h*0.77
            let drift = 0.018*sin(time*0.29)
            for i in 0..<4 {
                let depth = Double(i)
                let y0 = 0.36 + 0.118*depth
                func ridge(_ x:Double) -> CGFloat {
                    let u = x + (3-depth)*drift*0.23
                    let rough = sin(33*u+depth*9.5)*0.04 + sin(61*u+depth*4.7)*0.016 + sin(132*u)*0.012
                    let peak = 0.075*cos(12*u+depth*2) + 0.07*sin(20*u+depth*3) + rough
                    let bank = abs(x-0.705)
                    let rise = (1-exp(-bank*bank*(59-depth*15)))
                    let slope = y0+peak-0.21*pow(x,6) + 0.24*exp(-pow((x-0.22)/0.24,2))
                    return h*(0.78 + rise*(slope-0.78))
                }
                var path = Path()
                path.move(to:CGPoint(x:0,y:water+1))
                for step in 0...400 {
                    let u = Double(step)/400
                    let grain = sin(Double(step)*35.1+depth)*0.003 + sin(Double(step)*5.44)*0.003
                    path.addLine(to:CGPoint(x:u*w,y:min(water,ridge(u)+grain*h)))
                }
                path.addLine(to:CGPoint(x:w,y:water+1))
                path.closeSubpath()
                let strength = [0.15,0.25,0.47,0.78][i]*(dark ? 0.78 : 1)
                ctx.fill(path,with:.linearGradient(Gradient(colors:[pigment.opacity(strength),
                    pigment.opacity(0.04+0.023*depth)]),startPoint:CGPoint(x:0,y:h*(y0-0.12)),
                    endPoint:CGPoint(x:0,y:water)))
                if i == 2 && w > 300 {
                    // Broken, tapering brush marks along the closest ridgeline.
                    for n in 0..<210 {
                        let x = Double(n)/210
                        let y = ridge(x)
                        if y > water-7 || (x > 0.15 && x < 0.83) { continue }
                        let v = (sin(Double(n)*712.3)*0.5+0.5)
                        let length = h*(0.018+0.064*v)
                        let trunk = CGPoint(x:x*w,y:y-length)
                        var tree = Path()
                        tree.move(to:trunk)
                        tree.addLine(to:CGPoint(x:x*w-length*0.21,y:y+4))
                        tree.addLine(to:CGPoint(x:x*w+length*0.15,y:y+4))
                        tree.closeSubpath()
                        ctx.fill(tree,with:.color(pigment.opacity(0.18+v*0.32)))
                    }
                }
            }
            for i in 0..<74 {
                let n = Double(i)
                let t = time*0.65 + n*13.12
                let y = water + h*(0.01+0.195*n/74)
                let dx = sin(t*0.47)*0.012+0.12*cos(27.5*n)
                let wide = w*(0.015+0.054*(0.5+0.5*sin(t))+0.04*energy)
                let pos = CGRect(x:w*(0.71+dx)-wide/2,y:y,width:wide,height:h*0.0033)
                let color = abs(dx) < 0.045 ? StudioTheme.ink.accent : pigment
                ctx.fill(Path(ellipseIn:pos),with:.color(color.opacity((1-n/75)*(0.12+energy*0.55))))
            }
            for i in 0..<5 {
                let index = Double(i)
                let x = w*(0.438+index*0.031+sin(time*0.21)*0.026)
                let y = h*(0.29+0.046*sin(index*1.6)+0.022*cos(time*0.53+index))
                let r = w*0.008
                let flap = r*(0.24+0.35*sin(time*3.1+index*1.8))
                var bird = Path()
                bird.move(to:CGPoint(x:x-r,y:y-flap))
                bird.addQuadCurve(to:CGPoint(x:x,y:y),control:CGPoint(x:x-r*0.3,y:y-r*0.36))
                bird.addQuadCurve(to:CGPoint(x:x+r,y:y-flap),control:CGPoint(x:x+r*0.3,y:y-r*0.36))
                ctx.stroke(bird,with:.color(pigment.opacity(0.88)),lineWidth:max(0.45,w/790))
            }
        }.accessibilityHidden(true)
    }
}

struct InkLandscape<Controls:View>: View {
    @EnvironmentObject var m:Studio
    @Environment(\.colorScheme) var scheme
    @ViewBuilder var controls: () -> Controls
    @State private var epoch = Date()
    @State private var hovered = false
    var body:some View {
        GeometryReader { g in
            let sun = min(148,g.size.height*0.47)
            let x = g.size.width*0.71
            let y = g.size.height*0.385
            let recording = m.activity.recording
            let active = m.studioVisible && !m.reduced
            ZStack(alignment:.topLeading) {
                TimelineView(.animation(minimumInterval:recording ? 1/40 : 1/20, paused:!active)) { clock in
                    let t = m.reduced ? 0 : clock.date.timeIntervalSince(epoch)
                    let energy = recording && !m.reduced ? Double(m.meter.envelope) : 0
                    ZStack {
                        InkScenery(dark:scheme == .dark,time:t,energy:energy)
                        ForEach(0..<3,id:\.self) { i in
                            let phase = (t*0.26+Double(i)/3).truncatingRemainder(dividingBy:1)
                            Circle().stroke(m.tint.opacity((1-phase)*(recording ? 0.44 : 0.18)),lineWidth:0.8)
                                .frame(width:sun,height:sun)
                                .scaleEffect(1+phase*0.48+energy*0.11).position(x:x,y:y)
                        }
                    }
                }.allowsHitTesting(false)
                Button(action:m.record) {
                    ZStack {
                        Circle().fill(RadialGradient(colors:[m.tint.opacity(0.75),m.tint,m.tint.opacity(0.94)],
                                          center:.topLeading,startRadius:0,endRadius:sun*0.9))
                            .shadow(color:m.tint.opacity(0.22),radius:19,y:6)
                        Circle().stroke(.white.opacity(0.5),lineWidth:1).padding(5)
                        if m.activity.busy { ProgressView().controlSize(.large).colorScheme(.dark) }
                        else {
                            Image(systemName:recording ? "stop.fill" : (m.liveWriting ? "sparkles" : "mic.fill"))
                                .font(.system(size:sun*0.34,weight:.medium)).foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }.frame(width:sun,height:sun).contentShape(Circle())
                }.buttonStyle(Press(down:0.91)).onHover { hovered = $0 }
                    .scaleEffect(hovered && !m.reduced ? 1.06 : 1).animation(m.motion,value:hovered)
                    .accessibilityLabel(recording ? m.t("Finish recording","完成錄音") : m.phaseLabel)
                    .position(x:x,y:y)
                VStack(alignment:.leading,spacing:10) {
                    Capsule().fill(m.tint).frame(width:31,height:3)
                    controls()
                }.frame(width:g.size.width*0.49,alignment:.leading)
                    .offset(x:38,y:g.size.height*0.16)
            }.clipped()
        }
    }
}
