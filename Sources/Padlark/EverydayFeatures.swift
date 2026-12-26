import AppKit
import AudioToolbox
import Combine
import CoreAudio
import IOKit.ps
import IOKit.pwr_mgt
import PadCore
import SwiftUI

extension Notification.Name {
    /// Posted, from any thread, when Padlark itself changes a level.
    static let padlarkLevelChanged = Notification.Name("local.padlark.levelChanged")
}

private func flashSign(_ symbol: String, _ trailing: SignPart) -> Sign {
    Sign(rank: 0, leading: .symbol(symbol), trailing: trailing)
}

/// Flashes the output volume whenever it or the mute changes, however it was
/// changed. Uses the C listener calls: those can be removed again.
final class VolumeFeature: IslandFeature {
    let id = "volume"
    private weak var model: IslandModel?
    private var running = false
    private var device: AudioDeviceID?
    private var last: (volume: Float, muted: Bool)?

    private static var defaultDevice = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    private static func watched() -> [AudioObjectPropertyAddress] {
        [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute].map {
            AudioObjectPropertyAddress(mSelector: $0, mScope: kAudioDevicePropertyScopeOutput,
                                       mElement: kAudioObjectPropertyElementMain)
        }
    }

    /// Called on a thread of the audio system's choosing.
    private static let deviceChanged: AudioObjectPropertyListenerProc = { _, _, _, client in
        guard let client else { return noErr }
        let feature = Unmanaged<VolumeFeature>.fromOpaque(client).takeUnretainedValue()
        DispatchQueue.main.async { feature.follow() }
        return noErr
    }
    private static let levelChanged: AudioObjectPropertyListenerProc = { _, _, _, client in
        guard let client else { return noErr }
        let feature = Unmanaged<VolumeFeature>.fromOpaque(client).takeUnretainedValue()
        DispatchQueue.main.async { feature.changed() }
        return noErr
    }

    /// The island keeps every feature for its whole life, so this stays valid.
    private var client: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    func start(_ model: IslandModel) {
        self.model = model
        running = true
        AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDevice,
                                       Self.deviceChanged, client)
        follow()
    }

    func stop() {
        running = false
        AudioObjectRemovePropertyListener(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDevice,
                                          Self.deviceChanged, client)
        unwatch()
    }

    private func unwatch() {
        if let device {
            for var address in Self.watched() {
                AudioObjectRemovePropertyListener(device, &address, Self.levelChanged, client)
            }
        }
        (device, last) = (nil, nil)
    }

    /// Listens to the default output; a change of device is not a change of volume.
    private func follow() {
        guard running else { return }
        unwatch()
        guard let device = VolumeAction.outputDevice() else { return }
        for var address in Self.watched() {
            AudioObjectAddPropertyListener(device, &address, Self.levelChanged, client)
        }
        (self.device, last) = (device, read(device))
    }

    private func read(_ device: AudioDeviceID) -> (volume: Float, muted: Bool)? {
        guard let volume = VolumeAction.volume(of: device) else { return nil }
        var muted: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        var address = Self.watched()[1]
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted)
        return (volume, muted != 0)
    }

    private func changed() {
        guard running, let device, let now = read(device), last.map({ $0 != now }) ?? true else { return }
        last = now
        let symbol = now.muted || now.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill"
        model?.flash(id, flashSign(symbol, .level(now.muted ? 0 : Double(now.volume))))
    }
}

/// Flashes the display brightness after the brightness keys or Padlark change it.
/// The system offers no public notice of other changes.
final class BrightnessFeature: IslandFeature {
    let id = "brightness"
    private weak var model: IslandModel?
    private var monitor: Any?
    private var observer: NSObjectProtocol?

    func start(_ model: IslandModel) {
        self.model = model
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] event in
            guard event.subtype.rawValue == 8 else { return }
            let code = (event.data1 & 0xFFFF_0000) >> 16, down = (event.data1 & 0xFF00) >> 8 == 0xA
            if down, code == 2 || code == 3 { self?.showSoon() }     // brightness up and down
        }
        // No queue: the poster, a slider step, must never wait for the main thread.
        observer = NotificationCenter.default.addObserver(forName: .padlarkLevelChanged, object: nil,
                                                          queue: nil) { [weak self] note in
            guard note.object as? String == "Brightness" else { return }
            DispatchQueue.main.async { self?.showSoon() }
        }
    }

    func stop() {
        monitor.map(NSEvent.removeMonitor)
        observer.map(NotificationCenter.default.removeObserver)
        (monitor, observer) = (nil, nil)
    }

    /// The key is seen before the system has moved the level.
    private func showSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, monitor != nil, let value = DisplayServicesBrightness().value else { return }
            model?.flash(id, flashSign("sun.max.fill", .level(Double(value))))
        }
    }
}

