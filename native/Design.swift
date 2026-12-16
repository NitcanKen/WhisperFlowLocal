import SwiftUI
import AppKit

extension Color {
    static let flow = Color(red:0.09, green:0.39, blue:0.99)
    static let violet = Color(red:0.49, green:0.23, blue:0.97)
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let hairline = Color.primary.opacity(0.075)
}
extension View {
    @ViewBuilder func glass<S: InsettableShape>(_ shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in:shape)
        } else {
            self.background(.regularMaterial, in:shape)
                .overlay(shape.strokeBorder(.white.opacity(0.25),lineWidth:0.7))
        }
    }
    func well(_ radius: CGFloat = 18) -> some View {
        modifier(ThemePanel(radius:radius))
    }
}

// The five rounded strokes also form the app's Dock mark.
func brandIcon(size: CGFloat) -> NSImage {
    NSImage(size:NSSize(width:size,height:size),flipped:false) { rect in
        let b = rect.insetBy(dx:size*0.06,dy:size*0.06)
        let plate = NSBezierPath(roundedRect:b,xRadius:size*0.21,yRadius:size*0.21)
        NSGradient(colors:[NSColor.systemIndigo,NSColor.systemBlue,NSColor.systemCyan])?.draw(in:plate, angle:58)
        NSColor.white.setFill()
        for (i,h) in [0.18,0.40,0.58,0.33,0.22].enumerated() {
            let w=size*0.076
            NSBezierPath(roundedRect:NSRect(x:size*(0.5+CGFloat(i-2)*0.126)-w/2, y:size*(1-h)/2,width:w,height:h*size),
                         xRadius:w/2,yRadius:w/2).fill()
        }
        return true
    }
}

struct Press: ButtonStyle {
    @Environment(\.studioReduced) private var reduced
    @Environment(\.isEnabled) private var enabled
    var down: CGFloat = 0.94
    func makeBody(configuration c: Configuration) -> some View {
        c.label.contentShape(Rectangle())
            .scaleEffect(c.isPressed && !reduced ? down : 1)
            .brightness(c.isPressed ? -0.055 : 0)
            .opacity(enabled ? 1 : 0.5)
            .animation(reduced ? nil : .spring(response:c.isPressed ? 0.16 : 0.36,dampingFraction:0.62),value:c.isPressed)
    }
}

struct HoverSurface: ViewModifier {
    @State private var over = false
    @Environment(\.studioReduced) private var reduced
    var radius: CGFloat
    func body(content: Content) -> some View {
        content.background(.primary.opacity(over ? 0.052 : 0), in:RoundedRectangle(cornerRadius:radius,style:.continuous))
            .contentShape(Rectangle()).onHover { over = $0 }
            .animation(reduced ? nil : .easeOut(duration:0.18),value:over)
    }
}
extension View {
    func hoverPlate(_ radius: CGFloat = 12) -> some View { modifier(HoverSurface(radius:radius)) }
}

struct SymbolButton: View {
    let icon, label: String
    var tint: Color = .secondary
    let action: () -> Void
    @State private var over = false
    @Environment(\.studioReduced) private var reduced
    init(_ name:String,_ label:String, tint:Color = .secondary, action:@escaping ()->Void) {
        self.icon = name; self.label = label; self.tint = tint; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName:icon).font(.system(size:15,weight:.medium))
                .foregroundStyle(over ? (tint == .secondary ? Color.flow : tint) : tint)
                .scaleEffect(over && !reduced ? 1.12 : 1)
                .frame(width:32,height:32)
                .background(.primary.opacity(over ? 0.065 : 0),in:Circle())
        }.buttonStyle(Press(down:0.84)).onHover { over = $0 }
            .animation(reduced ? nil : .spring(response:0.32,dampingFraction:0.66),value:over)
            .accessibilityLabel(label).help(label)
    }
}

