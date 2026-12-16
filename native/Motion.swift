import SwiftUI

// Stagger only at insertion. Pointer hit testing and accessibility layout
// continue to use the final frame while the last few pixels settle.
private struct Rise: ViewModifier {
    let order: Int
    @State private var appeared = false
    @Environment(\.studioReduced) private var reduced
    func body(content: Content) -> some View {
        let visible = appeared || reduced
        content.opacity(visible ? 1 : 0)
            .offset(y:visible ? 0 : 9)
            .scaleEffect(visible ? 1 : 0.992, anchor:.leading)
            .onAppear {
                withAnimation(reduced ? nil : .spring(response:0.44,dampingFraction:0.84)
                    .delay(Double(min(order,6))*0.039)) { appeared = true }
            }
    }
}

extension View {
    func rise(_ order: Int = 0) -> some View { modifier(Rise(order:order)) }
}

struct PageTitle: View {
    @EnvironmentObject var model: Studio
    let text: String
    @State private var ready = false
    @Environment(\.studioReduced) private var reduced
    var body: some View {
        HStack(spacing:0) {
            ForEach(Array(text.enumerated()),id:\.offset) { i, letter in
                Text(String(letter)).tracking(-0.65)
                    .opacity(ready || reduced ? 1 : 0)
                    .offset(y:ready || reduced ? 0 : 9)
                    .blur(radius:ready || reduced ? 0 : 3)
                    .animation(reduced ? nil : .spring(response:0.43,dampingFraction:0.78)
                        .delay(Double(i)*0.016),value:ready)
            }
        }.font(model.theme.heading(27,model.zh)).fixedSize()
            .accessibilityElement(children:.ignore).accessibilityLabel(text)
            .onAppear { ready = true }
    }
}

struct SelectionSheen: View {
    @State private var play = false
    @Environment(\.studioReduced) private var reduced
    var body: some View {
        GeometryReader { proxy in
            LinearGradient(colors:[.clear,.white.opacity(0.19),.clear],startPoint:.leading,endPoint:.trailing)
                .frame(width:proxy.size.width * 0.58,height:proxy.size.height*2)
                .rotationEffect(.degrees(22)).offset(x:proxy.size.width * (play ? 1.22 : -0.9),y:-proxy.size.height/2)
        }.clipped().allowsHitTesting(false)
            .opacity(reduced ? 0 : 1)
            .onAppear { withAnimation(reduced ? nil : .easeInOut(duration:0.54)) { play = true } }
    }
}