final class CapsLockFeature: IslandFeature {
    let id = "capsLock"
    private weak var model: IslandModel?
    private var monitors: [Any] = []

    func start(_ model: IslandModel) {
        self.model = model
        // The key's own event: polled modifier state is not reliable here.
        let seen = { [weak self] (event: NSEvent) in
            guard let self, event.keyCode == 57 else { return }
            let on = event.modifierFlags.contains(.capsLock)
            self.model?.flash(id, flashSign(on ? "capslock.fill" : "capslock", .text(on ? "On" : "Off")))
        }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: seen),
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { seen($0); return $0 },
        ].compactMap { $0 }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}

/// Calls back when the power sources change.
private final class PowerWatch {
    private var source: CFRunLoopSource?
    private let changed: () -> Void

    init(_ changed: @escaping () -> Void) {
        self.changed = changed
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerWatch>.fromOpaque(context).takeUnretainedValue().changed()
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    deinit { source.map { CFRunLoopRemoveSource(CFRunLoopGetMain(), $0, .commonModes) } }

    static func battery() -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        return sources.lazy.compactMap {
            IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
        }.compactMap(BatteryState.init(description:)).first
    }
}

/// A flash when the charger goes in or out.
final class ChargingFeature: IslandFeature {
    let id = "charging"
    private weak var model: IslandModel?
    private var watch: PowerWatch?
    private var pluggedIn: Bool?

    func start(_ model: IslandModel) {
        self.model = model
        pluggedIn = PowerWatch.battery()?.pluggedIn
        watch = PowerWatch { [weak self] in
            guard let self, let battery = PowerWatch.battery() else { return }
            defer { pluggedIn = battery.pluggedIn }
            guard let pluggedIn, pluggedIn != battery.pluggedIn else { return }
            self.model?.flash(id, Sign(rank: 0, leading: .battery(battery.look, battery.spoken),
                                       trailing: .text("\(battery.percent)%")))
        }
    }

    func stop() { watch = nil }
}

/// A row while charging or low, and the battery's own view.
final class BatteryFeature: IslandFeature, ObservableObject {
    let id = "battery"
    @Published private(set) var battery: BatteryState?
    private weak var model: IslandModel?
    private var watch: PowerWatch?

    var tool: IslandTool? {
        var tool = IslandTool(id: id, title: "Battery", symbol: "") { [self] in AnyView(BatteryView(feature: self)) }
        tool.icon = { [self] in AnyView(BatteryToolIcon(feature: self, height: $0)) }
        return tool
    }

    func start(_ model: IslandModel) {
        self.model = model
        watch = PowerWatch { [weak self] in self?.update() }
        update()
    }

    func stop() { watch = nil }

    private func update() {
        battery = PowerWatch.battery()
        guard let model else { return }
        model.animate(opening: true) {
            model.board.row(id, battery.flatMap { state in
                state.noteworthy ? NowRow(rank: 3, symbol: "", title: state.charging ? "Charging" : "Low battery",
                                          detail: .text("\(state.percent)%"), battery: state.look) : nil
            })
        }
    }
}

private struct BatteryToolIcon: View {
    @ObservedObject var feature: BatteryFeature
    let height: CGFloat

    var body: some View {
        if let battery = feature.battery {
            BatteryIcon(look: battery.look, label: battery.spoken, height: height)
        } else {
            Image(systemName: "battery.0percent")
        }
    }
}

private struct BatteryView: View {
    @ObservedObject var feature: BatteryFeature

    var body: some View {
        if let battery = feature.battery {
            HStack(spacing: 14) {
                BatteryIcon(look: battery.look, label: battery.spoken, height: 22)
                Text("\(battery.percent)%").font(.system(size: 36, weight: .light)).monospacedDigit()
                VStack(alignment: .leading, spacing: 2) {
                    Text(battery.charging ? "Charging" : battery.pluggedIn ? "Plugged in" : "On battery")
                    if let time = battery.time {
                        Text("\(time) \(battery.charging ? "until full" : "left")")
                            .foregroundStyle(Color(white: 0.6))
                    }
                }
                .font(.system(size: 12))
            }
        } else {
            Text("No battery").font(.system(size: 13))
        }
    }
}

/// One countdown: a sign and a row while it runs, a sound at the end. It is kept
/// in the defaults, so it carries on after a restart, and it rings whether or not
/// the island is on.
final class TimerFeature: IslandFeature, ObservableObject {
    let id = "timer"
    private static let key = "islandTimer", lastKey = "islandTimerMinutes"
    /// A time set but not started is still there when the island is back this soon.
    private static let kept = 60.0
    /// The most that can be left after making it longer.
    static let most = Double(TimerRuler.minutes.upperBound * 60), more = 300.0
    @Published private(set) var timer: Countdown?
    @Published var setting: TimerSetting
    /// Says it is over when there is no island to say it on.
    var announce: (String) -> Void = { _ in }
    private weak var model: IslandModel?
    private var alarm: DispatchSourceTimer?
    private var opening: AnyCancellable?
    private var closed: Double?
    /// The island has the keyboard for the number.
    private var keyboard = false
    /// Where the number is being typed.
    weak var field: NSView?
    /// Nil keeps nothing, for rendering and tests.
    private let defaults: UserDefaults?