struct ActionLabel: View {
    @Environment(\.studioTheme) private var theme
    let text, icon: String
    var primary = true
    var body: some View {
        Label(text,systemImage:icon).font(.system(size:13,weight:.semibold))
            .foregroundStyle(primary ? Color.white : Color.primary)
            .padding(.horizontal,17).frame(height:36)
            .background((primary ? theme.accent : Color.primary.opacity(0.065)).gradient,in:RoundedRectangle(cornerRadius:theme.radius))
            .shadow(color:primary ? theme.accent.opacity(0.19) : .clear,radius:5,y:3)
    }
}

struct KeyBadge: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size:12, weight:.medium,design:.rounded))
            .lineLimit(1).minimumScaleFactor(0.74).padding(.horizontal,7).frame(minHeight:23)
            .background(.background.opacity(0.81),in:RoundedRectangle(cornerRadius:6))
            .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(.primary.opacity(0.09)))
            .shadow(color:.black.opacity(0.10),radius:0,y:1)
    }
}

struct Segments: View {
    @Environment(\.studioTheme) private var theme
    let options: [(String,String,String)]
    @Binding var selected: String
    @Namespace private var tab
    @Environment(\.colorScheme) private var scheme
    @Environment(\.studioReduced) private var reduced
    var body: some View {
        HStack(spacing:0) {
            ForEach(options, id:\.0) { item in
                let active = item.0 == selected
                Button {
                    withAnimation(reduced ? nil : .spring(response:0.36,dampingFraction:0.74)) {
                        selected = item.0
                    }
                } label: {
                    HStack(spacing:6) {
                        if !item.2.isEmpty {
                            Image(systemName:item.2).symbolEffect(.bounce,value:active && !reduced)
                        }
                        Text(item.1).lineLimit(1)
                    }
                    .font(.system(size:13,weight:active ? .semibold : .medium))
                    .padding(.horizontal,options.count > 4 ? 10 : 16).frame(height:32)
                    .foregroundStyle(active ? Color.primary : Color.secondary)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius:theme.radius).fill(scheme == .light ? Color.white : Color(white:0.32))
                                .shadow(color:.black.opacity(0.10),radius:3,y:1)
                                .matchedGeometryEffect(id:"tab", in:tab)
                        }
                    }
                    .hoverPlate(18)
                }.buttonStyle(Press()).accessibilityAddTraits(active ? .isSelected : [])
            }
        }.padding(3).background(.primary.opacity(0.063),in:RoundedRectangle(cornerRadius:theme.radius+2))
            .overlay(RoundedRectangle(cornerRadius:theme.radius+2).strokeBorder(.primary.opacity(0.035)))
    }
}

