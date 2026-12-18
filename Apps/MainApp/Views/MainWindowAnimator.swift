import AppKit
import QuartzCore
import SwiftUI

enum HomeLayout {
    static let compactWidth: CGFloat = 340
    static let defaultExpandedWidth: CGFloat = 960
    static let expandedMinWidth: CGFloat = 840
    static let minHeight: CGFloat = 560

    static var defaultDrawerWidth: CGFloat {
        defaultExpandedWidth - compactWidth
    }
}

/// Evaluates a 2D cubic-bezier timing curve (identical to CSS/CoreAnimation timing functions).
private struct CubicBezierCurve: Sendable {
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double

    /// Crisp launch with velvety ease-out landing (drawer pulling out).
    static let expand = CubicBezierCurve(x1: 0.22, y1: 0.78, x2: 0.22, y2: 1.0)
    /// Smooth decisive glide back underneath the hero panel (drawer tucking in).
    static let collapse = CubicBezierCurve(x1: 0.30, y1: 0.12, x2: 0.20, y2: 1.0)

    func evaluate(_ progress: Double) -> Double {
        let clamped = min(1.0, max(0.0, progress))
        if clamped <= 0 { return 0 }
        if clamped >= 1 { return 1 }

        // Solve x(t) = clamped via Newton-Raphson with bisection fallback.
        var t = clamped
        for _ in 0..<6 {
            let xErr = sampleX(t) - clamped
            if abs(xErr) < 1e-6 { break }
            let dx = sampleDerivativeX(t)
            if abs(dx) < 1e-6 { break }
            t -= xErr / dx
            t = min(1.0, max(0.0, t))
        }

        if abs(sampleX(t) - clamped) > 1e-5 {
            var lo = 0.0
            var hi = 1.0
            t = clamped
            for _ in 0..<12 {
                let x = sampleX(t)
                if x < clamped {
                    lo = t
                } else {
                    hi = t
                }
                t = 0.5 * (lo + hi)
            }
        }

        return sampleY(t)
    }

    private func sampleX(_ t: Double) -> Double {
        let u = 1.0 - t
        return 3.0 * u * u * t * x1 + 3.0 * u * t * t * x2 + t * t * t
    }

    private func sampleDerivativeX(_ t: Double) -> Double {
        let u = 1.0 - t
        return 3.0 * u * u * x1 + 6.0 * u * t * (x2 - x1) + 3.0 * t * t * (1.0 - x2)
    }

    private func sampleY(_ t: Double) -> Double {
        let u = 1.0 - t
        return 3.0 * u * u * t * y1 + 3.0 * u * t * t * y2 + t * t * t
    }
}

/// Non-retaining target proxy for CADisplayLink on macOS 14+.
@MainActor
private final class DisplayLinkProxy: NSObject {
    private let onTick: @MainActor () -> Void

    init(onTick: @escaping @MainActor () -> Void) {
        self.onTick = onTick
    }

    @objc func step() {
        onTick()
    }
}

/// Drives silky-smooth, display-synced NSWindow width transitions between compact and expanded modes
/// while keeping the left hero panel stationary and the right tool drawer pinned to the trailing edge.
@MainActor
final class MainWindowAnimator: ObservableObject {
    @Published private(set) var isAnimating: Bool = false
    @Published private(set) var isDrawerMounted: Bool = true
    @Published private(set) var drawerReferenceWidth: CGFloat = HomeLayout.defaultDrawerWidth
    @Published private(set) var isFullScreen: Bool = false
    @Published private(set) var settledCompact: Bool = false

    /// Width bounds kept strictly in sync with AppKit window constraints so SwiftUI's NSHostingView
    /// never fights or clamps an in-flight NSWindow resize animation.
    var swiftUIMinWidth: CGFloat {
        if isAnimating || settledCompact || isFullScreen {
            return HomeLayout.compactWidth
        }
        return HomeLayout.expandedMinWidth
    }

    var swiftUIMaxWidth: CGFloat {
        if isAnimating || !settledCompact || isFullScreen {
            return .infinity
        }
        return HomeLayout.compactWidth
    }

    private weak var window: NSWindow?
    private var lastExpandedWidth: CGFloat = HomeLayout.defaultExpandedWidth
    private var hasInitializedWindow: Bool = false

    // Active animation state
    private var startFrame: NSRect = .zero
    private var targetFrame: NSRect = .zero
    private var startTime: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0.34
    private var activeCurve: CubicBezierCurve = .expand
    private var targetIsCompact: Bool = false

    // Display-synced tick drivers
    private var displayLinkObject: AnyObject?
    private var fallbackTimer: Timer?
    nonisolated(unsafe) private var notificationObservers: [NSObjectProtocol] = []