    /// Seconds on a clock that runs through sleep and ignores changes to the date.
    static var clock: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
    /// Fixed for rendering.
    var today: () -> Double = { Date().timeIntervalSince1970 }
    private var date: Double { today() }

    var tool: IslandTool? {
        IslandTool(id: id, title: "Timer", symbol: "timer") { [self] in AnyView(TimerView(feature: self)) }
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        setting = Self.last(defaults)
        timer = defaults?.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(Countdown.Saved.self, from: $0) }
            .map { Countdown($0, at: Self.clock, date: Date().timeIntervalSince1970) }
        // Ringing again for one that ended long ago would only startle.
        schedule(ringIfOver: timer?.overdue(at: Self.clock).map { $0 < 60 } ?? false)
        // The alarm's own clock stops in sleep; the displayed end follows the date.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in self?.resync() }
        NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil,
                                               queue: .main) { [weak self] _ in self?.resync() }
    }

    func start(_ model: IslandModel) {
        self.model = model
        opening = model.$open.dropFirst().removeDuplicates().sink { [weak self] in self?.opened($0) }
        show()
    }

    /// Only the display goes; a running timer still rings.
    func stop() {
        endTyping()
        model?.landing = nil
        (model, opening) = (nil, nil)
    }

    func begin(seconds: Double) { set(Countdown(seconds: seconds, at: Self.clock)) }
    func cancel() { set(nil) }

    /// Starts a time the user chose, which is the one offered next.
    func begin(minutes: Int) {
        endTyping()
        setting = TimerSetting(minutes)
        defaults?.set(setting.minutes, forKey: Self.lastKey)
        begin(seconds: Double(setting.minutes * 60))
    }

    /// Five minutes longer; once finished, five minutes anew.
    func extend() {
        guard var next = timer else { return }
        if next.finished(at: Self.clock) { return begin(seconds: Self.more) }
        next.extend(by: Self.more, most: Self.most, at: Self.clock)
        if next != timer { set(next) }
    }

    /// Only a click on the number leads here: the island takes the keyboard.
    func beginTyping() {
        setting.beginTyping()
        keyboard = true
        model?.typing(true)
    }

    func endTyping(cancel: Bool = false) {
        letGoOfNumber(cancel: cancel)
        giveBack()
    }

    /// The ruler is taken hold of. Giving the keyboard back takes the panel off the
    /// screen for an instant, so that waits until the hand is off again.
    func holdRuler() { letGoOfNumber(cancel: false) }

    private func letGoOfNumber(cancel: Bool) {
        guard setting.typing else { return }
        field = nil
        setting.endTyping(cancel: cancel)
    }

    /// Gives the keyboard back, if it was taken.
    func giveBack() {
        guard keyboard, !setting.typing else { return }
        keyboard = false
        model?.typing(false)
    }

    /// Too late once a timer has started.
    func slid(to minutes: Int) { if timer == nil { setting.set(minutes) } }

    /// Fills the view without a file or an alarm, for rendering.
    func preview(_ setting: TimerSetting, typing: Bool, timer: Countdown?) {
        (self.setting, self.timer) = (setting, timer)
        if typing { self.setting.beginTyping() }
    }

    func tick() { if let model, model.haptics, model.open, timer == nil { _ = MultitouchHaptics().tick() } }

    private static func last(_ defaults: UserDefaults?) -> TimerSetting {
        (defaults?.object(forKey: lastKey) as? Int).map(TimerSetting.init) ?? TimerSetting()
    }

    private func opened(_ open: Bool) {
        if !open { return closed = Self.clock }
        if closed.map({ Self.clock - $0 > Self.kept }) ?? true { setting = Self.last(defaults) }
    }

    /// Pauses, resumes, or dismisses a finished one.
    func act() {
        guard var next = timer else { return }
        if next.finished(at: Self.clock) { return set(nil) }
        if next.paused { next.resume(at: Self.clock) } else { next.pause(at: Self.clock) }
        set(next)
    }

    private func set(_ next: Countdown?) {
        timer = next
        if let next, let data = try? JSONEncoder().encode(next.saved(at: Self.clock, date: date)) {
            defaults?.set(data, forKey: Self.key)
        } else {
            defaults?.removeObject(forKey: Self.key)
        }
        show()
        schedule(ringIfOver: true)
    }

    private func resync() {
        // The time it ends changed, though the timer did not.
        objectWillChange.send()
        show()
        // One that already rang has no alarm, and stays quiet.
        if alarm != nil { schedule(ringIfOver: true) }
    }

    /// Wakes once, at the end.
    private func schedule(ringIfOver: Bool) {
        alarm?.cancel()
        alarm = nil
        guard let timer, !timer.paused, !timer.finished(at: Self.clock) || ringIfOver else { return }
        let next = DispatchSource.makeTimerSource(queue: .main)
        next.schedule(deadline: .now() + timer.remaining(at: Self.clock))
        next.setEventHandler { [weak self] in self?.finish() }
        next.resume()
        alarm = next
    }

    private func finish() {
        alarm = nil
        // The time itself is unchanged, but an open view must say it is over.
        objectWillChange.send()
        show()
        if let model {
            model.flash(id, flashSign("bell.fill", .text("Time's up")))
        } else {
            announce("Timer finished")
        }
        ring(times: 3)
    }

    private func ring(times: Int) {
        guard times > 0, alarm == nil, timer?.finished(at: Self.clock) == true else { return }
        NSSound(named: "Glass")?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.ring(times: times - 1) }
    }

    /// The date it ends, for the views that tick.
    var endDate: Double? {
        timer.flatMap { $0.paused ? nil : date + $0.remaining(at: Self.clock) }
    }

    func time(of timer: Countdown) -> RunningTime {
        RunningTime(total: timer.total, elapsed: timer.total - timer.remaining(at: Self.clock),
                    at: date, speed: timer.paused ? 0 : 1)
    }

    private func show() {
        guard let model else { return }
        // Opening the island next shows what to do about a finished one.
        model.landing = timer?.finished(at: Self.clock) == true ? id : nil
        var sign: Sign?, row: NowRow?
        if let timer {
            if timer.finished(at: Self.clock) {
                sign = Sign(rank: 1, leading: .symbol("bell.fill"), trailing: .text("Done"))
                row = NowRow(rank: 1, symbol: "bell.fill", title: "Timer", detail: .text("Done"), action: "xmark")
            } else {
                let left = clockText(timer.remaining(at: Self.clock).rounded(.up))
                let time = time(of: timer)
                sign = Sign(rank: 1, leading: .ring(timer.paused ? "pause.fill" : "timer", time), trailing: .left(time),
                            compact: .ringLeft(time))
                row = NowRow(rank: 1, symbol: "timer", title: "Timer",
                             detail: endDate.map { .countdown(until: $0) } ?? .text(left),
                             action: timer.paused ? "play.fill" : "pause.fill")
            }
        }
        model.animate(opening: sign != nil) {
            model.board.stay(id, sign)
            model.board.row(id, row)
        }
    }
}

