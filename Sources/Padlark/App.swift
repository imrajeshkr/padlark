import AppKit
import os
import PadCore

/// Read with: log stream --predicate 'subsystem == "local.padlark.app"'
private let clickLog = Logger(subsystem: "local.padlark.app", category: "clicks")

/// NSEvent.EventSubtype.touch: a click made on a trackpad.
private let trackpadSubtype: Int64 = 3

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let guardian = InputGuard()
    private let source: TouchSource = MultitouchSource()
    private let performer = Performer()
    private let pads = PadHub()
    private let model = SettingsModel()
    private let indicator = Indicator()
    private let island = Island()
    private lazy var settingsWindow = SettingsView.window(model)
    private var statusItem: NSStatusItem!
    private let testView = PadView()
    private lazy var scrubbing = Scrubbing(island: island)
    private lazy var testWindow = PadView.window(with: testView)
    private var frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    private var latch = LayoutLatch(app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    private var trackpads: Int?
    private var watcher: TrackpadWatcher?
    private var pendingRestart: DispatchWorkItem?
    private var ready = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.menu = NSMenu()
        statusItem.menu?.delegate = self
        updateIcon()

        guardian.onChange = { [weak self] active, keyReleased in
            self?.pads.setActive(active)
            if !active { self?.scrubbing.stop(seek: keyReleased) }
            self?.testView.active = active
            self?.indicator.padActive(active)
            if active { self?.showTouches() }
            if !active {
                self?.performer.endGesture()
                self?.followFrontApp()
            }
        }
        guardian.onMouseDown = { [weak self] in self?.mouseDown(button: $0, subtype: $1, pressure: $2) ?? false }
        guardian.onMouseUp = { [weak self] in self?.pads.mouseUp(button: $0) ?? false }
        guardian.isSwallowing = { [weak self] in self?.pads.isSwallowing(button: $0) ?? false }
        performer.onDone = { [weak self] in
            self?.indicator.show($0)
        }
        performer.apply(KeyboardLayout.codes())
        DistributedNotificationCenter.default().addObserver(forName: KeyboardLayout.changed, object: nil,
                                                            queue: .main) { [weak self] _ in
            self?.performer.apply(KeyboardLayout.codes())
        }
        model.recordKeys = { [weak self] in self?.guardian.record($0) }
        model.cancelRecording = { [weak self] in self?.guardian.cancelRecording() }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            self?.guardian.cancelRecording()
            self?.model.stopTeaching()
        }
        model.onChange = { [weak self] _ in self?.apply() }
        indicator.refresh = { [weak self] in self?.readLevels(into: $0) }
        performer.onSkip = { [weak self] in
            self?.scrubbing.dropHold()
            self?.island.dropHold()
        }
        island.moved = { [weak self] in self?.scrubbing.dropHold() }
        scrubbing.changed = { [weak self] in
            guard let self, guardian.active else { return }
            readLevels(into: indicator.pad)
        }
        indicator.pad.drawn = { [weak self] in self?.scrubbing.drawn(after: $0) }
        scrubbing.show = { [weak self] fraction, text, stamp in
            guard let self else { return }
            testView.showTrack(fraction, text: text, stamp: 0)
            indicator.pad.showTrack(fraction, text: text, stamp: stamp)
            if indicator.mode == .indicator { indicator.show(text) }
        }
        island.mediaChanged = { [weak self] in
            self?.scrubbing.itemChanged()
            guard let self, guardian.active else { return }
            readLevels(into: indicator.pad)
        }
        island.announce = { [weak self] in self?.indicator.announce($0) }
        apply()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.frontApp = app?.bundleIdentifier
            self?.followFrontApp()
        }
        startTouches()
        indicator.trackpadMM = source.size(of: nil)
        let settings = model.settings, layout = activeLayout
        note("launch accessibility=\(AXIsProcessTrusted()) listen=\(CGPreflightListenEventAccess()) "
            + "post=\(CGPreflightPostEventAccess()) trackpads=\(trackpads.map(String.init) ?? "unavailable") "
            + "actuators=\(MultitouchHaptics().count)")
        note("settings activation=\(settings.activation.title) left=\(layout.sliders.left.function.rawValue) "
            + "right=\(layout.sliders.right.function.rawValue) bottom=\(layout.sliders.bottom.function.rawValue) "
            + "buttons=\(layout.buttons.count) shapes=\(layout.shapes.count) indicator=\(settings.indicator.rawValue)")
        watcher = TrackpadWatcher { [weak self] in self?.restartTouchesSoon() }
        guardian.onLost = { [weak self] in self?.connect() }

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.guardian.release("sleep, lock or session") }
        }

        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil,
                                                            queue: .main) { [weak self] _ in self?.guardian.release("sleep, lock or session") }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil,
                                                            queue: .main) { [weak self] _ in self?.restartTouchesSoon() }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.restartTouchesSoon() }
        }

        Permission.allCases.first { !$0.granted }?.request()
        connect()
    }

    private func startTouches() {
        // Built here so the trackpad thread captures them, not the delegate's state.
        trackpads = source.start { [pads, performer, source, weak self] device, touches in
            let now = ProcessInfo.processInfo.systemUptime
            // Read first: a pad release from here on makes these steps stale.
            let gesture = performer.gesture
            let result = pads.frame(device: device, touches, at: now, aspect: source.aspect(of: device))
            let steps = performer.perform(result.steps, gesture: gesture)
            if let fingers = result.fingers { note(fingers) }
            if !steps.isEmpty {
                note("slider steps " + steps.map { "\($0.edge.rawValue)\($0.direction > 0 ? "+" : "-")" }.joined(separator: " "))
            }
            if let button = result.button { note("button fire by tap \(button.kind?.rawValue ?? "unknown")") }
            if let stroke = result.stroke { note("stroke points=\(stroke.count)") }
            // Lifting, or a second finger, ends the gesture (the app switcher selects).
            if touches.count != 1 { performer.endGesture() }
            if let button = result.button {
                clickLog.notice("tap \(button.type, privacy: .public) at \(now, privacy: .public) main=\(Thread.isMainThread, privacy: .public)")
                performer.press(button)
            }
            // Taken here, so the main thread sees every frame as it was.
            let down = pads.fingers, owned = pads.owned
            DispatchQueue.main.async {
                if let index = result.buttonIndex { self?.flash(button: index) }
                if result.fingers != nil { self?.indicator.trackpadMM = source.size(of: device) }
                if let stroke = result.stroke { self?.drew(stroke) }
                self?.showTouches()
                self?.follow(down, owned: owned, at: now)
            }
        }
    }

    /// The track slider follows its own finger; other sliders step elsewhere.
    private func follow(_ fingers: [(key: FingerKey, touch: Touch)], owned: PadCore.Edge?, at stamp: Double) {
        let track = owned.flatMap { activeLayout.sliders[$0].function == .trackPosition ? $0 : nil }
        scrubbing.frame(fingers, owned: guardian.active ? track : nil, stamp: stamp)
    }

    /// Devices need a moment after waking or connecting; a burst of events restarts once.
    private func restartTouchesSoon(retries: Int = 5) {
        pendingRestart?.cancel()
        let restart = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guardian.wake()
            performer.endGesture()
            startTouches()
            note("trackpads restarted: \(trackpads.map(String.init) ?? "unavailable")")
            pads.reset()
            scrubbing.reset()
            followFrontApp()
            // A device can be slower than the event that announced it.
            if trackpads == 0, retries > 0 { restartTouchesSoon(retries: retries - 1) }
        }
        pendingRestart = restart
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: restart)
    }

    func applicationWillTerminate(_ notification: Notification) {
        guardian.release("quit")
        island.stop()
        performer.endGesture()
    }

    /// Retries until the permission is granted, so no relaunch is needed.
    private func connect() {
        let wasReady = ready
        ready = guardian.start()
        if ready != wasReady { note("event tap created=\(ready)") }
        if ready { Keyboard.releaseStuckCommand() }
        updateIcon()
        if !ready {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.connect() }
        }
    }

    private var activeLayout: Layout { model.settings.layout(for: latch.app) }

    private func followFrontApp() {
        if latch.update(front: frontApp, busy: guardian.active || !pads.allTouches.isEmpty) { apply() }
    }

    private func drew(_ stroke: [Point]) {
        note("stroke for \(model.teaching != nil ? "teaching" : "matching") shapes=\(activeLayout.shapes.count)")
        model.drew(stroke, in: activeLayout) {
            note("stroke matched \($0.kind?.rawValue ?? "unknown")")
            performer.press($0)
            indicator.pad.strokeEnded(matched: true)
            testView.strokeEnded(matched: true)
        } unmatched: {
            note("stroke matched nothing")
            indicator.pad.strokeEnded(matched: false)
            testView.strokeEnded(matched: false)
            indicator.show("No matching shape")
        }
    }

    private func showTouches() {
        followFrontApp()
        if testWindow.isVisible {
            testView.touches = pads.allTouches
            testView.owned = pads.owned
        }
        // Nothing to draw or update while the pad is off.
        if indicator.mode == .fullPad, guardian.active {
            let touches = pads.allTouches
            indicator.pad.touches = touches
            indicator.pad.owned = pads.owned
            // A finger on the pad shows it at once, without the shortcut delay.
            if !touches.isEmpty { indicator.showPadNow() }
        }
    }

    /// What the pad shows of the system: edge levels and how far the track is.
    private func readLevels(into view: PadView) {
        let layout = activeLayout
        var levels: [PadCore.Edge: Double] = [:]
        for side in PadCore.Edge.allCases {
            switch layout.sliders[side].function {
            case .volume:
                levels[side] = VolumeAction.outputDevice().flatMap(VolumeAction.volume(of:)).map(Double.init)
            case .brightness: levels[side] = DisplayServicesBrightness().value.map(Double.init)
            case .keyboardBrightness: levels[side] = KeyboardBacklight().value.map(Double.init)
            default: break
            }
        }
        view.levels = levels
        view.trackPosition = scrubbing.fraction
    }

    private func flash(button index: Int) {
        indicator.pad.flash(button: index)
        testView.flash(button: index)
    }

    private func mouseDown(button: Int, subtype: Int64, pressure: Double) -> Bool {
        let arrived = ProcessInfo.processInfo.systemUptime
        let click = pads.mouseDown(fromTrackpad: subtype == trackpadSubtype, button: button,
                                   now: { ProcessInfo.processInfo.systemUptime })
        clickLog.notice("""
            mouseDown at \(arrived, privacy: .public) button=\(button, privacy: .public) \
            subtype=\(subtype, privacy: .public) pressure=\(pressure, privacy: .public) \
            waited=\(click.waited, privacy: .public) swallowed=\(click.swallow, privacy: .public) \
            grabbed=\(click.grabbed?.rawValue ?? "none", privacy: .public) \
            pressed=\(click.button?.kind?.rawValue ?? "none", privacy: .public)
            """)
        if let action = click.button {
            note("button fire by press \(action.kind?.rawValue ?? "unknown")")
            if let index = click.buttonIndex { flash(button: index) }
            performer.press(action)
        }
        if click.grabbed != nil {
            performer.grabbed()
            showTouches()
        }
        return click.swallow
    }

    private func apply() {
        let settings = model.settings, layout = activeLayout
        if guardian.keys != settings.activation { guardian.keys = settings.activation }
        pads.setButtons(layout.buttons, widths: layout.buttonWidths)
        pads.setSliders(layout.sliders.config(edgeWidth: settings.edgeWidth, rowHeight: settings.rowHeight,
                                                  buttonsAtBottom: settings.buttonPosition == .bottom))
        performer.apply(layout, haptics: settings.haptics)
        island.haptics = settings.haptics
        scrubbing.haptics = settings.haptics
        island.off = settings.islandHidden
        island.enabled = settings.island
        indicator.mode = settings.indicator
        indicator.position = settings.indicatorPosition
        for view in [testView, indicator.pad] {
            view.sliders = layout.sliders
            view.edgeWidth = settings.edgeWidth
            view.rowHeight = settings.rowHeight
            view.buttonsAtBottom = settings.buttonPosition == .bottom
            view.buttons = layout.buttons
            view.widths = ButtonRow.widths(count: layout.buttons.count, custom: layout.buttonWidths)
            view.keyNames = settings.activation.title
        }
    }

    private func updateIcon() {
        let symbol = !ready ? "exclamationmark.triangle" : guardian.paused ? "pause.circle" : "hand.point.up.left"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Padlark")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = !ready ? "Needs permission"
            : (trackpads ?? 0) == 0 ? "No trackpad found"
            : guardian.paused ? "Paused" : "Ready: hold \(model.settings.activation.title)"
        menu.addItem(withTitle: status, action: nil, keyEquivalent: "")
        for permission in Permission.allCases where !permission.granted {
            let item = menu.addItem(withTitle: "Allow \(permission.name)…", action: #selector(allow), keyEquivalent: "")
            item.target = self
            item.representedObject = permission
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: guardian.paused ? "Resume" : "Pause", action: #selector(togglePause), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Test View…", action: #selector(showTestView), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Padlark", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    @objc private func allow(_ item: NSMenuItem) {
        guard let permission = item.representedObject as? Permission else { return }
        permission.request()
        permission.openSettings()
    }

    @objc private func togglePause() {
        guardian.paused.toggle()
        updateIcon()
    }

    @objc private func showSettings() {
        model.refreshLoginStatus()
        NSApp.activate()
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    @objc private func showTestView() {
        NSApp.activate()
        testWindow.makeKeyAndOrderFront(nil)
    }
}
