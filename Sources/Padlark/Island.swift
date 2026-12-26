import AppKit
import Combine
import PadCore
import SwiftUI

/// The panel at the notch. It never becomes key, so typing carries on, except
/// while the user types in it.
private final class IslandPanel: NSPanel {
    var typing = false
    var escaped: () -> Void = {}

    override var canBecomeKey: Bool { typing }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { escaped() }
}

/// Reports the pointer coming and going over the open panel, and takes clicks
/// without being key.
private final class IslandHost: NSHostingView<IslandView> {
    var moved: () -> Void = {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self && $0.userInfo != nil }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: ["island": true]))
    }

    override func mouseEntered(with event: NSEvent) { moved() }
    override func mouseMoved(with event: NSEvent) { moved() }
    override func mouseExited(with event: NSEvent) { moved() }
}

final class Island {
    private static let openDelay = 0.2, closeDelay = 0.25

    private let model = IslandModel()
    /// Every feature there is, and which are running.
    private let features = Island.make()

    private static func make() -> [IslandFeature] {
        [MusicFeature(), VolumeFeature(), BrightnessFeature(), ChargingFeature(), CapsLockFeature(), ShelfFeature(), NotesFeature(),
         DownloadsFeature(), MeetingsFeature(), TimerFeature(), KeepAwakeFeature(), BatteryFeature(), DevicesFeature(), StatsFeature(),
         MicCameraFeature(), RecorderFeature(), NetworkFeature(), BluetoothAudioFeature()] + IslandExtras.features()
    }

