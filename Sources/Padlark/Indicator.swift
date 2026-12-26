import AppKit
import QuartzCore
import PadCore

/// Shows what was just done, as a small label or on a picture of the pad. Never
/// takes focus or clicks.
final class Indicator {
    var position = IndicatorPosition.bottom
    var mode = IndicatorMode.fullPad {
        didSet { if mode != oldValue { hideNow() } }
    }
    /// The trackpad's surface in millimetres, so the full pad is drawn life-size.
    var trackpadMM = CGSize.zero
    private static let fallbackSize = NSSize(width: 480, height: 296)
    /// The full pad, shown while pad mode is on.
    let pad = PadView(frame: NSRect(x: 0, y: 0, width: 400, height: 264))
    /// Fills in levels and the track position; asked when the pad shows and after
    /// an action, never on a timer.
    var refresh: (PadView) -> Void = { _ in }
    private var fadeOut = 0
    private var held = false

    private let label = NSTextField(labelWithString: "")
    private let labelPanel = Indicator.panel(size: NSSize(width: 260, height: 52))
    private let padPanel = Indicator.panel(size: NSSize(width: 400, height: 264), background: false)
    private var hideLabel: DispatchWorkItem?
    private var showPad: DispatchWorkItem?

    init() {
        label.font = .systemFont(ofSize: 17, weight: .medium)
        label.textColor = Graphite.text
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 8, y: 15, width: 244, height: 22)
        labelPanel.contentView?.addSubview(label)
        pad.autoresizingMask = [.width, .height]
        pad.showsHint = false
        padPanel.contentView?.wantsLayer = true
        padPanel.contentView?.addSubview(pad)
    }

    private static func panel(size: NSSize, background filled: Bool = true) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let background = NSView(frame: NSRect(origin: .zero, size: size))
        if filled {
            background.wantsLayer = true
            background.layer?.backgroundColor = Graphite.background.cgColor
            background.layer?.cornerRadius = 14
            background.layer?.masksToBounds = true
        }
        panel.contentView = background
        // The pad draws its own shadow.
        panel.hasShadow = filled
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }

    /// Something the user asked to be told, whatever the indicator is set to.
    func announce(_ text: String) {
        label.stringValue = text
        place(labelPanel)
        hideLabel?.cancel()
        hideLabel = later(5) { [weak self] in self?.labelPanel.orderOut(nil) }
    }

    func show(_ text: String) {
        switch mode {
        case .none: return
        // The full pad is only up while held; after release the label speaks.
        case .fullPad where held:
            pad.message = text
            refresh(pad)
        case .fullPad, .indicator:
            if label.stringValue != text { label.stringValue = text }
            // A panel already up is not moved or reordered again.
            if !labelPanel.isVisible { place(labelPanel) }
            hideLabel?.cancel()
            hideLabel = later(1.2) { [weak self] in self?.labelPanel.orderOut(nil) }
        }
    }

    func padActive(_ active: Bool) {
        held = active
        // On release the pad fades out as it was; it is reset when next held.
        if active {
            pad.active = false
            pad.touches = []
            pad.message = ""
            pad.active = true
        }
        guard mode == .fullPad else { return }
        showPad?.cancel()
        if active {
            labelPanel.orderOut(nil)
            // A short delay, so a keyboard shortcut does not flash the pad.
            showPad = later(0.15) { [weak self] in
                guard let self else { return }
                place(padPanel)
            }
        } else {
            hidePad()
        }
    }

    func showPadNow() {
        guard mode == .fullPad, !padPanel.isVisible else { return }
        showPad?.cancel()
        place(padPanel)
    }

    /// Fades in with a slight growth. The panel is up at once, so nothing waits.
    private func appear() {
        fadeOut += 1
        let fresh = !padPanel.isVisible
        refresh(pad)
        if fresh { padPanel.alphaValue = 0 }
        padPanel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            padPanel.animator().alphaValue = 1
        }
        padPanel.contentView?.layer?.removeAnimation(forKey: "shrink")
        if fresh { scale(from: true, key: "grow") }
    }

    /// A slight growth on the way in, or shrinking on the way out.
    private func scale(from small: Bool, key: String) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer = padPanel.contentView?.layer else { return }
        // The layer scales about its corner, so move it to scale about the middle.
        let size = padPanel.frame.size, scale = 0.965
        var shrunk = CATransform3DMakeTranslation(size.width * (1 - scale) / 2, size.height * (1 - scale) / 2, 0)
        shrunk = CATransform3DScale(shrunk, scale, scale, 1)
        let change = CABasicAnimation(keyPath: "transform")
        change.fromValue = NSValue(caTransform3D: small ? shrunk : CATransform3DIdentity)
        change.toValue = NSValue(caTransform3D: small ? CATransform3DIdentity : shrunk)
        change.duration = 0.15
        change.timingFunction = CAMediaTimingFunction(name: small ? .easeOut : .easeIn)
        if !small {
            change.fillMode = .forwards
            change.isRemovedOnCompletion = false
        }
        layer.add(change, forKey: key)
    }

    private func hidePad() {
        guard padPanel.isVisible else { return }
        fadeOut += 1
        let started = fadeOut
        scale(from: false, key: "shrink")
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            padPanel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            // Held again in the meantime: leave it up.
            if let self, fadeOut == started { padPanel.orderOut(nil) }
        }
    }

    private func hideNow() {
        hideLabel?.cancel()
        showPad?.cancel()
        labelPanel.orderOut(nil)
        padPanel.orderOut(nil)
    }

    private func later(_ delay: Double, _ work: @escaping () -> Void) -> DispatchWorkItem {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return item
    }

    private func place(_ panel: NSPanel) {
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main {
            if panel === padPanel {
                let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
                let size = lifeSize(padMM: trackpadMM, screenMM: id.map(CGDisplayScreenSize) ?? .zero,
                                    screenPoints: screen.frame.size) ?? Self.fallbackSize
                panel.setContentSize(NSSize(width: size.width + 2 * PadView.margin,
                                            height: size.height + 2 * PadView.margin))
            }
            panel.setFrameOrigin(panelOrigin(size: panel.frame.size, position: position, pointer: pointer,
                                             screen: screen.visibleFrame))
        }
        if panel === padPanel { appear() } else { panel.orderFrontRegardless() }
    }
}
