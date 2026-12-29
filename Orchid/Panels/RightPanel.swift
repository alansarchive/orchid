import SwiftUI

/// The right side: your tasks, with an event's details sliding over them while one is open.
struct RightPanel: View {
    @Bindable var model: AppModel
    @State private var dragFrom: CGFloat?

    var body: some View {
        ZStack {
            if model.tasksShown { TaskPanel(model: model).opacity(model.draft == nil && model.detail == nil ? 1 : 0) }
            if model.draft != nil || model.detail != nil {
                DetailPanel(model: model).id(model.detail?.id ?? Block.draftID).transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(width: model.panelWidth)
        .frame(maxHeight: .infinity)
        .clipped()
        .overlay(alignment: .leading) { grip }
    }

    /// Drag to resize, double-click for the normal width, drag past the narrowest to close.
    private var grip: some View {
        Color.clear.frame(width: 10).contentShape(.rect)
            .pointerStyle(.columnResize)
            .onTapGesture(count: 2) { withAnimation(.snappy(duration: 0.2)) { model.panelWidth = 344 } }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { g in
                    let from = dragFrom ?? model.panelWidth
                    dragFrom = from
                    model.panelWidth = min(480, max(240, from - g.translation.width))
                }
                .onEnded { g in
                    if let from = dragFrom, from - g.translation.width < 170, model.draft == nil, model.detail == nil { model.toggleTasks() }
                    dragFrom = nil
                })
    }
}
