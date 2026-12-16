import AppKit
import SwiftUI

struct Selection<ID:Hashable> {
    var active = false
    var ids = Set<ID>()
    private var anchor: ID?

    static var modifiers: NSEvent.ModifierFlags {
        NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
    }

    mutating func toggle(_ id:ID,in order:[ID]) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        active = true
        if Self.modifiers.contains(.shift), let anchor,
           let start = order.firstIndex(of:anchor), let end = order.firstIndex(of:id) {
            let range = order[min(start,end)...max(start,end)]
            if Self.modifiers.contains(.command) { ids.formUnion(range) }
            else { ids = Set(range) }
        } else {
            if !ids.insert(id).inserted { ids.remove(id) }
            anchor = id
        }
    }
    mutating func all(_ order:[ID]) {
        guard !order.isEmpty else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
        ids = Set(order)
        active = true
        anchor = order.first
    }
    mutating func reset() { self = Self() }
}

struct SelectionButton<ID:Hashable>: View {
    @EnvironmentObject var m:Studio
    @Binding var selection:Selection<ID>
    var body: some View {
        Button {
            NSApp.keyWindow?.makeFirstResponder(nil)
            withAnimation(m.motion) {
                if selection.active { selection.reset() } else { selection.active = true }
            }
        } label: {
            Label(selection.active ? m.t("Done","完成") : m.t("Select","選取"),
                  systemImage:selection.active ? "checkmark" : "checkmark.circle")
                .font(.system(size:13,weight:.semibold)).foregroundStyle(m.theme.accent)
                .padding(.horizontal,13).frame(height:32)
                .background(m.theme.accent.opacity(0.09),in:RoundedRectangle(cornerRadius:m.theme.radius))
        }.buttonStyle(Press()).help(m.t("⌘-click to select, ⇧-click for a range","⌘ 點選多項，⇧ 選取範圍"))
    }
}

struct SelectionBar<ID:Hashable>: View {
    @EnvironmentObject var m:Studio
    @Binding var selection:Selection<ID>
    let order:[ID]
    let copy:()->Void
    let remove:()->Void
    @State private var confirm = false
    private var count:Int { selection.ids.count }
    var body: some View {
        let t = m.t
        Group {
            if selection.active {
                HStack(spacing:12) {
                    Button(count == order.count ? t("Deselect all","取消全選") : t("Select all \(order.count)","全選 \(order.count) 項")) {
                        withAnimation(m.motion) {
                            if count == order.count { selection.ids.removeAll() }
                            else { selection.all(order) }
                        }
                    }.buttonStyle(.link).disabled(order.isEmpty)
                    Divider().frame(height:14)
                    Text(t("\(count) selected","已選 \(count) 項")).monospacedDigit()
                        .contentTransition(.numericText()).foregroundStyle(.secondary)
                    Spacer()
                    Button(action:copy) {
                        Label(t("Copy","複製"),systemImage:"doc.on.doc")
                    }.disabled(count == 0).help("⌘C")
                    Button(role:.destructive) { confirm = true } label: {
                        Label(t("Delete","刪除"),systemImage:"trash").foregroundStyle(.red)
                    }.disabled(count == 0).help("⌫")
                }.padding(.horizontal,15).frame(height:50)
                    .background(m.theme.accent.opacity(0.075),in:RoundedRectangle(cornerRadius:m.theme.radius))
                    .transition(.opacity.combined(with:.offset(y:-7)))
                    .alert(t("Delete \(count) selected items?","刪除已選嘅 \(count) 項？"),isPresented:$confirm) {
                        Button(t("Delete \(count)","刪除 \(count) 項"),role:.destructive) {
                            remove()
                            withAnimation(m.motion) { selection.reset() }
                        }
                        Button(t("Cancel","取消"),role:.cancel) {}
                    } message: {
                        Text(t("Only selected items will be removed. You can undo immediately afterwards.",
                               "只會刪除已選項目，完成後可以即時還原。"))
                    }
            }
        }
        // Keep shortcuts live when the bar itself is collapsed.
        Color.clear.frame(height:0)
            .onChange(of:order) { _,next in
                if selection.active { selection.ids.formIntersection(next) }
            }
            .onReceive(m.listCommand) { command in
                guard !confirm, selection.active || command == .selectAll else { return }
                switch command {
                case .selectAll: withAnimation(m.motion) { selection.all(order) }
                case .copy: if count > 0 { copy() }
                case .delete: if count > 0 { confirm = true }
                case .escape: withAnimation(m.motion) { selection.reset() }
                }
            }
    }
}

struct CheckCircle:View {
    let chosen:Bool
    @EnvironmentObject var m:Studio
    var body:some View {
        Image(systemName:chosen ? "checkmark.circle.fill" : "circle")
            .font(.system(size:19)).foregroundStyle(chosen ? m.theme.accent : Color.secondary.opacity(0.58))
            .symbolEffect(.bounce,value:chosen && !m.reduced)
    }
}
