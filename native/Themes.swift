import SwiftUI

enum StudioTheme: String, CaseIterable, Identifiable {
    case prism, ink, tape
    var id: String { rawValue }
    func name(_ zh:Bool) -> String {
        switch self {
        case .prism: return zh ? "稜鏡" : "Prism"
        case .ink: return zh ? "紙墨" : "Ink"
        case .tape: return zh ? "盤帶" : "Tape"
        }
    }
    var accent:Color {
        switch self {
        case .prism: return .flow
        case .ink: return Color(red:0.82,green:0.275,blue:0.18)
        case .tape: return Color(red:0.92,green:0.37,blue:0.09)
        }
    }
    var writing: Color { self == .ink ? Color(red:0.16,green:0.52,blue:0.52) : self == .tape ? .teal : .violet }
    var radius:CGFloat { self == .prism ? 18 : self == .ink ? 4 : 10 }
    var typeface:Font.Design { self == .prism ? .rounded : self == .ink ? .serif : .monospaced }
    func heading(_ size: CGFloat, _ zh:Bool) -> Font {
        if self == .ink && zh { return .custom("Songti TC",size:size).weight(.bold) }
        return .system(size:size,weight:.bold,design:self == .prism ? .default : typeface)
    }
    func background(_ dark:Bool) -> Color {
        switch self {
        case .prism: return dark ? Color(red:0.095,green:0.10,blue:0.117) : Color(red:0.988,green:0.99,blue:1)
        case .ink: return dark ? Color(red:0.103,green:0.14,blue:0.138) : Color(red:0.981,green:0.97,blue:0.935)
        case .tape: return dark ? Color(white:0.097) : Color(red:0.913,green:0.918,blue:0.918)
        }
    }
}

private enum ThemeKey:EnvironmentKey { static let defaultValue = StudioTheme.prism }
private enum StillKey:EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var studioTheme:StudioTheme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
    var studioReduced:Bool {
        get { self[StillKey.self] }
        set { self[StillKey.self] = newValue }
    }
}

struct ThemePanel:ViewModifier {
    let radius:CGFloat
    @Environment(\.studioTheme) var theme
    @Environment(\.colorScheme) var scheme
    func body(content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:theme == .prism ? radius : theme.radius)
        let base = scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.66)
        content.background(theme == .prism ? Color.surface.opacity(0.78) : base,in:shape)
            .overlay(shape.strokeBorder(.primary.opacity(theme == .prism ? 0.065 : 0.12)))
            .shadow(color:.black.opacity(theme == .ink ? 0 : 0.04),radius:7,y:3)
            .overlay(alignment:.top) {
                if theme == .tape { shape.inset(by:1).strokeBorder(.white.opacity(0.18)) }
            }
    }
}

struct BrandMark:View {
    let theme:StudioTheme
    var body: some View {
        switch theme {
        case .prism:
            Image(nsImage:brandIcon(size:110)).resizable().shadow(color:.blue.opacity(0.19),radius:6,y:3)
        case .ink:
            ZStack {
                RoundedRectangle(cornerRadius:6).fill(theme.accent.gradient)
                RoundedRectangle(cornerRadius:4).strokeBorder(.white.opacity(0.8)).padding(3)
                Image(systemName:"water.waves").font(.system(size:20,weight:.medium)).foregroundStyle(.white)
            }.rotationEffect(.degrees(-4)).padding(2)
        case .tape:
            ZStack {
                RoundedRectangle(cornerRadius:9).fill(Color(white:0.17).gradient)
                Image(systemName:"recordingtape").font(.system(size:23,weight:.semibold)).foregroundStyle(theme.accent)
            }.padding(2)
        }
    }
}