    deinit {
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func attach(window: NSWindow, isCompact: Bool) {
        guard self.window !== window else { return }
        stopAnimationDriver()
        removeObservers()

        self.window = window
        self.settledCompact = isCompact
        self.isDrawerMounted = !isCompact
        self.isFullScreen = window.styleMask.contains(.fullScreen)

        if !hasInitializedWindow {
            hasInitializedWindow = true
            if !isCompact, window.frame.width >= HomeLayout.expandedMinWidth {
                lastExpandedWidth = window.frame.width
                drawerReferenceWidth = max(
                    HomeLayout.expandedMinWidth - HomeLayout.compactWidth,
                    window.frame.width - HomeLayout.compactWidth
                )
            }
            if isCompact, !window.styleMask.contains(.fullScreen), window.frame.width > HomeLayout.compactWidth + 0.5 {
                // The compact layout can be restored from the last session: open at that width
                // instead of leaving an empty area beside the hero panel.
                relaxWindowConstraints(window: window)
                var frame = window.frame
                frame.size.width = HomeLayout.compactWidth
                window.setFrame(frame, display: true, animate: false)
            }
            applyWindowConstraints(window: window, isCompact: isCompact)
        }

        let resizeObs = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWindowDidResize()
            }
        }

        let enterFSObs = NotificationCenter.default.addObserver(
            forName: NSWindow.didEnterFullScreenNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isFullScreen = true
            }
        }

        let exitFSObs = NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let win = self.window else { return }
                self.isFullScreen = false
                self.applyWindowConstraints(window: win, isCompact: self.settledCompact)
            }
        }

        let closeObs = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stopAnimationDriver()
            }
        }

        notificationObservers = [resizeObs, enterFSObs, exitFSObs, closeObs]
    }

    /// Smoothly animates the main NSWindow between compact and expanded widths.
    func setCompact(_ compact: Bool, animated: Bool) {
        settledCompact = compact

        guard let window else {
            isDrawerMounted = !compact
            return
        }

        // In macOS Full Screen, NSWindow frame cannot be resized; update state cleanly.
        if window.styleMask.contains(.fullScreen) {
            isFullScreen = true
            stopAnimationDriver()
            isAnimating = false
            isDrawerMounted = !compact
            return
        }

        let currentFrame = window.frame

        if compact {
            // Remember user's expanded width only if we're starting from a genuinely expanded state.
            if !isAnimating && currentFrame.width >= HomeLayout.expandedMinWidth - 1 {
                lastExpandedWidth = currentFrame.width
            }
            let rightWidth = max(
                HomeLayout.expandedMinWidth - HomeLayout.compactWidth,
                lastExpandedWidth - HomeLayout.compactWidth
            )
            drawerReferenceWidth = rightWidth
            // Keep the right drawer mounted during collapse so it glides smoothly under the left panel.
            isDrawerMounted = true
        } else {
            let desiredExpandedWidth = max(HomeLayout.expandedMinWidth, lastExpandedWidth)
            drawerReferenceWidth = max(
                HomeLayout.expandedMinWidth - HomeLayout.compactWidth,
                desiredExpandedWidth - HomeLayout.compactWidth
            )
            isDrawerMounted = true
        }

        let computedTarget = computeTargetFrame(for: window, compact: compact)
        let widthDelta = abs(computedTarget.width - currentFrame.width)

        if !animated || widthDelta < 1.0 {
            stopAnimationDriver()
            isAnimating = false
            relaxWindowConstraints(window: window)
            if widthDelta >= 0.5 {
                window.setFrame(computedTarget, display: true, animate: false)
            }
            applyWindowConstraints(window: window, isCompact: compact)
            isDrawerMounted = !compact
            return
        }

        // Prepare window for unconstrained smooth interpolation across [compactWidth ... expandedWidth].
        relaxWindowConstraints(window: window)

        let fullTravel = max(1.0, lastExpandedWidth - HomeLayout.compactWidth)
        let travelRatio = min(1.0, max(0.35, widthDelta / fullTravel))
        let baseDuration: CFTimeInterval = compact ? 0.32 : 0.35

        startFrame = currentFrame
        targetFrame = computedTarget
        startTime = CACurrentMediaTime()
        duration = baseDuration * Double(travelRatio)
        activeCurve = compact ? .collapse : .expand
        targetIsCompact = compact
        isAnimating = true

        startAnimationDriver(for: window)
    }

    // MARK: - Frame Calculation & Constraints

    private func computeTargetFrame(for window: NSWindow, compact: Bool) -> NSRect {
        let current = window.frame
        if compact {
            return NSRect(
                x: current.origin.x,
                y: current.origin.y,
                width: HomeLayout.compactWidth,
                height: current.height
            )
        }

        var targetWidth = max(HomeLayout.expandedMinWidth, lastExpandedWidth)
        var targetX = current.origin.x

        if let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            targetWidth = min(targetWidth, visibleFrame.width)
            if targetX + targetWidth > visibleFrame.maxX {
                targetX = max(visibleFrame.minX, visibleFrame.maxX - targetWidth)
            }
        }

        return NSRect(
            x: targetX,
            y: current.origin.y,
            width: targetWidth,
            height: current.height
        )
    }

    private func relaxWindowConstraints(window: NSWindow) {
        let relaxedMin = NSSize(width: HomeLayout.compactWidth, height: HomeLayout.minHeight)
        let relaxedMax = NSSize(width: 10000, height: 10000)
        window.contentMinSize = relaxedMin
        window.minSize = relaxedMin
        window.contentMaxSize = relaxedMax
        window.maxSize = relaxedMax
    }

    private func applyWindowConstraints(window: NSWindow, isCompact: Bool) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        if isCompact {
            let minSize = NSSize(width: HomeLayout.compactWidth, height: HomeLayout.minHeight)
            let maxSize = NSSize(width: HomeLayout.compactWidth, height: 10000)
            window.contentMinSize = minSize
            window.minSize = minSize
            window.contentMaxSize = maxSize
            window.maxSize = maxSize
        } else {
            let minSize = NSSize(width: HomeLayout.expandedMinWidth, height: HomeLayout.minHeight)
            let maxSize = NSSize(width: 10000, height: 10000)
            window.contentMinSize = minSize
            window.minSize = minSize
            window.contentMaxSize = maxSize
            window.maxSize = maxSize
        }
    }

    private func handleWindowDidResize() {
        guard !isAnimating, !settledCompact, let window else { return }
        guard !window.styleMask.contains(.fullScreen) else { return }
        let width = window.frame.width
        if width >= HomeLayout.expandedMinWidth {
            lastExpandedWidth = width
            let rightWidth = width - HomeLayout.compactWidth
            if abs(drawerReferenceWidth - rightWidth) > 0.5 {
                drawerReferenceWidth = rightWidth
            }
        }
    }

    // MARK: - Display-Synced Animation Loop

    private func startAnimationDriver(for window: NSWindow) {
        stopAnimationDriver()

        if #available(macOS 14.0, *) {
            let proxy = DisplayLinkProxy { [weak self] in
                self?.stepAnimation()
            }
            let link = window.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.step))
            link.add(to: .main, forMode: .common)
            displayLinkObject = link
        } else {
            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stepAnimation()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            fallbackTimer = timer
        }
    }

    private func stopAnimationDriver() {
        if #available(macOS 14.0, *), let link = displayLinkObject as? CADisplayLink {
            link.invalidate()
        }
        displayLinkObject = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
    }

    private func stepAnimation() {
        guard let window else {
            stopAnimationDriver()
            isAnimating = false
            return
        }

        let elapsed = CACurrentMediaTime() - startTime
        let rawProgress = duration > 0 ? min(1.0, max(0.0, elapsed / duration)) : 1.0
        let eased = activeCurve.evaluate(rawProgress)

        let scale = max(1.0, window.backingScaleFactor)
        let currentX = startFrame.origin.x + (targetFrame.origin.x - startFrame.origin.x) * eased
        let currentWidth = startFrame.size.width + (targetFrame.size.width - startFrame.size.width) * eased

        let liveFrame = window.frame
        let snappedX = round(currentX * scale) / scale
        let snappedWidth = round(currentWidth * scale) / scale

        let nextFrame = NSRect(
            x: snappedX,
            y: liveFrame.origin.y,
            width: snappedWidth,
            height: liveFrame.size.height
        )

        window.setFrame(nextFrame, display: true, animate: false)

        if rawProgress >= 1.0 {
            finishAnimation(window: window)
        }
    }

    private func finishAnimation(window: NSWindow) {
        stopAnimationDriver()

        let liveFrame = window.frame
        let finalFrame = NSRect(
            x: targetFrame.origin.x,
            y: liveFrame.origin.y,
            width: targetFrame.size.width,
            height: liveFrame.size.height
        )
        window.setFrame(finalFrame, display: true, animate: false)

        isAnimating = false
        applyWindowConstraints(window: window, isCompact: targetIsCompact)
        if targetIsCompact {
            isDrawerMounted = false
        }
    }

    private func removeObservers() {
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        notificationObservers.removeAll()
    }
}

/// Zero-overhead AppKit bridge that hands the hosting NSWindow to MainWindowAnimator.
struct MainWindowAccessor: NSViewRepresentable {
    let onWindowResolved: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = WindowObserverView()
        view.onWindowResolved = onWindowResolved
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let observerView = nsView as? WindowObserverView {
            observerView.onWindowResolved = onWindowResolved
            if let window = observerView.window {
                onWindowResolved(window)
            }
        }
    }

    private final class WindowObserverView: NSView {
        var onWindowResolved: (@MainActor (NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onWindowResolved?(window)
            }
        }
    }
}
