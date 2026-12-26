import AppKit
import CoreAudio
import CoreMediaIO
import Network
import PadCore

/// A dot while any app uses a microphone or a camera.
final class MicCameraFeature: IslandFeature {
    let id = "micCamera"
    private weak var model: IslandModel?
    private lazy var watch = HardwareWatch { [weak self] in self?.lookSoon() }
    private var pending: DispatchWorkItem?
    private var shown: (mic: Bool, camera: Bool) = (false, false)

    func start(_ model: IslandModel) {
        self.model = model
        look()
    }

    func stop() {
        model = nil
        pending?.cancel()
        watch.watch([])
        shown = (false, false)
    }

    /// Apps often try a device for an instant; only what lasts is shown.
    private func lookSoon() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.look() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func look() {
        guard let model else { return }
        let mic = Self.microphone(), cameras = Cameras.all()
        watch.watch(Set(mic.watch + [Cameras.list]
            + cameras.map { .init(camera: true, object: $0, selector: UInt32(kCMIODevicePropertyDeviceIsRunningSomewhere)) }))
        let next = (mic: mic.running, camera: cameras.contains(where: Cameras.isRunning))
        guard next != shown else { return }
        shown = next
        let look = Self.look(mic: next.mic, camera: next.camera)
        model.animate(opening: look != nil) {
            model.board.stay(id, look?.sign)
            model.board.row(id, look?.row)
        }
    }

    /// Whether any app takes sound in, and what to watch to know when that changes.
    /// Only the state is read; no input is opened.
    private static func microphone() -> (running: Bool, watch: [HardwareWatch.Item]) {
        let objects: [AudioObjectID], list: HardwareWatch.Item, selector: UInt32
        if #available(macOS 14.2, *) {
            (list, selector) = (AudioDevices.processes, kAudioProcessPropertyIsRunningInput)
            objects = AudioDevices.objects(kAudioHardwarePropertyProcessObjectList)
        } else {
            // Before that only devices tell. One that also plays sound says it is
            // running for that too, a false alarm, so only pure inputs count.
            (list, selector) = (AudioDevices.list, kAudioDevicePropertyDeviceIsRunningSomewhere)
            objects = AudioDevices.all().filter {
                AudioDevices.hasStreams($0, kAudioObjectPropertyScopeInput)
                    && !AudioDevices.hasStreams($0, kAudioObjectPropertyScopeOutput)
            }
        }
        return (objects.contains { AudioDevices.number($0, selector) ?? 0 != 0 },
                [list] + objects.map { .init(camera: false, object: $0, selector: selector) })
    }

    static func look(mic: Bool, camera: Bool) -> (sign: Sign, row: NowRow)? {
        guard mic || camera else { return nil }
        let symbol = camera ? "video.fill" : "mic.fill"
        return (Sign(rank: 0, leading: .symbol("circlebadge.fill"), trailing: .symbol(symbol)),
                NowRow(rank: 5, symbol: symbol, title: mic && camera ? "Camera, mic" : camera ? "Camera" : "Microphone",
                       detail: .text("In use")))
    }
}

/// A steady sign while an app made for recording the screen is open. Whether it is
/// recording at the moment is not something the system tells.
final class RecorderFeature: IslandFeature {
    let id = "recorder"
    static let sign = Sign(rank: 0, leading: .symbol("record.circle"), trailing: .symbol("display"))
    static let row = NowRow(rank: 6, symbol: "record.circle", title: "Recorder", detail: .text("Open"))
    private weak var model: IslandModel?
    private var apps: NSKeyValueObservation?
    /// The recorders running, each watched for joining or leaving the Dock.
    private var recorders: [NSRunningApplication: NSKeyValueObservation] = [:]
    private var shown = false

