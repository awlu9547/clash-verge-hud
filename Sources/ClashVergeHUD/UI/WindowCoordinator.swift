import AppKit
import SwiftUI
import Carbon
import Combine
import UserNotifications

// MARK: - Pure Card-to-Pill Dock Anchor Calculator (Unit-Tested)

struct PillDockAnchor: Equatable, Sendable {
    let dockedLeft: Bool
    let centerYRatio: CGFloat
}

enum CardDragAnchorCalculator {
    static func computeAnchor(
        cardFrame: NSRect,
        screenFrame: NSRect,
        visibleFrame: NSRect,
        pillHeight: CGFloat = 30
    ) -> PillDockAnchor {
        let dockedLeft = cardFrame.midX < screenFrame.midX
        let usableSpan = max(1, visibleFrame.height - pillHeight)
        let minPillY = visibleFrame.minY + 18
        let maxPillY = max(minPillY, visibleFrame.maxY - pillHeight - 18)

        let targetPillY: CGFloat
        if cardFrame.maxY >= visibleFrame.maxY - 16 {
            targetPillY = maxPillY
        } else if cardFrame.minY <= visibleFrame.minY + 16 {
            targetPillY = minPillY
        } else {
            targetPillY = max(minPillY, min(maxPillY, cardFrame.midY - pillHeight / 2.0))
        }

        let ratio = min(1.0, max(0.0, (targetPillY - visibleFrame.minY) / usableSpan))
        return PillDockAnchor(dockedLeft: dockedLeft, centerYRatio: ratio)
    }
}

// MARK: - Borderless Floating Panel (Unconstrained Off-Screen Slide + Smooth Card Drag)

final class FloatingGlassPanel: NSPanel {
    var onEscapePressed: (() -> Void)?
    var allowsCardDrag: Bool = false
    var onCardDragBegan: (() -> Void)?
    var onCardDragged: ((NSRect) -> Void)?
    var onCardDragEnded: ((NSRect) -> Void)?

    private let dragThreshold: CGFloat = 4.0

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Prevent macOS AppKit from clamping off-screen slide windows at screen edge
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }

    override func sendEvent(_ event: NSEvent) {
        guard allowsCardDrag, event.type == .leftMouseDown else {
            super.sendEvent(event)
            return
        }

        let hitView = contentView?.hitTest(event.locationInWindow)
        if Self.shouldBypassCardDrag(hitView: hitView) {
            super.sendEvent(event)
            return
        }

        let startMouse = NSEvent.mouseLocation
        let startOrigin = self.frame.origin
        var didStartWindowDrag = false
        var finishedCleanly = false
        defer {
            if didStartWindowDrag && !finishedCleanly {
                NSCursor.arrow.set()
                onCardDragEnded?(self.frame)
            }
        }

        while let next = self.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) {
            switch next.type {
            case .leftMouseDragged:
                let curMouse = NSEvent.mouseLocation
                let dx = curMouse.x - startMouse.x
                let dy = curMouse.y - startMouse.y
                if !didStartWindowDrag {
                    guard hypot(dx, dy) > dragThreshold else { continue }
                    didStartWindowDrag = true
                    NSAnimationContext.beginGrouping()
                    NSAnimationContext.current.duration = 0
                    self.animator().setFrame(self.frame, display: false)
                    NSAnimationContext.endGrouping()
                    NSCursor.closedHand.set()
                    onCardDragBegan?()
                }
                let rawOrigin = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
                let clampedOrigin = Self.clampCardOrigin(rawOrigin, size: self.frame.size, mouseLocation: curMouse)
                self.setFrameOrigin(clampedOrigin)
                onCardDragged?(self.frame)

            case .leftMouseUp:
                finishedCleanly = true
                if didStartWindowDrag {
                    NSCursor.arrow.set()
                    onCardDragEnded?(self.frame)
                } else {
                    NSApp.postEvent(next, atStart: true)
                    super.sendEvent(event)
                }
                return

            case .keyDown:
                if next.keyCode == 53 {
                    finishedCleanly = true
                    if didStartWindowDrag {
                        NSCursor.arrow.set()
                        onCardDragEnded?(self.frame)
                    }
                    return
                }

            default:
                break
            }
        }
    }

    private static func shouldBypassCardDrag(hitView: NSView?) -> Bool {
        var cur = hitView
        while let v = cur {
            if v is NSControl || v is NSTextView || v is NSScroller {
                return true
            }
            cur = v.superview
        }
        return false
    }

    private static func clampCardOrigin(_ origin: NSPoint, size: NSSize, mouseLocation: NSPoint) -> NSPoint {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
                ?? NSScreen.main
                ?? NSScreen.screens.first else {
            return origin
        }
        let vf = screen.visibleFrame
        let sf = screen.frame
        let minX = sf.minX + 6
        let maxX = max(minX, sf.maxX - size.width - 6)
        let minY = vf.minY + 6
        let maxY = max(minY, vf.maxY - size.height - 6)
        return NSPoint(
            x: min(maxX, max(minX, origin.x)),
            y: min(maxY, max(minY, origin.y))
        )
    }
}