struct AppearancePane:View {
    @EnvironmentObject var m:Studio
    var body: some View {
        let t = m.t
        VStack(alignment:.leading,spacing:13) {
            Text(t("Studio theme","介面主題")).font(.headline)
            HStack(spacing:14) {
                ForEach(StudioTheme.allCases) { style in
                    let chosen = style == m.theme
                    Button { m.set("theme",style.rawValue) } label: {
                        ThemeTile(style:style,chosen:chosen)
                    }.buttonStyle(Press(down:0.97))
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }.rise()
        VStack(spacing:0) {
            SettingRow(t("Appearance","顯示模式"),"","circle.lefthalf.filled",.indigo) {
                Segments(options:[("system",t("Auto","跟隨系統"),""),("light",t("Light","淺色"),""),
                                  ("dark",t("Dark","深色"),"")],
                    selected:Binding(get:{m.prefs.appearance},set:{m.set("appearance",$0)}))
            }
            SettingRow(t("Reduce motion","減少動態效果"),
                       m.systemReduced ? t("Enabled in macOS.","macOS 已啟用。") :
                       t("Keep the level meter and timer visible.","保留音量同計時顯示。"),
                       "figure.walk.motion",.teal) {
                Toggle("",isOn:Binding(get:{m.reduced},set:{m.set("motion",$0 ? "reduced" : "system")}))
                    .labelsHidden().toggleStyle(.switch).disabled(m.systemReduced)
            }
        }.padding(5).well().rise(1)
    }
}

private struct ThemeTile: View {
    @EnvironmentObject var m:Studio
    let style:StudioTheme
    let chosen:Bool
    @State private var hover = false
    var body: some View {
        VStack(alignment:.leading,spacing:11) {
            GeometryReader { proxy in
                let w = proxy.size.width
                ZStack {
                    switch style {
                    case .prism:
                        LinearGradient(colors:[Color(red:0.90,green:0.96,blue:1),Color(red:0.95,green:0.91,blue:1)],startPoint:.topLeading,endPoint:.bottomTrailing)
                        Canvas { context,size in
                            for j in 0..<12 {
                                var path = Path()
                                for i in 0...110 {
                                    let x = Double(i)/110
                                    let y = 0.5 + 0.17*sin(x*11+Double(j)*0.15)
                                    let point = CGPoint(x:x*size.width,y:y*size.height)
                                    if i == 0 { path.move(to:point) } else { path.addLine(to:point) }
                                }
                                context.stroke(path,with:.color(Color.indigo.opacity(0.25)),lineWidth:0.75)
                            }
                        }
                        MetalSurface(meter:m.meter,recording:false,writing:false,reduceMotion:!hover || m.reduced,
                                     paused:!m.visible,hover:hover,pointer:.zero)
                            .frame(width:w*0.42,height:w*0.42)
                    case .ink:
                        Color(red:0.98,green:0.96,blue:0.91)
                        InkScenery(dark:false,time:hover && !m.reduced ? 2.5 : 0,energy:0)
                        Circle().fill(style.accent.gradient).frame(width:w*0.21)
                            .offset(x:w*0.18,y:-w*0.1)
                    case .tape:
                        Color(white:0.145)
                        HStack(spacing:w*0.095) {
                            ForEach(0..<2) { i in
                                Reel().frame(width:w*0.35,height:w*0.35)
                                    .rotationEffect(.degrees(Double(i)*30 + (hover && !m.reduced ? 85 : 0)))
                            }
                        }
                        Circle().fill(Color.orange).frame(width:w*0.065)
                    }
                }.clipShape(RoundedRectangle(cornerRadius:10))
                    .scaleEffect(hover && !m.reduced ? 1.023 : 1)
            }.frame(height:125).accessibilityHidden(true)
            HStack {
                Text(style.name(m.zh)).font(style.heading(16,m.zh))
                Spacer()
                Image(systemName:chosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(chosen ? m.theme.accent : Color.secondary.opacity(0.5))
            }.padding(.horizontal,5)
        }.padding(9).padding(.bottom,3)
            .background(.background.opacity(0.62),in:RoundedRectangle(cornerRadius:17))
            .overlay(RoundedRectangle(cornerRadius:17).strokeBorder(chosen ? m.theme.accent : .secondary.opacity(0.16),lineWidth:chosen ? 2 : 1))
            .offset(y:hover && !m.reduced ? -3 : 0).onHover { hover = $0 }
            .animation(m.motion,value:hover)
    }
}
