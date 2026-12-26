import CoreBluetooth
import IOBluetooth
import PadCore
import SwiftUI

/// Connected Bluetooth devices with their batteries. Off until switched on, because
/// Bluetooth needs the user's permission. Nothing is read unless the view shows.
final class DevicesFeature: IslandFeature, ObservableObject {
    let id = "devices"
    @Published private(set) var access = Access.notAsked
    @Published private(set) var devices: [BluetoothDevice] = []
    private var running = false
    private var asking: BluetoothQuestion?
    private var watch: BluetoothWatch?
    /// Views on screen: one may appear before the one it replaces is gone.
    private var viewers = 0
    private var reading = false, again = false
    /// The last report, so batteries do not blink out while the next one is made.
    private var report: [BluetoothDevice] = []
    /// Those the framework listed last.
    private var known: Set<String> = []
    private let work = DispatchQueue(label: "local.padlark.devices", qos: .userInitiated)

    var tool: IslandTool? {
        IslandTool(id: id, title: "Devices", symbol: "headphones") { [self] in AnyView(DevicesView(feature: self)) }
    }

    func start(_ model: IslandModel) {
        running = true
        check()
    }

    func stop() {
        running = false
        (asking, watch, access) = (nil, nil, .notAsked)
        (devices, report, known) = ([], [], [])
    }

    /// Shows made-up devices, for rendering.
    func preview(_ access: Access, _ devices: [BluetoothDevice] = []) { (self.access, self.devices) = (access, devices) }

    func ask() {
        // Without its explanation in Info.plist, asking would end the app.
        guard running, CBManager.authorization == .notDetermined,
              Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil else { return check() }
        access = .waiting
        asking = BluetoothQuestion { [weak self] in
            guard CBManager.authorization != .notDetermined else { return }
            self?.asking = nil
            self?.check()
        }
    }

    /// Looks at the permission, which never asks for it.
    private func check() {
        guard running else { return }
        let next: Access = switch CBManager.authorization {
        case .allowedAlways: .granted
        case .notDetermined: asking == nil ? .notAsked : .waiting
        default: .denied
        }
        if access != next { access = next }
        follow()
    }

    func appeared() {
        viewers += 1
        check()
    }

    func disappeared() {
        viewers -= 1
        follow()
    }

    private func follow() {
        guard running, viewers > 0, access == .granted else { return watch = nil }
        if watch == nil {
            watch = BluetoothWatch { [weak self] in self?.read() }
            read()
        }
    }

    private func read() {
        guard let watch else { return }
        // What is known at once; the report takes a moment.
        show(watch.connected())
        guard !reading else { return again = true }
        reading = true
        work.async { [weak self] in
            // The system's own report: the frameworks do not give battery levels.
            let report = output(of: "/usr/sbin/system_profiler", ["-json", "-timeout", "5", "SPBluetoothDataType"], within: 10)
                .map(BluetoothDevice.report)
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = false
                if let watch = self.watch {
                    if let report { self.report = report }
                    // Again, as some may have come or gone meanwhile.
                    self.show(watch.connected())
                }
                if self.again {
                    self.again = false
                    self.read()
                }
            }
        }
    }

    private func show(_ connected: [BluetoothDevice]) {
        let ids = Set(connected.map(\.id))
        report = BluetoothDevice.kept(report, before: known, now: ids)
        known = ids
        let next = BluetoothDevice.merged(connected, with: report)
        if next != devices { devices = next }
    }
}

/// Making a central is what has macOS ask.
private final class BluetoothQuestion: NSObject, CBCentralManagerDelegate {
    private let answered: () -> Void
    private var central: CBCentralManager?

    init(_ answered: @escaping () -> Void) {
        self.answered = answered
        super.init()
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        // Later, as the answer lets go of this object.
        DispatchQueue.main.async { [answered] in answered() }
    }
}

/// Tells when a device comes or goes. Make one only with permission: it would ask.
private final class BluetoothWatch: NSObject {
    private let changed: () -> Void
    private var connects: IOBluetoothUserNotification?
    private var disconnects: [String: IOBluetoothUserNotification] = [:]
    private var pending: DispatchWorkItem?

    init(_ changed: @escaping () -> Void) {
        self.changed = changed
        super.init()
        connects = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
    }

    deinit {
        connects?.unregister()
        disconnects.values.forEach { $0.unregister() }
        pending?.cancel()
    }

    func connected() -> [BluetoothDevice] {
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return paired.filter { $0.isConnected() }.compactMap { device in
            guard let address = device.addressString else { return nil }
            if disconnects[address] == nil {
                disconnects[address] = device.register(forDisconnectNotification: self, selector: #selector(gone(_:device:)))
            }
            return BluetoothDevice(address: address, name: device.name ?? "Unnamed device", kind: Self.kind(device))
        }
    }

    private static func kind(_ device: IOBluetoothDevice) -> BluetoothDevice.Kind {
        switch Int(device.deviceClassMajor) {
        case kBluetoothDeviceClassMajorAudio: return .audio
        case kBluetoothDeviceClassMajorPhone: return .phone
        case kBluetoothDeviceClassMajorComputer: return .computer
        case kBluetoothDeviceClassMajorPeripheral:
            if device.name?.localizedCaseInsensitiveContains("trackpad") == true { return .trackpad }
            // The upper two of its six bits: keyboard, pointer.
            let minor = device.deviceClassMinor
            return minor & 0x10 != 0 ? .keyboard : minor & 0x20 != 0 ? .mouse : minor & 0x0F != 0 ? .controller : .other
        default: return .other
        }
    }

    @objc private func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) { soon() }

    @objc private func gone(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        note.unregister()
        device.addressString.map { disconnects[$0] = nil }
        soon()
    }

    /// Those already connected are all reported at the start.
    private func soon() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.changed() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}

struct DevicesView: View {
    @ObservedObject var feature: DevicesFeature

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { feature.appeared() }
            .onDisappear { feature.disappeared() }
    }

    @ViewBuilder private var content: some View {
        switch feature.access {
        case .notAsked:
            ToolMessage(symbol: "headphones", title: "Your Bluetooth devices, here",
                        text: "Padlark needs Bluetooth access to list what is connected.") {
                SmallButton("Allow\u{2026}") { feature.ask() }
            }
        case .waiting:
            ToolMessage(symbol: "headphones", title: "Waiting for Bluetooth access",
                        text: "macOS asks you first. Padlark only lists what is connected.") {}
        case .denied:
            ToolMessage(symbol: "lock", title: "No access to Bluetooth",
                        text: "Allow Padlark under Privacy & Security > Bluetooth.") {
                SmallButton("Open Settings") { openPrivacy("Privacy_Bluetooth") }
            }
        case .granted:
            if feature.devices.isEmpty {
                ToolMessage(symbol: "headphones", title: "Nothing connected", text: "Connected Bluetooth devices show up here.") {}
            } else {
                ToolList {
                    ForEach(feature.devices) { device in
                        ToolRow {
                            Image(systemName: device.symbol).frame(width: 20)
                            Text(verbatim: device.name)
                            Spacer(minLength: 4)
                            HStack(spacing: 10) { ForEach(device.battery, id: \.self) { Text(verbatim: $0) } }
                                .monospacedDigit().foregroundStyle(Ink.dim).fixedSize().padding(.trailing, 6)
                        }
                    }
                }
            }
        }
    }
}
