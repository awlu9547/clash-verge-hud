import AppKit
import SwiftUI

enum HandleAlertMode: Equatable, Sendable {
    case none
    case leakRed
    case ipDriftRed
    case guardDegradedRed
    case staticDownRed
    case quotaAmber

    var isCritical: Bool {
        switch self {
        case .leakRed, .ipDriftRed, .guardDegradedRed, .staticDownRed:
            return true
        case .quotaAmber, .none:
            return false
        }
    }

    static func resolve(
        hasActiveLeak: Bool,
        hasPersistentAutoHealFailure: Bool = false,
        isExitIPDrifted: Bool = false,
        isGuardDegraded: Bool = false,
        isStaticIPUnhealthy: Bool = false,
        hasAmberWarning: Bool = false
    ) -> HandleAlertMode {
        if hasActiveLeak || hasPersistentAutoHealFailure {
            return .leakRed
        }
        if isExitIPDrifted {
            return .ipDriftRed
        }
        if isGuardDegraded {
            return .guardDegradedRed
        }
        if isStaticIPUnhealthy {
            return .staticDownRed
        }
        if hasAmberWarning {
            return .quotaAmber
        }
        return .none
    }
}

final class EdgeHandleState: ObservableObject {
    @Published var alertMode: HandleAlertMode = .none
    @Published var quotaShortText: String = "HUD"
    @Published var dockedLeft: Bool = false
    @Published var isChinese: Bool = L10n.isChinese
}

struct MicroPillBadgeView: View {
    @ObservedObject var state: EdgeHandleState

    private var dotColor: Color {
        switch state.alertMode {
        case .leakRed, .ipDriftRed, .guardDegradedRed, .staticDownRed: return .red
        case .quotaAmber: return .orange
        case .none: return .green
        }
    }

    var body: some View {
        HStack(spacing: 5.5) {
            Circle()
                .fill(dotColor)
                .frame(width: 6.5, height: 6.5)

            if state.alertMode == .leakRed {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.red)
                Text(state.isChinese ? "走偏" : "Leak")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.red)
            } else if state.alertMode == .ipDriftRed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.red)
                Text(state.isChinese ? "IP漂移" : "IP Drift")
                    .font(.system(size: state.isChinese ? 10.5 : 10, weight: .bold))
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else if state.alertMode == .guardDegradedRed {
                Image(systemName: "shield.slash.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.red)
                Text(state.isChinese ? "防护断" : "Guard Off")
                    .font(.system(size: state.isChinese ? 10.5 : 9.5, weight: .bold))
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } else if state.alertMode == .staticDownRed {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.red)
                Text(state.isChinese ? "静态断" : "Down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.red)
                    .lineLimit(1)
            } else {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                Color(red: 1.00, green: 0.47, blue: 0.71),
                                Color(red: 0.78, green: 0.42, blue: 0.96),
                                Color(red: 0.42, green: 0.48, blue: 1.00)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(state.quotaShortText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 84, height: 30)
        // Non-zero painted fill guarantees macOS WindowServer never passes mouse events through NSGlassEffectView
        .background(
            Capsule()
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.16))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.42), lineWidth: 0.5)
        )
    }
}

final class MicroPillEventView: NSView {
    var onClicked: (() -> Void)?
    var onHoverTriggered: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragged: ((NSPoint) -> Void)?
    var onDragEnded: ((NSPoint) -> Void)?

    private var trackingArea: NSTrackingArea?
    private var hoverWorkItem: DispatchWorkItem?
    private var isHovered = false
    private var isMouseDown = false
    private var dragStartPoint: NSPoint = .zero
    private var didDrag = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Subtle >=0.05 alpha rounded backing ensures WindowServer hit-test mask covers 100% of the pill
        layer?.backgroundColor = NSColor(white: 0.5, alpha: 0.06).cgColor
        layer?.cornerRadius = frameRect.height / 2.0
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // Capture all pointer events inside the pill bounds so clicks/drags never fall through to child SwiftUI text
    override func hitTest(_ point: NSPoint) -> NSView? {
        return bounds.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
        guard !isMouseDown, NSEvent.pressedMouseButtons == 0 else { return }
        hoverWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isHovered, !self.isMouseDown, !self.didDrag, NSEvent.pressedMouseButtons == 0 else { return }
            self.onHoverTriggered?()
        }
        hoverWorkItem = work
        // 100ms crisp hover dwell: snappy pill-to-card response (card itself can be dragged to move the pill)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: work)
    }

    override func mouseExited(with event: NSEvent) {
        hoverWorkItem?.cancel()
        hoverWorkItem = nil
        isHovered = false
        if !isMouseDown { NSCursor.arrow.set() }
    }

    override func mouseDown(with event: NSEvent) {
        isMouseDown = true
        hoverWorkItem?.cancel()
        hoverWorkItem = nil
        dragStartPoint = NSEvent.mouseLocation
        didDrag = false
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        let cur = NSEvent.mouseLocation
        if hypot(cur.x - dragStartPoint.x, cur.y - dragStartPoint.y) > 3 {
            didDrag = true
            NSCursor.closedHand.set()
            onDragged?(cur)
        }
    }

    override func mouseUp(with event: NSEvent) {
        isMouseDown = false
        NSCursor.arrow.set()
        if didDrag {
            didDrag = false
            onDragEnded?(NSEvent.mouseLocation)
        } else {
            onClicked?()
        }
    }
}