    func start(_ model: IslandModel) {
        self.model = model
        apps = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { self?.look() }
        }
        look()
    }

    func stop() {
        apps?.invalidate()
        recorders.values.forEach { $0.invalidate() }
        (apps, recorders, model, shown) = (nil, [:], nil, false)
    }

    private func look() {
        guard let model else { return }
        let running = NSWorkspace.shared.runningApplications.filter { ScreenRecorders.isRecorder($0.bundleIdentifier) }
        for gone in Set(recorders.keys).subtracting(running) { recorders.removeValue(forKey: gone)?.invalidate() }
        for app in running where recorders[app] == nil {
            recorders[app] = app.observe(\.activationPolicy) { [weak self] _, _ in
                DispatchQueue.main.async { self?.look() }
            }
        }
        // One that only waits in the menu bar all day is not open.
        let open = running.contains { $0.activationPolicy == .regular }
        guard open != shown else { return }
        shown = open
        model.animate(opening: open) {
            model.board.stay(id, open ? Self.sign : nil)
            model.board.row(id, open ? Self.row : nil)
        }
    }
}

/// Flashes when the network goes away or comes back.
final class NetworkFeature: IslandFeature {
    let id = "network"
    private weak var model: IslandModel?
    private var monitor: NWPathMonitor?
    private var link = SteadyLink()
    private var pending: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var uptime: Double { ProcessInfo.processInfo.systemUptime }

    static func sign(online: Bool) -> Sign {
        Sign(rank: 0, leading: .symbol(online ? "network" : "network.slash"), trailing: .text(online ? "Online" : "Offline"))
    }

    func start(_ model: IslandModel) {
        self.model = model
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            guard let self, let monitor, monitor === self.monitor else { return }
            link.saw(online: path.status == .satisfied, at: uptime)
            check()
        }
        self.monitor = monitor
        // Sleep takes the network down and waking brings it back: no news.
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                link.slept(at: uptime)
                check()
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                link.woke(at: uptime)
                check()
            },
        ]
        monitor.start(queue: .main)
    }

    func stop() {
        monitor?.cancel()
        pending?.cancel()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        (monitor, model, link, observers) = (nil, nil, SteadyLink(), [])
    }

    /// Tells what is settled, or looks again when it would be.
    private func check() {
        pending?.cancel()
        pending = nil
        if let news = link.settle(at: uptime) { model?.flash(id, Self.sign(online: news)) }
        guard let wait = link.wait(at: uptime) else { return }
        let work = DispatchWorkItem { [weak self] in self?.check() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }
}

/// Flashes the name of Bluetooth headphones or speakers as they connect. They are
/// seen as audio devices, which takes no Bluetooth access.
final class BluetoothAudioFeature: IslandFeature {
    let id = "bluetoothAudio"
    private weak var model: IslandModel?
    private lazy var watch = HardwareWatch { [weak self] in self?.look() }
    private var arrivals = AudioArrivals()

    static func sign(_ name: String) -> Sign {
        Sign(rank: 0, leading: .symbol(BluetoothDevice.symbol(name: name, kind: .audio)),
             trailing: .text(BluetoothDevice.shortName(name)))
    }

    func start(_ model: IslandModel) {
        self.model = model
        watch.watch([AudioDevices.list])
        look()
    }

    func stop() {
        watch.watch([])
        (model, arrivals) = (nil, AudioArrivals())
    }

    private func look() {
        guard let model else { return }
        var connected: [String: String] = [:]
        for device in AudioDevices.all() where AudioDevices.hasStreams(device, kAudioObjectPropertyScopeOutput) {
            let transport = AudioDevices.number(device, kAudioDevicePropertyTransportType)
            guard transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
                  let uid = AudioDevices.text(device, kAudioDevicePropertyDeviceUID),
                  let name = AudioDevices.text(device, kAudioObjectPropertyName) else { continue }
            connected[uid] = name
        }
        if let name = arrivals.update(connected, at: ProcessInfo.processInfo.systemUptime).first {
            model.flash(id, Self.sign(name))
        }
    }
}