/// Holds the display awake while on. Off again after quit or restart.
final class KeepAwakeFeature: IslandFeature, ObservableObject {
    let id = "keepAwake"
    @Published private(set) var on = false
    private weak var model: IslandModel?
    private var assertion = IOPMAssertionID(0)

    var tool: IslandTool? {
        IslandTool(id: id, title: "Awake", symbol: "cup.and.saucer") { [self] in AnyView(KeepAwakeView(feature: self)) }
    }

    func start(_ model: IslandModel) { self.model = model }
    func stop() { set(false) }
    func act() { set(!on) }

    private func set(_ wanted: Bool) {
        guard wanted != on else { return }
        if wanted {
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "Padlark Keep Awake" as CFString, &assertion)
            guard result == kIOReturnSuccess else { return note("keep awake failed \(result)") }
        } else {
            IOPMAssertionRelease(assertion)
        }
        on = wanted
        note("keep awake \(on ? "on" : "off")")
        guard let model else { return }
        // Seen at a glance while it is on: a sign, unless something ranks higher.
        model.animate(opening: on) {
            model.board.stay(id, on ? Sign(rank: 9, leading: .symbol("cup.and.saucer.fill"), trailing: .text("On")) : nil)
            model.board.row(id, on ? NowRow(rank: 2, symbol: "cup.and.saucer.fill", title: "Awake",
                                            detail: .text("On"), action: "xmark") : nil)
        }
    }
}

private struct KeepAwakeView: View {
    @ObservedObject var feature: KeepAwakeFeature

    var body: some View {
        VStack(spacing: 8) {
            Button { feature.act() } label: {
                Label(feature.on ? "Turn off" : "Keep this Mac awake",
                      systemImage: feature.on ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.system(size: 13, weight: .medium)).padding(.horizontal, 14).frame(height: 32)
                    .background(Capsule().fill(Color(white: feature.on ? 0.30 : 0.17)))
            }
            .buttonStyle(Pressable())
            Text(feature.on ? "The display will not sleep on its own." : "Off")
                .font(.system(size: 11)).foregroundStyle(Color(white: 0.6))
        }
    }
}
