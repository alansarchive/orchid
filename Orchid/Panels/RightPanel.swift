import SwiftUI
import AppKit

/// The right side: your tasks, with an event's details sliding over them while one is open.
/// It stays built while it's away, so opening it has nothing to wait for.
struct RightPanel: View {
    @Bindable var model: AppModel
    /// Details were opened with the tasks put away, so the tasks don't show while the details leave.
    @State private var alone = false

    var body: some View {
        // Sliding the panel away changes nothing in it: fading every row each time costs frames when there are many.
        let editing = model.draft != nil || model.detail != nil, hidden = editing || (alone && !model.tasksShown)
        ZStack {
            TaskPanel(model: model).opacity(hidden ? 0 : 1).allowsHitTesting(!hidden).accessibilityHidden(hidden)
            if editing {
                DetailPanel(model: model).id(model.detail?.id ?? Block.draftID).transition(.offset(x: 24).combined(with: .opacity))
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .onChange(of: editing) { if editing { alone = !model.tasksShown } }
        .onChange(of: model.tasksShown) { if model.tasksShown { alone = false } }
    }
}

/// The edge between the calendar and the panel. Drag to resize, double-click for the normal width, pull well past the narrowest to close.
/// With the panel closed it sits at the window's edge, and a click or a pull brings the panel back.
final class PanelEdge: NSView {
    private let model: AppModel
    private let mark = CAGradientLayer()
    private var from: (x: CGFloat, width: CGFloat)?
    private var live = false

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        // A thin line of light down the whole edge, fading out at both ends.
        mark.colors = [Theme.sky.withAlphaComponent(0).cgColor, Theme.sky.cgColor, Theme.sky.cgColor, Theme.sky.withAlphaComponent(0).cgColor]
        mark.locations = [0, 0.22, 0.78, 1]
        mark.cornerRadius = 1.5; mark.opacity = 0
        mark.shadowColor = Theme.sky.cgColor; mark.shadowOpacity = 1; mark.shadowRadius = 7; mark.shadowOffset = .zero
        layer?.masksToBounds = false
        layer?.addSublayer(mark)
        setAccessibilityElement(true); setAccessibilityRole(.splitter); setAccessibilityLabel("Resize the panel")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: model.panelShown ? .resizeLeftRight : .pointingHand) }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        mark.frame = CGRect(x: bounds.midX - 1.5, y: 22, width: 3, height: max(0, bounds.height - 44))
        CATransaction.commit()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func cursorUpdate(with event: NSEvent) { (model.panelShown ? NSCursor.resizeLeftRight : .pointingHand).set() }
    override func mouseEntered(with e: NSEvent) { over = true; glow(true); (model.panelShown ? NSCursor.resizeLeftRight : .pointingHand).set() }
    override func mouseExited(with e: NSEvent) { over = false; if from == nil { glow(false); NSCursor.arrow.set() } }
    private var over = false
    /// The edge slides away from a mouse that stays where it is, and macOS doesn't say so. It isn't let go of in the middle of a pull.
    func moved() {
        guard over, from == nil || from?.width == 0, let window else { return }
        if !bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) { over = false; glow(false); NSCursor.arrow.set() }
    }
    private func glow(_ on: Bool) {
        if DemoCalendarSource.isOn { setAccessibilityValue(on ? "lit" : "") }
        CATransaction.begin(); CATransaction.setAnimationDuration(0.18)
        mark.opacity = on ? 0.75 : 0
        CATransaction.commit()
    }

    override func mouseDown(with e: NSEvent) {
        guard model.panelShown else { from = (e.locationInWindow.x, 0); return }
        if e.clickCount == 2 { from = nil; model.resetPanel(); return }
        from = (e.locationInWindow.x, model.panelWidth)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let from else { return }
        // Closed: a pull opens it at its usual width.
        if from.width == 0 { if from.x - e.locationInWindow.x > 6 { self.from = nil; model.toggleTasks() }; return }
        let raw = from.width + from.x - e.locationInWindow.x
        if !live { guard abs(raw - from.width) >= 3 else { return }; live = true; model.weekGrid?.willResize(); model.dayGrid?.willResize() }
        if raw < 180 { self.from = nil; live = false; over = false; glow(false); model.shutPanel(back: from.width); return }
        model.resizePanel(raw)
    }
    override func mouseUp(with e: NSEvent) {
        if from?.width == 0 { model.toggleTasks() }
        from = nil
        if !over { glow(false) }
        if live { live = false; model.weekGrid?.didResize(); model.dayGrid?.didResize() }
    }
}