struct StudioRoot: View {
    @EnvironmentObject var model: Studio
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            model.theme.background(scheme == .dark).ignoresSafeArea()
            HStack(spacing:0) {
                Sidebar().frame(width:218)
                ZStack {
                    Group {
                        switch model.page {
                        case .studio: MicrophonePage()
                        case .history: HistoryPage()
                        case .words: WordsPage()
                        case .settings: SettingsPage()
                        }
                    }.id(model.page)
                        .transition(model.reduced ? .opacity : .asymmetric(
                            insertion:.opacity.combined(with:.offset(y:12)).combined(with:.scale(scale:0.987)),
                            removal:.opacity.combined(with:.offset(y:-6))))
                    if let row = model.detail {
                        DetailPage(entry:row).id(row.id)
                            .transition(model.reduced ? .opacity : .move(edge:.trailing).combined(with:.opacity))
                            .zIndex(1)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
            }
            if model.showWelcome { Welcome().transition(.opacity.combined(with:.scale(scale:0.97))) }
            if let toast = model.notice {
                HStack(spacing:9) {
                    Image(systemName:toast.symbol).foregroundStyle(model.theme.accent)
                    Text(toast.title).fontWeight(.medium).lineLimit(3)
                    if toast.undo != nil {
                        Button(model.t("Undo","還原"),action:model.undoLastRemoval).buttonStyle(.link).help("⌘Z")
                    }
                }.padding(.horizontal,18).padding(.vertical,12).frame(maxWidth:410)
                    .fixedSize(horizontal:true,vertical:true)
                    .glass(RoundedRectangle(cornerRadius:22))
                    .shadow(color:.black.opacity(0.09),radius:14,y:5)
                    .padding(.bottom,model.detail == nil ? 26 : 88).frame(maxHeight:.infinity,alignment:.bottom)
                    .transition(model.reduced ? .opacity : .move(edge:.bottom).combined(with:.opacity))
                    .allowsHitTesting(toast.undo != nil).zIndex(4)
            }
        }.frame(minWidth:850,minHeight:620)
            .ignoresSafeArea()
            .sheet(item:$model.editor) { draft in
                ModelEditor(draft:draft).environmentObject(model)
            }
            .environment(\.studioTheme,model.theme)
            .environment(\.studioReduced,model.reduced)
            .tint(model.theme.accent)
            .onChange(of:model.page) { _,_ in model.locationChanged?() }
            .onChange(of:model.detail?.id) { _,_ in model.locationChanged?() }
            .onChange(of:model.showWelcome) { _,_ in model.locationChanged?() }
            .environment(\.locale,Locale(identifier:model.zh ? "zh_HK" : "en_US"))
            .transaction { transaction in if model.reduced { transaction.animation = nil } }
    }
}

