import SwiftUI
import AppKit

/// The right side: your tasks, with an event's details sliding over them while one is open.
/// It stays built while it's away, so opening it has nothing to wait for.
struct RightPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        let editing = model.draft != nil || model.detail != nil
        ZStack {
            TaskPanel(model: model).opacity(model.tasksShown && !editing ? 1 : 0).allowsHitTesting(!editing).accessibilityHidden(editing || !model.tasksShown)
            if editing {
                DetailPanel(model: model).id(model.detail?.id ?? Block.draftID).transition(.offset(x: 24).combined(with: .opacity))
            }
        }
        .frame(width: model.panelWidth)
        .frame(maxHeight: .infinity)
        .frame(width: model.panelShown ? model.panelWidth : 0, alignment: .leading)
        .clipped()
        .overlay(alignment: .leading) { if model.panelShown { PanelEdge(model: model).frame(width: 16).offset(x: -8) } }
    }
}

/// The edge between the calendar and the panel. Drag to resize, double-click for the normal width, pull well past the narrowest to close.
private struct PanelEdge: NSViewRepresentable {
    let model: AppModel
    func makeNSView(context: Context) -> Edge { Edge(model: model) }
    func updateNSView(_ v: Edge, context: Context) {}

    final class Edge: NSView {
        private let model: AppModel
        private let mark = CALayer()
        private var from: (x: CGFloat, width: CGFloat)?
        private var live = false

        init(model: AppModel) {
            self.model = model
            super.init(frame: .zero)
            wantsLayer = true
            mark.backgroundColor = Theme.sky.withAlphaComponent(0.55).cgColor; mark.cornerRadius = 2; mark.opacity = 0
            layer?.addSublayer(mark)
            setAccessibilityElement(true); setAccessibilityRole(.splitter); setAccessibilityLabel("Resize the panel")
        }
        required init?(coder: NSCoder) { fatalError() }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            mark.frame = CGRect(x: bounds.midX - 2, y: bounds.midY - 24, width: 4, height: 48)
            CATransaction.commit()
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func cursorUpdate(with event: NSEvent) { NSCursor.resizeLeftRight.set() }
        override func mouseEntered(with e: NSEvent) { mark.opacity = 1; NSCursor.resizeLeftRight.set() }
        override func mouseExited(with e: NSEvent) { if from == nil { mark.opacity = 0; NSCursor.arrow.set() } }

        override func mouseDown(with e: NSEvent) {
            if e.clickCount == 2 { from = nil; model.resetPanel(); return }
            from = (e.locationInWindow.x, model.panelWidth)
        }
        override func mouseDragged(with e: NSEvent) {
            guard let from else { return }
            let raw = from.width + from.x - e.locationInWindow.x
            if !live { guard abs(raw - from.width) >= 3 else { return }; live = true; model.grid?.willResize() }
            if raw < 180 { self.from = nil; live = false; mark.opacity = 0; model.shutPanel(back: from.width); return }
            model.resizePanel(raw)
        }
        override func mouseUp(with e: NSEvent) {
            from = nil
            if live { live = false; model.grid?.didResize() }
        }
    }
}