// MARK: - 3-State Window Coordinator: [0] Micro-Pill -> [1] Hover Peek Card -> [2] Full Drawer

@MainActor
final class WindowCoordinator: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private enum DisplayStage {
        case collapsedPill
        case peekCard
        case fullDrawer
    }

    private let demoOptions: DemoLaunchOptions
    private var store: TrafficMonitorStore!
    private var handlePanel: FloatingGlassPanel!
    private var handleState = EdgeHandleState()
    private var peekPanel: FloatingGlassPanel!
    private var drawerPanel: FloatingGlassPanel!

    init(demoOptions: DemoLaunchOptions = .disabled) {
        self.demoOptions = demoOptions
        super.init()
    }

    private var stage: DisplayStage = .collapsedPill
    private var stageGeneration: Int = 0
    private var isDraggingPill: Bool = false
    private var isDraggingCard: Bool = false
    private var didRepositionActiveCard: Bool = false
    private var preferredDockScreen: NSScreen? = nil
    private var isMenuTracking: Bool = false
    private var isPinned: Bool = false
    private var selectedLaneFilter: RouteLane? = nil

    private var watchTimer: Timer?
    private var mouseOutsideSince: Date?
    private var lastTextEditDate: Date = .distantPast
    private var ignoreHoverUntil: Date = .distantPast
    private var suppressAutoCollapseUntil: Date = .distantPast
    private var activeTargetFrame: NSRect = .zero

    private var handleCenterYRatio: CGFloat = {
        if UserDefaults.standard.object(forKey: "cvh_pill_y_ratio") != nil {
            return CGFloat(UserDefaults.standard.double(forKey: "cvh_pill_y_ratio"))
        }
        return 0.14
    }()
    private var dockedLeft: Bool = UserDefaults.standard.bool(forKey: "cvh_docked_left")
    private var lastExternalAppName: String = ""
    private var globalClickMonitor: Any?
    private var globalMoveMonitor: Any?
    private var pillHoverWorkItem: DispatchWorkItem?
    private var hotKeyRef: EventHotKeyRef?
    private var cancellables = Set<AnyCancellable>()

    private let pillWidth: CGFloat = 84
    private let pillHeight: CGFloat = 30
    private let peekWidth: CGFloat = 296
    private let peekHeight: CGFloat = 158
    private let drawerWidth: CGFloat = 416
    private let drawerHeight: CGFloat = 632

    private var notificationsSupported: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        handleState.dockedLeft = dockedLeft

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let name = app.localizedName,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
            Task { @MainActor in
                self?.lastExternalAppName = name
                self?.refreshCollapsedPillPresentation(animated: true)
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshCollapsedPillPresentation(animated: true)
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.store?.handleSystemWake()
                self?.repositionVisiblePanelsAfterDisplayChange()
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.repositionVisiblePanelsAfterDisplayChange()
            }
        }
        if let front = NSWorkspace.shared.frontmostApplication?.localizedName {
            lastExternalAppName = front
        }

        store = TrafficMonitorStore(demoOptions: demoOptions)
        store.onAlertTriggered = { [weak self] title, body, isCritical in
            self?.sendNotification(title: title, body: body, isCritical: isCritical)
        }

        if !demoOptions.enabled {
            setupNotifications()
        }
        setupMenuTrackingObservers()
        setupTextEditObservers()
        setupMicroPillPanel()
        setupPeekCardPanel()
        setupGlassDrawerPanel()
        if !demoOptions.enabled {
            registerGlobalHotKey()
        }
        observeStateUpdates()

        positionHandlePanel()
        refreshCollapsedPillPresentation(animated: false)
        installOutsideClickMonitor()

        if demoOptions.enabled {
            if demoOptions.pinned {
                isPinned = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self else { return }
                switch self.demoOptions.initialStage {
                case .pill:
                    break
                case .peek:
                    self.isPinned = true
                    self.showPeekCard()
                case .drawer, .nodes, .sim, .rules, .settings:
                    self.isPinned = true
                    self.expandToFullDrawer(activateKey: false)
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.shutdown()
        if let m = globalClickMonitor { NSEvent.removeMonitor(m) }
        if let m = globalMoveMonitor { NSEvent.removeMonitor(m) }
        if let hk = hotKeyRef { UnregisterEventHotKey(hk) }
    }

    // MARK: - Native Hardware-Composited Liquid Glass Wrapper

    /// Uses dynamic ObjC lookup so SwiftPM builds cleanly on macOS 15 SDK (GitHub Actions `macos-15`)
    /// while still activating hardware `NSGlassEffectView` automatically at runtime on macOS 26+.
    static func makeGlassContainer(hosting: NSView, width: CGFloat, height: CGFloat, radius: CGFloat) -> NSView {
        if #available(macOS 26.0, *),
           let glassType = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassType.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
            if glass.responds(to: NSSelectorFromString("setContentView:")) {
                if glass.responds(to: NSSelectorFromString("setStyle:")) {
                    glass.setValue(0, forKey: "style")
                }
                if glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
                    glass.setValue(radius, forKey: "cornerRadius")
                }
                if glass.responds(to: NSSelectorFromString("setTintColor:")) {
                    glass.setValue(NSColor.windowBackgroundColor.withAlphaComponent(0.38), forKey: "tintColor")
                }
                glass.setValue(hosting, forKey: "contentView")
                return glass
            }
        }
        let vfx = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        vfx.material = .popover
        vfx.blendingMode = .behindWindow
        vfx.state = .active
        vfx.wantsLayer = true
        vfx.layer?.cornerRadius = radius
        vfx.layer?.masksToBounds = true
        vfx.addSubview(hosting)
        return vfx
    }

    private func wrapInNativeGlass<V: View>(rootView: V, width: CGFloat, height: CGFloat, radius: CGFloat) -> NSView {
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        hosting.autoresizingMask = [.width, .height]
        return Self.makeGlassContainer(hosting: hosting, width: width, height: height, radius: radius)
    }

    private func makeFloatingPanel(width: CGFloat, height: CGFloat) -> FloatingGlassPanel {
        let panel = FloatingGlassPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = false
        panel.onEscapePressed = { [weak self] in
            self?.collapseToPill()
        }
        return panel
    }

    private func setupMicroPillPanel() {
        let panel = makeFloatingPanel(width: pillWidth, height: pillHeight)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.becomesKeyOnlyIfNeeded = false
        panel.acceptsMouseMovedEvents = true

        let glass = wrapInNativeGlass(
            rootView: MicroPillBadgeView(state: handleState),
            width: pillWidth,
            height: pillHeight,
            radius: pillHeight / 2.0
        )

        let eventContainer = MicroPillEventView(frame: NSRect(x: 0, y: 0, width: pillWidth, height: pillHeight))
        eventContainer.autoresizingMask = [.width, .height]
        eventContainer.addSubview(glass)
        eventContainer.onHoverTriggered = { [weak self] in
            guard let self, self.handlePanel.isVisible, !self.isDraggingPill, NSEvent.pressedMouseButtons == 0, Date() >= self.ignoreHoverUntil else { return }
            self.showPeekCard()
        }
        eventContainer.onDragBegan = { [weak self] in
            self?.isDraggingPill = true
            self?.pillHoverWorkItem?.cancel()
            self?.pillHoverWorkItem = nil
        }
        eventContainer.onClicked = { [weak self] in
            self?.isDraggingPill = false
            self?.selectedLaneFilter = nil
            self?.expandToFullDrawer(activateKey: false)
        }
        eventContainer.onDragged = { [weak self] mousePt in
            self?.dragHandle(to: mousePt, snap: false)
        }
        eventContainer.onDragEnded = { [weak self] mousePt in
            self?.dragHandle(to: mousePt, snap: true)
            self?.isDraggingPill = false
            self?.ignoreHoverUntil = Date().addingTimeInterval(0.45)
            self?.refreshCollapsedPillPresentation(animated: true)
        }

        panel.contentView = eventContainer
        self.handlePanel = panel
        installGlobalPillHoverFallback()
    }

    private func installGlobalPillHoverFallback() {
        globalMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self,
                      self.stage == .collapsedPill,
                      self.handlePanel.isVisible,
                      !self.isDraggingPill,
                      !self.isMenuTracking,
                      NSEvent.pressedMouseButtons == 0,
                      Date() >= self.ignoreHoverUntil else { return }
                let mouse = NSEvent.mouseLocation
                if self.handlePanel.frame.insetBy(dx: -2, dy: -2).contains(mouse) {
                    if self.pillHoverWorkItem == nil {
                        let work = DispatchWorkItem { [weak self] in
                            MainActor.assumeIsolated {
                                guard let self else { return }
                                self.pillHoverWorkItem = nil
                                if self.stage == .collapsedPill
                                    && self.handlePanel.isVisible
                                    && !self.isDraggingPill
                                    && !self.isMenuTracking
                                    && NSEvent.pressedMouseButtons == 0
                                    && self.handlePanel.frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) {
                                    self.showPeekCard()
                                }
                            }
                        }
                        self.pillHoverWorkItem = work
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: work)
                    }
                } else {
                    self.pillHoverWorkItem?.cancel()
                    self.pillHoverWorkItem = nil
                }
            }
        }
    }

    private func setupPeekCardPanel() {
        let panel = makeFloatingPanel(width: peekWidth, height: peekHeight)
        wireCardDragHandlers(for: panel)
        let peekView = PeekSummaryCardView(
            store: store,
            onExpandAll: { [weak self] in
                self?.selectedLaneFilter = nil
                self?.expandToFullDrawer(activateKey: false)
            },
            onExpandLane: { [weak self] lane in
                self?.selectedLaneFilter = lane
                self?.expandToFullDrawer(activateKey: false)
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        panel.contentView = wrapInNativeGlass(rootView: peekView, width: peekWidth, height: peekHeight, radius: 18)
        self.peekPanel = panel
    }

    private func setupGlassDrawerPanel() {
        let panel = makeFloatingPanel(width: drawerWidth, height: drawerHeight)
        wireCardDragHandlers(for: panel)
        let pinnedBinding = Binding<Bool>(
            get: { [weak self] in self?.isPinned ?? false },
            set: { [weak self] val in
                self?.isPinned = val
                if val { self?.mouseOutsideSince = nil }
            }
        )
        let filterBinding = Binding<RouteLane?>(
            get: { [weak self] in self?.selectedLaneFilter },
            set: { [weak self] val in self?.selectedLaneFilter = val }
        )
        let initialTab: Int = {
            switch demoOptions.initialStage {
            case .rules: return 1
            case .settings: return 2
            default: return 0
            }
        }()
        let initialSearch = (demoOptions.enabled && demoOptions.initialStage == .sim) ? "api.perplexity.ai" : ""
        let initialNodePicker = demoOptions.enabled && demoOptions.initialStage == .nodes
        let drawerView = MainDrawerView(
            store: store,
            isPinned: pinnedBinding,
            laneFilter: filterBinding,
            initialTab: initialTab,
            initialSearchText: initialSearch,
            initialNodePickerExpanded: initialNodePicker,
            onCollapse: { [weak self] in self?.collapseToPill() },
            onQuit: { NSApp.terminate(nil) }
        )
        panel.contentView = wrapInNativeGlass(rootView: drawerView, width: drawerWidth, height: drawerHeight, radius: 22)
        self.drawerPanel = panel
    }

    private func wireCardDragHandlers(for panel: FloatingGlassPanel) {
        panel.allowsCardDrag = true
        panel.onCardDragBegan = { [weak self] in
            guard let self else { return }
            self.isDraggingCard = true
            self.didRepositionActiveCard = true
            self.mouseOutsideSince = nil
        }
        panel.onCardDragged = { [weak self] newFrame in
            guard let self else { return }
            self.activeTargetFrame = newFrame
            self.mouseOutsideSince = nil
            self.syncPillAnchor(fromCardFrame: newFrame, persist: false)
        }
        panel.onCardDragEnded = { [weak self] finalFrame in
            guard let self else { return }
            self.isDraggingCard = false
            self.activeTargetFrame = finalFrame
            self.mouseOutsideSince = nil
            self.suppressAutoCollapseUntil = Date().addingTimeInterval(0.25)
            self.syncPillAnchor(fromCardFrame: finalFrame, persist: true)
        }
    }

    // MARK: - Positioning & Dragging

    private func screenContaining(point: NSPoint) -> NSScreen? {
        NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func activeScreen() -> NSScreen? {
        if let preferredDockScreen, NSScreen.screens.contains(preferredDockScreen) {
            return preferredDockScreen
        }
        return screenContaining(point: NSEvent.mouseLocation)
    }

    private func syncPillAnchor(fromCardFrame cardFrame: NSRect, persist: Bool) {
        let center = NSPoint(x: cardFrame.midX, y: cardFrame.midY)
        guard let screen = screenContaining(point: center) else { return }
        preferredDockScreen = screen

        let anchor = CardDragAnchorCalculator.computeAnchor(
            cardFrame: cardFrame,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            pillHeight: pillHeight
        )
        if dockedLeft != anchor.dockedLeft {
            dockedLeft = anchor.dockedLeft
            handleState.dockedLeft = anchor.dockedLeft
        }
        handleCenterYRatio = anchor.centerYRatio

        if persist && store?.isDemoMode != true {
            UserDefaults.standard.set(Double(handleCenterYRatio), forKey: "cvh_pill_y_ratio")
            UserDefaults.standard.set(dockedLeft, forKey: "cvh_docked_left")
        }
    }

    private func collapsedPillTargetOrigin(on screen: NSScreen, quietPeek: Bool) -> NSPoint {
        let vf = screen.visibleFrame
        let h = handlePanel.frame.height
        let w = handlePanel.frame.width
        let targetY = vf.minY + (vf.height - h) * handleCenterYRatio
        let clampedY = max(vf.minY + 18, min(vf.maxY - h - 18, targetY))
        let x: CGFloat
        if quietPeek {
            let exposedWidth: CGFloat = 16
            x = dockedLeft ? (screen.frame.minX - (w - exposedWidth)) : (screen.frame.maxX - exposedWidth)
        } else {
            x = dockedLeft ? (screen.frame.minX + 12) : (screen.frame.maxX - w - 12)
        }
        return NSPoint(x: x, y: clampedY)
    }

    private func positionHandlePanel() {
        guard let screen = activeScreen() else { return }
        if preferredDockScreen == nil || !NSScreen.screens.contains(preferredDockScreen!) {
            preferredDockScreen = screen
        }
        let quietPeek = store != nil && store.settings.quietEdgePeekingMode && handleState.alertMode == .none
        handlePanel.setFrameOrigin(collapsedPillTargetOrigin(on: screen, quietPeek: quietPeek))
    }

    private func repositionVisiblePanelsAfterDisplayChange() {
        if let preferred = preferredDockScreen, !NSScreen.screens.contains(preferred) {
            preferredDockScreen = nil
        }
        guard handlePanel != nil else { return }
        switch stage {
        case .collapsedPill:
            positionHandlePanel()
            refreshCollapsedPillPresentation(animated: false)
        case .peekCard, .fullDrawer:
            let panel: FloatingGlassPanel = (stage == .peekCard) ? peekPanel : drawerPanel
            guard let screen = screenContaining(point: NSPoint(x: panel.frame.midX, y: panel.frame.midY)) ?? activeScreen() else { return }
            preferredDockScreen = screen
            let sf = screen.frame
            let vf = screen.visibleFrame
            let size = panel.frame.size
            let minX = sf.minX + 6
            let maxX = max(minX, sf.maxX - size.width - 6)
            let minY = vf.minY + 6
            let maxY = max(minY, vf.maxY - size.height - 6)
            let clampedOrigin = NSPoint(
                x: min(maxX, max(minX, panel.frame.origin.x)),
                y: min(maxY, max(minY, panel.frame.origin.y))
            )
            let clampedFrame = NSRect(origin: clampedOrigin, size: size)
            activeTargetFrame = clampedFrame
            panel.setFrame(clampedFrame, display: true)
        }
    }

    private func isFrontmostAppFullScreen(on screen: NSScreen) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return false
        }
        let frontPID = front.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let sf = screen.frame
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid == frontPID,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let w = boundsDict["Width"] as? CGFloat,
                  let h = boundsDict["Height"] as? CGFloat else {
                continue
            }
            if w >= sf.width - 2 && h >= sf.height - 2 {
                return true
            }
        }
        return false
    }

    private func refreshCollapsedPillPresentation(animated: Bool) {
        guard stage == .collapsedPill, !isDraggingPill, handlePanel != nil, store != nil else { return }
        guard let screen = activeScreen() else { return }

        let shouldHideFullScreen = store.settings.hidePillInFullScreen
            && !handleState.alertMode.isCritical
            && isFrontmostAppFullScreen(on: screen)

        if shouldHideFullScreen {
            pillHoverWorkItem?.cancel()
            pillHoverWorkItem = nil
            handlePanel.orderOut(nil)
            return
        }

        let quietPeek = store.settings.quietEdgePeekingMode && handleState.alertMode == .none
        let targetOrigin = collapsedPillTargetOrigin(on: screen, quietPeek: quietPeek)
        let targetAlpha: CGFloat = quietPeek ? 0.42 : (handleState.alertMode.isCritical ? 0.96 : 0.82)
        let targetFrame = NSRect(origin: targetOrigin, size: handlePanel.frame.size)

        if !handlePanel.isVisible {
            handlePanel.setFrame(targetFrame, display: false)
            handlePanel.alphaValue = targetAlpha
            handlePanel.orderFrontRegardless()
            return
        }

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                handlePanel.animator().setFrame(targetFrame, display: true)
                handlePanel.animator().alphaValue = targetAlpha
            }
        } else {
            handlePanel.setFrame(targetFrame, display: true)
            handlePanel.alphaValue = targetAlpha
        }
    }

    private func dragHandle(to mousePt: NSPoint, snap: Bool) {
        guard let screen = screenContaining(point: mousePt) else { return }
        preferredDockScreen = screen
        let vf = screen.visibleFrame
        let h = handlePanel.frame.height
        let w = handlePanel.frame.width
        let nextY = max(vf.minY + 18, min(vf.maxY - h - 18, mousePt.y - h / 2))
        let shouldDockLeft = mousePt.x < screen.frame.midX
        if dockedLeft != shouldDockLeft {
            dockedLeft = shouldDockLeft
            handleState.dockedLeft = shouldDockLeft
        }
        let x = dockedLeft ? (screen.frame.minX + 12) : (screen.frame.maxX - w - 12)
        handlePanel.setFrameOrigin(NSPoint(x: x, y: nextY))
        if vf.height > h {
            handleCenterYRatio = (nextY - vf.minY) / (vf.height - h)
        }
        if snap && store?.isDemoMode != true {
            UserDefaults.standard.set(Double(handleCenterYRatio), forKey: "cvh_pill_y_ratio")
            UserDefaults.standard.set(dockedLeft, forKey: "cvh_docked_left")
        }
    }

    // MARK: - 120Hz Horizontal Slide Transitions

    func toggleFromHotKey() {
        if stage == .collapsedPill {
            selectedLaneFilter = nil
            expandToFullDrawer(activateKey: true)
        } else {
            collapseToPill()
        }
    }

    func showPeekCard() {
        guard stage == .collapsedPill else { return }
        guard let screen = activeScreen() else { return }
        stage = .peekCard
        stageGeneration += 1
        didRepositionActiveCard = false
        mouseOutsideSince = nil
        store.setDrawerVisible(true, previousFrontmostApp: lastExternalAppName)

        preferredDockScreen = screen
        let vf = screen.visibleFrame
        let handleMidY = handlePanel.frame.midY
        let targetY = max(vf.minY + 14, min(vf.maxY - peekHeight - 14, handleMidY - peekHeight / 2.0))
        let onScreenX = dockedLeft ? (screen.frame.minX + 12) : (screen.frame.maxX - peekWidth - 12)
        let offScreenX = dockedLeft ? (screen.frame.minX - peekWidth - 16) : (screen.frame.maxX + 16)

        activeTargetFrame = NSRect(x: onScreenX, y: targetY, width: peekWidth, height: peekHeight)
        suppressAutoCollapseUntil = Date().addingTimeInterval(0.32)

        peekPanel.setFrame(NSRect(x: offScreenX, y: targetY, width: peekWidth, height: peekHeight), display: false)
        peekPanel.alphaValue = 1.0
        handlePanel.orderOut(nil)
        peekPanel.orderFrontRegardless()

        let endFrame = NSRect(x: onScreenX, y: targetY, width: peekWidth, height: peekHeight)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduceMotion ? 0.08 : 0.15
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.30, 1.0)
            peekPanel.animator().setFrame(endFrame, display: true)
        }

        startWatchdog()
    }

    func expandToFullDrawer(activateKey: Bool) {
        guard stage != .fullDrawer else { return }
        let fromPeek = (stage == .peekCard)
        let peekWasDragged = fromPeek && didRepositionActiveCard
        didRepositionActiveCard = false

        let refFrame = fromPeek ? peekPanel.frame : handlePanel.frame
        let resolvedScreen: NSScreen? = fromPeek
            ? (screenContaining(point: NSPoint(x: refFrame.midX, y: refFrame.midY)) ?? activeScreen())
            : activeScreen()
        guard let screen = resolvedScreen else { return }

        stage = .fullDrawer
        stageGeneration += 1
        mouseOutsideSince = nil
        store.setDrawerVisible(true, previousFrontmostApp: lastExternalAppName)

        preferredDockScreen = screen
        let vf = screen.visibleFrame
        let anchorMidY = refFrame.midY
        let targetY = max(vf.minY + 14, min(vf.maxY - drawerHeight - 14, anchorMidY - drawerHeight / 2.0))

        let onScreenX: CGFloat
        if peekWasDragged {
            let nearLeft = (peekPanel.frame.minX - screen.frame.minX) < 60
            let nearRight = (screen.frame.maxX - peekPanel.frame.maxX) < 60
            if nearLeft || nearRight {
                onScreenX = dockedLeft ? (screen.frame.minX + 12) : (screen.frame.maxX - drawerWidth - 12)
            } else {
                let centeredX = peekPanel.frame.midX - drawerWidth / 2.0
                onScreenX = max(screen.frame.minX + 12, min(screen.frame.maxX - drawerWidth - 12, centeredX))
            }
        } else {
            onScreenX = dockedLeft ? (screen.frame.minX + 12) : (screen.frame.maxX - drawerWidth - 12)
        }
        let startX = dockedLeft
            ? (fromPeek ? onScreenX - 32 : screen.frame.minX - drawerWidth - 16)
            : (fromPeek ? onScreenX + 32 : screen.frame.maxX + 16)

        activeTargetFrame = NSRect(x: onScreenX, y: targetY, width: drawerWidth, height: drawerHeight)
        suppressAutoCollapseUntil = Date().addingTimeInterval(0.35)

        drawerPanel.setFrame(NSRect(x: startX, y: targetY, width: drawerWidth, height: drawerHeight), display: false)
        drawerPanel.alphaValue = fromPeek ? 0.30 : 1.0

        handlePanel.orderOut(nil)
        peekPanel.orderOut(nil)

        if activateKey {
            drawerPanel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            drawerPanel.orderFrontRegardless()
        }

        let endFrame = NSRect(x: onScreenX, y: targetY, width: drawerWidth, height: drawerHeight)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduceMotion ? 0.10 : 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 1.0, 0.28, 1.0)
            drawerPanel.animator().setFrame(endFrame, display: true)
            drawerPanel.animator().alphaValue = 1.0
        }

        startWatchdog()
    }

    func collapseToPill() {
        guard stage != .collapsedPill else { return }
        let activePanel: NSPanel = (stage == .peekCard) ? peekPanel : drawerPanel
        if didRepositionActiveCard {
            syncPillAnchor(fromCardFrame: activePanel.frame, persist: true)
        }
        didRepositionActiveCard = false
        isDraggingCard = false

        let w = activePanel.frame.width
        stage = .collapsedPill
        stageGeneration += 1
        let gen = stageGeneration
        stopWatchdog()
        ignoreHoverUntil = Date().addingTimeInterval(0.28)
        store.setDrawerVisible(false)

        guard let screen = screenContaining(point: NSPoint(x: activePanel.frame.midX, y: activePanel.frame.midY)) ?? activeScreen() else {
            peekPanel.orderOut(nil)
            drawerPanel.orderOut(nil)
            return
        }
        preferredDockScreen = screen
        let offScreenX = dockedLeft ? (screen.frame.minX - w - 20) : (screen.frame.maxX + 20)
        let targetY = activePanel.frame.origin.y
        let offScreenFrame = NSRect(x: offScreenX, y: targetY, width: w, height: activePanel.frame.height)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration = reduceMotion ? 0.08 : 0.17

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.0, 0.20, 1.0)
            activePanel.animator().setFrame(offScreenFrame, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.stage == .collapsedPill, self.stageGeneration == gen else { return }
                self.peekPanel.orderOut(nil)
                self.drawerPanel.orderOut(nil)
                self.positionHandlePanel()
                self.refreshCollapsedPillPresentation(animated: false)
            }
        })
    }

    // MARK: - Menu Tracking (Prevent Auto-Collapse While Dropdown Menu Is Open)

    private func setupMenuTrackingObservers() {
        NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isMenuTracking = true
                self?.mouseOutsideSince = nil
                self?.pillHoverWorkItem?.cancel()
                self?.pillHoverWorkItem = nil
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isMenuTracking = false
                self?.mouseOutsideSince = nil
                self?.suppressAutoCollapseUntil = Date().addingTimeInterval(0.35)
                self?.ignoreHoverUntil = Date().addingTimeInterval(0.35)
            }
        }
    }

    private func setupTextEditObservers() {
        let names: [Notification.Name] = [NSText.didBeginEditingNotification, NSText.didChangeNotification]
        for name in names {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleDrawerTextEdit(_:)),
                name: name,
                object: nil
            )
        }
    }

    @objc private func handleDrawerTextEdit(_ note: Notification) {
        guard (note.object as? NSView)?.window === drawerPanel else { return }
        lastTextEditDate = Date()
        mouseOutsideSince = nil
    }

    // MARK: - Auto-Retract & Outside Click Watchdog

    private func startWatchdog() {
        watchTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkWatchdogTick()
            }
        }
        timer.tolerance = 0.015
        watchTimer = timer
    }

    private func stopWatchdog() {
        watchTimer?.invalidate()
        watchTimer = nil
        mouseOutsideSince = nil
    }

    private func activeInteractiveZone() -> NSRect {
        var zone = activeTargetFrame.insetBy(dx: -14, dy: -14)
        guard let screen = screenContaining(point: NSPoint(x: activeTargetFrame.midX, y: activeTargetFrame.midY)) else {
            return zone
        }
        // Only bridge the margin corridor to the screen bezel when the card is actually near that bezel
        if dockedLeft && (zone.minX - screen.frame.minX) <= 32 {
            let maxX = zone.maxX
            zone.origin.x = screen.frame.minX - 4
            zone.size.width = maxX - zone.origin.x
        } else if !dockedLeft && (screen.frame.maxX - zone.maxX) <= 32 {
            zone.size.width = (screen.frame.maxX + 4) - zone.origin.x
        }
        return zone
    }

    private func checkWatchdogTick() {
        guard stage != .collapsedPill else {
            stopWatchdog()
            return
        }
        if isDraggingCard || isDraggingPill {
            mouseOutsideSince = nil
            return
        }
        if (stage == .fullDrawer || (demoOptions.enabled && stage == .peekCard)) && isPinned {
            mouseOutsideSince = nil
            return
        }
        if stage == .fullDrawer && drawerPanel.isKeyWindow && (drawerPanel.firstResponder is NSTextView) {
            if Date().timeIntervalSince(lastTextEditDate) < 3.0 {
                mouseOutsideSince = nil
                return
            }
            if !activeInteractiveZone().contains(NSEvent.mouseLocation) {
                drawerPanel.makeFirstResponder(nil)
            }
        }
        if isMenuTracking || Date() < suppressAutoCollapseUntil {
            mouseOutsideSince = nil
            return
        }

        let mouse = NSEvent.mouseLocation
        if activeInteractiveZone().contains(mouse) {
            mouseOutsideSince = nil
            return
        }

        let grace: TimeInterval = (stage == .peekCard) ? 0.18 : 0.60
        if let since = mouseOutsideSince {
            if Date().timeIntervalSince(since) >= grace {
                collapseToPill()
            }
        } else {
            mouseOutsideSince = Date()
        }
    }

    private func installOutsideClickMonitor() {
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.stage != .collapsedPill else { return }
                if self.isDraggingCard || self.isDraggingPill { return }
                if (self.stage == .fullDrawer || (self.demoOptions.enabled && self.stage == .peekCard)) && self.isPinned { return }
                if self.isMenuTracking || Date() < self.suppressAutoCollapseUntil { return }
                let loc = NSEvent.mouseLocation
                if !self.activeTargetFrame.contains(loc) {
                    self.collapseToPill()
                }
            }
        }
    }

    // MARK: - Live Quota & Alert Sync onto Micro-Pill

    private func observeStateUpdates() {
        let primary = Publishers.CombineLatest4(
            store.$activeLeakItem,
            store.$quota,
            store.$quotaGuardStatus,
            store.$spikingAppBytes
        )
        Publishers.CombineLatest3(primary, store.$isStaticIPUnhealthy, store.$settings)
            .receive(on: RunLoop.main)
            .sink { [weak self] tuple, staticUnhealthy, _ in
                guard let self else { return }
                let (leak, quota, quotaStatus, spikes) = tuple
                self.handleState.isChinese = L10n.isChinese
                let gb = quota.remainingGB
                if quota.totalBytes > 0 {
                    self.handleState.quotaShortText = gb >= 100 ? "\(Int(round(gb)))G" : String(format: "%.1fG", gb)
                } else {
                    self.handleState.quotaShortText = "HUD"
                }
                if leak != nil {
                    self.handleState.alertMode = .leakRed
                } else if staticUnhealthy {
                    self.handleState.alertMode = .staticDownRed
                } else if quotaStatus.hasWarning || !spikes.isEmpty {
                    self.handleState.alertMode = .quotaAmber
                } else {
                    self.handleState.alertMode = .none
                }
                self.refreshCollapsedPillPresentation(animated: true)
            }
            .store(in: &cancellables)
    }

    // MARK: - Global Hotkey ⌥⇧G

    private func registerGlobalHotKey() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            guard let userData else { return noErr }
            let coordinator = Unmanaged<WindowCoordinator>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                coordinator.toggleFromHotKey()
            }
            return noErr
        }, 1, &eventSpec, selfPtr, nil)

        let hotKeyID = EventHotKeyID(signature: OSType(0x43564844), id: 1)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_G),
            UInt32(optionKey | shiftKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    // MARK: - Native macOS Notifications

    private func setupNotifications() {
        guard notificationsSupported else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendNotification(title: String, body: String, isCritical: Bool) {
        guard notificationsSupported else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            self.selectedLaneFilter = nil
            self.expandToFullDrawer(activateKey: true)
        }
        completionHandler()
    }
}