private struct Sidebar: View {
    @EnvironmentObject var model: Studio
    @Environment(\.colorScheme) private var scheme
    @Namespace private var section
    var body: some View {
        VStack(alignment:.leading, spacing:0) {
            HStack(spacing:8) {
                BrandMark(theme:model.theme).frame(width:40,height:40)
                Text("WhisperFlow").font(.system(size:18,weight:.bold,design:model.theme.typeface)).tracking(-0.5)
            }.padding(.leading,18).padding(.top,53).padding(.bottom,29)
            ForEach([Page.studio, .history, .words]) { item in navItem(item).rise(Page.allCases.firstIndex(of:item) ?? 0) }
            Spacer()
            if model.activity.recording || model.activity.processing {
                Button { model.go(.studio) } label: {
                    HStack {
                        Image(systemName:"waveform").symbolEffect(.variableColor.iterative,isActive:!model.reduced)
                        Text(model.phaseLabel).lineLimit(1)
                    }.font(.system(size:13,weight:.medium)).foregroundStyle(.red)
                        .padding(12).frame(maxWidth:.infinity,alignment:.leading)
                        .background(.red.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
                }.buttonStyle(Press()).padding(.horizontal,14).padding(.bottom,16)
            }
            Button { model.go(.settings,tab:"keys") } label: {
                VStack(alignment:.leading, spacing:13) {
                    HStack(spacing:7) {
                        Image(systemName:"keyboard")
                        Text(model.t("Shortcuts","快捷鍵"))
                        Spacer()
                        Image(systemName:"chevron.right").font(.system(size:10,weight:.bold))
                    }.foregroundStyle(.secondary).font(.system(size:12,weight:.semibold))
                    ForEach(model.shortcuts,id:\.0) { pair in
                        HStack(spacing:6) {
                            Text(pair.0).font(.system(size:12.5, weight:.medium)).lineLimit(1)
                            Spacer(minLength:0)
                            KeyBadge(text:pair.1)
                        }
                    }
                }.padding(12).hoverPlate()
            }.buttonStyle(Press(down:0.98)).padding(.horizontal,12).padding(.bottom,10)
            Divider().padding(.horizontal,22).padding(.bottom,12)
            HStack(spacing:0) {
                navItem(.settings)
                SymbolButton("paintpalette",model.t("Appearance","外觀"),tint:model.theme.accent) {
                    model.go(.settings,tab:"appearance")
                }.padding(.trailing,13)
            }.padding(.bottom,16)
        }.frame(maxWidth:.infinity, maxHeight:.infinity)
            .background {
                if model.theme == .ink {
                    model.theme.background(scheme == .dark)
                    Color(red:0.46,green:0.40,blue:0.26).opacity(0.075)
                } else if model.theme == .tape {
                    Color(white:scheme == .dark ? 0.13 : 0.83)
                    VStack(spacing:4) {
                        ForEach(0..<6,id:\.self) { _ in
                            Capsule().fill(Color.primary.opacity(0.16)).frame(width:120,height:2)
                        }
                    }.offset(y:-30)
                } else {
                LinearGradient(colors:scheme == .light ? [Color(red:0.913,green:0.943,blue:0.996),
                    Color(red:0.933,green:0.944,blue:0.976),Color(red:0.948,green:0.941,blue:0.986)] :
                    [Color(red:0.12,green:0.15,blue:0.21),Color(red:0.126,green:0.132,blue:0.155)],
                    startPoint:.topLeading,endPoint:.bottomTrailing)
                }
            }.overlay(alignment:.trailing) { Color.hairline.frame(width:1) }
    }
    func navItem(_ page: Page) -> some View {
        let chosen = model.page == page
        let theme = model.theme
        let bright = chosen && theme != .ink
        return Button { model.go(page) } label: {
            HStack(spacing:12) {
                Image(systemName:page.symbol).font(.system(size:16,weight:.medium)).frame(width:21)
                    .foregroundStyle(bright ? Color.white : theme.accent)
                    .symbolEffect(.bounce,value:chosen && !model.reduced)
                Text(page.name(model.zh)).font(theme == .ink ? theme.heading(16,model.zh) :
                    .system(size:14.5,weight:chosen ? .semibold : .medium,design:theme == .tape ? .monospaced : .default))
                Spacer()
                if page == .history && model.library.count > 0 {
                    Text(model.library.count.formatted()).font(.system(size:12,weight:.medium,design:.rounded))
                        .foregroundStyle(bright ? Color.white.opacity(0.9) : .secondary)
                        .contentTransition(.numericText())
                }
            }.padding(.horizontal,13).frame(height:42).foregroundStyle(bright ? Color.white : .primary)
                .background {
                    if chosen {
                        Group {
                            switch theme {
                            case .ink:
                                Rectangle().fill(theme.accent.opacity(0.095))
                                    .overlay(alignment:.leading) { theme.accent.frame(width:3) }
                            case .tape:
                                RoundedRectangle(cornerRadius:7).fill(Color(white:0.19).gradient)
                                    .overlay(alignment:.trailing) {
                                        Circle().fill(.orange).frame(width:6).shadow(color:.orange,radius:3).padding(6)
                                    }
                            case .prism:
                                RoundedRectangle(cornerRadius:13,style:.continuous).fill(Color.flow.gradient)
                                    .overlay(SelectionSheen().clipShape(RoundedRectangle(cornerRadius:13)))
                                    .shadow(color:Color.flow.opacity(0.20),radius:6,y:3)
                            }
                        }.matchedGeometryEffect(id:"selection",in:section)
                    }
                }.hoverPlate(13)
        }.buttonStyle(Press(down:0.965))
            .accessibilityAddTraits(chosen ? .isSelected : []).padding(.horizontal,13).padding(.vertical,2)
    }
}

struct Heading<T:View>: View {
    let title:String
    @ViewBuilder var accessory: () -> T
    init(_ title:String,@ViewBuilder accessory:@escaping ()->T) { self.title=title; self.accessory=accessory }
    var body: some View {
        HStack(spacing:12) {
            PageTitle(text:title).id(title)
            Spacer()
            accessory().rise(1)
        }.frame(height:42).padding(.top,36).padding(.bottom,12)
    }
}