    /// Every tool, for rendering.
    static var tools: [IslandTool] { make().compactMap(\.tool) }
    /// The switches in Settings, by feature.
    static let switches = [("music", "Now playing"), ("volume", "Volume level"), ("brightness", "Brightness level"),
                           ("charging", "Charger in or out"), ("capsLock", "Caps Lock"), ("shelf", "Shelf"),
                           ("notes", "Notes"), ("downloads", "Downloads"), ("timer", "Timer"),
                           ("keepAwake", "Keep awake"), ("battery", "Battery"),
                           ("stats", "Stats"), ("micCamera", "Microphone or camera in use"),
                           ("recorder", "Screen recorder open"), ("network", "Network lost or back"),
                           ("bluetoothAudio", "Headphones connecting"), ("meetings", "Next meeting"),
                           ("devices", "Bluetooth devices")] + IslandExtras.switches
    private var running: Set<String> = []
    private var changes, media: AnyCancellable?
    private var size = CGSize.zero
    private var panel: IslandPanel?
    /// Measured when the screens change, not on every mouse move.
    private var geometry: IslandGeometry?
    private var pending: DispatchWorkItem?
    private var screens, resigned: NSObjectProtocol?
    private var monitors: [Any] = []
    /// What the pending open or close will do.
    private var heading: Bool?
    /// A button went down on the closed notch; letting go there opens it.
    private var pressed = false
    /// Files being dragged in from another app: the one thing that opens the
    /// island while a button is down.
    private var drag = DragWatch()
    private let dragBoard = NSPasteboard(name: .drag)
    /// A tick on the trackpad when it opens.
    var haptics = true {
        didSet { model.haptics = haptics }
    }

    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            enabled ? show() : hide()
        }
    }

    /// Features switched off in Settings.
    var off: Set<String> = [] {
        didSet {
            guard off != oldValue else { return }
            sync()
            // Not while starting up: only a switch just turned on may ask.
            let on = oldValue.subtracting(off)
            if panel != nil { features.filter { on.contains($0.id) }.forEach { $0.ask() } }
        }
    }

    init() {
        model.typing = { [weak self] in $0 ? self?.beginTyping() : self?.endTyping() }
        model.act = { [weak self] id in self?.features.first { $0.id == id }?.act() }
        // Sent before the change, so look once it has been made.
        changes = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.settle() }
        }
        media = model.$media.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.mediaChanged() }
        }
    }

    /// The player reported something new.
    var mediaChanged: () -> Void = {}

    /// A skip or seek made on the island.
    var moved: () -> Void = {} {
        didSet { features.compactMap { $0 as? MusicFeature }.forEach { $0.elsewhere = moved } }
    }

    /// The current item, while the island watches.
    var item: NowPlaying? { model.media.item }
    /// Tells one item from the next.
    var itemKey: String { model.track }
    /// Where the player says it is.
    var position: Double? { item?.position(at: Date().timeIntervalSince1970) }
    /// Where the island shows it: a position asked for wins.
    var shownPosition: Double? { model.scrub ?? position }

    var trackFraction: Double? {
        guard let item, item.canSeek, let length = item.duration else { return nil }
        return shownPosition.map { $0 / length }
    }

    /// Follows the pad's slider. A closed island has no bar, so it is left alone.
    func showScrub(_ seconds: Double?) {
        if seconds == nil { model.drop() } else if model.open { model.scrub = seconds }
    }

    /// A skip from the pad.
    func dropHold() { model.drop() }

    func hold(_ seconds: Double, duration: Double) {
        if item != nil { model.hold(seconds, duration: duration) }
    }

    /// Says a timer is over when the island is not there to.
    var announce: (String) -> Void = { _ in } {
        didSet { features.compactMap { $0 as? TimerFeature }.forEach { $0.announce = announce } }
    }

    /// Rows come and go under a still pointer: check again when the shape changes.
    private func settle() {
        model.latch.note(needed: model.needsWide, open: model.open)
        guard panel != nil, model.size != size else { return }
        size = model.size
        pointerMoved()
    }

    /// Starts and stops features to match the switches.
    private func sync() {
        for feature in features {
            let wanted = panel != nil && !off.contains(feature.id)
            guard wanted != running.contains(feature.id) else { continue }
            if wanted {
                running.insert(feature.id)
                feature.start(model)
            } else {
                running.remove(feature.id)
                feature.stop()
                model.board.remove(feature.id)
                if feature.id == "music" { model.media = MediaSnapshot() }
            }
        }
        model.tools = features.filter { running.contains($0.id) }.compactMap(\.tool)
        model.view = IslandModel.now
    }

    private func show() {
        let panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Above the menu bar, so it covers the notch area.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        let host = IslandHost(rootView: IslandView(model: model))
        host.sizingOptions = []
        host.moved = { [weak self] in self?.pointerMoved() }
        let drop = FileDropView(around: host)
        drop.taker = { [weak self] in self?.taker }
        drop.moved = { [weak self] in self?.dragMoved() }
        drop.done = { [weak self] in
            self?.drag.released()
            self?.pointerMoved()
        }
        panel.contentView = drop
        panel.animationBehavior = .none
        panel.escaped = { [weak self] in self?.setOpen(false) }
        self.panel = panel
        // Closed, the panel lets every click through, so the pointer is watched
        // from outside: other apps' events, and our own.
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] in self?.pointer($0) },
            NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] in
                self?.pointer($0)
                return $0
            },
        ].compactMap { $0 }
        screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                         object: nil, queue: .main) { [weak self] _ in
            // Whatever was about to happen was measured on the old screens.
            self?.pending?.cancel()
            self?.heading = nil
            self?.pressed = false
            self?.setOpen(false)
            self?.place()
        }
        resigned = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel,
                                                          queue: .main) { [weak self] _ in
            // The user went elsewhere: the pointer decides again.
            self?.panel?.typing = false
            self?.pointerMoved()
        }
        place()
        panel.orderFrontRegardless()
        sync()
    }

    private func hide() {
        pending?.cancel()
        (heading, pressed) = (nil, false)
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        screens.map(NotificationCenter.default.removeObserver)
        resigned.map(NotificationCenter.default.removeObserver)
        drag.released()
        panel?.orderOut(nil)
        panel = nil
        sync()
        model.open = false
    }

    /// Call before quitting: ends what the features hold.
    func stop() { enabled = false }

    private func measure() -> IslandGeometry? {
        // The screen with the notch, else the one with the menu bar.
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
        else { return nil }
        return IslandGeometry(screen: screen.frame, topInset: screen.safeAreaInsets.top,
                              leftWidth: screen.auxiliaryTopLeftArea?.width,
                              rightWidth: screen.auxiliaryTopRightArea?.width)
    }

    private func place() {
        geometry = measure()
        guard let panel, let geometry else { return }
        model.geometry = geometry
        panel.setFrame(geometry.window, display: true)
        passClicks()
    }

    /// Whether the pointer is over the open shape, or else the closed notch.
    private var pointerInside: Bool {
        guard let geometry else { return false }
        let area = model.open ? geometry.open(wide: model.wide) : geometry.closed()
        return geometry.isOver(NSEvent.mouseLocation, area)
    }

    /// The window is larger than the shape: only the open shape takes the mouse.
    private func passClicks() {
        let takes = model.open && pointerInside
        if panel?.ignoresMouseEvents == takes { panel?.ignoresMouseEvents = !takes }
    }

    private func pointer(_ event: NSEvent) {
        let onNotch = { !self.model.open && self.pointerInside }
        switch event.type {
        case .leftMouseDown:
            pressed = onNotch()
            drag.pressed(count: dragBoard.changeCount, onIsland: model.open && pointerInside)
            if panel?.typing == true, !pointerInside {
                endTyping()
                pointerMoved()
            }
        case .leftMouseDragged:
            dragMoved()
        case .leftMouseUp:
            let clicked = pressed && onNotch()
            pressed = false
            drag.released()
            // Deferred, so the release is over before the panel changes under it.
            DispatchQueue.main.async { [weak self] in
                if clicked { self?.setOpen(true) }
                self?.passClicks()
                self?.pointerMoved()
            }
        default:
            pointerMoved()
        }
    }

    /// The running feature that takes dropped files.
    private var taker: FileTaker? {
        features.lazy.compactMap { $0 as? FileTaker }.first { self.running.contains($0.id) }
    }

    /// Something is dragged. Only files, and only over the notch or the open shape,
    /// make a difference; the closed island never takes the mouse itself.
    private func dragMoved() {
        if pointerInside, let taker {
            drag.dragged(count: dragBoard.changeCount) { dragBoard.types?.contains(.fileURL) == true }
            if drag.carrying {
                if !model.open {
                    setOpen(true, view: taker.id)
                } else if model.view != taker.id {
                    model.animate(opening: true) { model.view = taker.id }
                }
            }
        }
        if drag.carrying { passClicks() }
        pointerMoved()
    }

    /// The user clicked into text. The app in front stays in front.
    private func beginTyping() {
        guard let panel, model.open else { return }
        pending?.cancel()
        heading = nil
        panel.typing = true
        panel.makeKey()
    }

    /// Gives the keyboard back to the window that had it.
    private func endTyping() {
        guard let panel, panel.typing else { return }
        panel.typing = false
        guard panel.isKeyWindow else { return }
        // Only leaving the screen makes a panel let go of the keyboard.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    /// Opens or closes after a delay, unless the pointer changes its mind first.
    private func pointerMoved() {
        // Not mid-drag, which would lose the drag.
        if NSEvent.pressedMouseButtons == 0 {
            // The release that ends a drag is not always reported.
            if drag.carrying { drag.released() }
            passClicks()
        }
        let inside = pointerInside
        // Typing keeps it open wherever the pointer drifts.
        let wanted = inside == model.open || panel?.typing == true ? nil : inside
        guard wanted != heading else { return }
        heading = wanted
        pending?.cancel()
        guard let wanted else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            heading = nil
            if NSEvent.pressedMouseButtons != 0, wanted || !drag.carrying {
                // A drag passing over does not open it, and one keeps it open
                // wherever it goes.
                if !wanted { pointerMoved() }
                return
            }
            setOpen(wanted)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (wanted ? Self.openDelay : Self.closeDelay), execute: work)
    }

    private func setOpen(_ open: Bool, view: String = IslandModel.now) {
        guard model.open != open else { return }
        if !open { endTyping() }
        pending?.cancel()
        heading = nil
        model.animate(opening: open) {
            // Reopening starts at Now, unless something waits for an answer.
            if open { model.view = view == IslandModel.now ? model.landing ?? view : view } else { model.scrub = nil }
            model.open = open
            model.latch.note(needed: model.needsWide, open: open)
        }
        passClicks()
        if open, haptics { _ = MultitouchHaptics().tick() }
    }
}
