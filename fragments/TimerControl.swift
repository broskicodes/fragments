import SwiftUI

struct TimerControl: View {
    let desk: Desk
    let palette: Palette
    @State private var lastClick: Date?

    var body: some View {
        Button {
            let now = Date.now
            if let lastClick, now.timeIntervalSince(lastClick) < NSEvent.doubleClickInterval {
                desk.timer.reset(minutes: 15)
                self.lastClick = nil
            } else {
                desk.timer.toggle()
                lastClick = now
            }
            desk.focus()
        } label: {
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                let seconds = desk.timer.seconds(at: tick.date)
                Text(desk.timer.untimed ? "∞" : String(format: "%d:%02d", seconds / 60, seconds % 60))
                    .monospacedDigit()
                    .frame(minWidth: 40)
            }
        }
        .buttonStyle(QuietButton(palette: palette, highlighted: desk.timer.finished))
        .help("Scroll up to add time, down to subtract · Click to start or pause · Double-click to reset")
        .background(ScrollTarget { direction in
            lastClick = nil
            desk.timer.step(direction)
        })
    }
}

/// Watch only the timer bounds. Events elsewhere still reach the document.
private struct ScrollTarget: NSViewRepresentable {
    let adjust: (Int) -> Void

    func makeNSView(context: Context) -> TargetView {
        let view = TargetView()
        view.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak view] event in
            guard let view, let window = view.window, window === event.window,
                  view.bounds.contains(view.convert(event.locationInWindow, from: nil)),
                  abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return event }
            guard event.momentumPhase.isEmpty else { return nil }
            if event.phase.contains(.began) { view.distance = 0 }
            let delta = event.scrollingDeltaY
            if view.distance * delta < 0 { view.distance = 0 }
            view.distance += delta
            if !event.hasPreciseScrollingDeltas || abs(view.distance) >= 16 {
                adjust(delta > 0 ? 1 : -1)
                view.distance = 0
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            }
            return nil
        }
        return view
    }

    func updateNSView(_ nsView: TargetView, context: Context) {}

    static func dismantleNSView(_ view: TargetView, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
    }

    final class TargetView: NSView {
        var distance: CGFloat = 0
        var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
