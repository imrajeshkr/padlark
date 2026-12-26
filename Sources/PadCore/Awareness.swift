import Foundation

/// Network up or down, once it has stayed that way: brief flaps go unmentioned.
public struct SteadyLink: Equatable, Sendable {
    static let lostAfter = 4.0, backAfter = 1.0
    /// After waking, the network needs a while to be itself again.
    static let wakeQuiet = 10.0
    /// Should waking never be reported, as when sleep is called off.
    static let sleepQuiet = 120.0

    private var told: Bool?
    private var latest: (online: Bool, since: Double)?
    private var quietUntil = 0.0

    public init() {}

    public static func == (a: Self, b: Self) -> Bool {
        a.told == b.told && a.latest?.online == b.latest?.online && a.latest?.since == b.latest?.since && a.quietUntil == b.quietUntil
    }

    public mutating func saw(online: Bool, at now: Double) {
        if latest?.online != online { latest = (online, now) }
        // How things are at the start is no news.
        if told == nil { told = online }
    }

    /// Nothing is told until some time after waking; then only what differs from now.
    public mutating func slept(at now: Double) { quietUntil = now + Self.sleepQuiet }
    public mutating func woke(at now: Double) { quietUntil = now + Self.wakeQuiet }

    /// How long until there may be news; nil while there is nothing new.
    public func wait(at now: Double) -> Double? {
        guard let latest, latest.online != told else { return nil }
        return max(latest.since + (latest.online ? Self.backAfter : Self.lostAfter), quietUntil, now) - now
    }

    /// The new state, if it has lasted.
    public mutating func settle(at now: Double) -> Bool? {
        guard let wait = wait(at: now), wait < 0.01, let latest else { return nil }
        told = latest.online
        return latest.online
    }
}

/// Tells which audio devices are newly connected.
public struct AudioArrivals: Sendable {
    /// A headset that drops out and returns, as when its microphone starts, is not news.
    static let returning = 10.0

    private var present: Set<String>?
    private var left: [String: Double] = [:]

    public init() {}

    /// `devices` is name by unique id. The first call only takes stock.
    public mutating func update(_ devices: [String: String], at now: Double) -> [String] {
        let before = present, ids = Set(devices.keys)
        present = ids
        guard let before else { return [] }
        let new = ids.subtracting(before).filter { id in left[id].map { now - $0 > Self.returning } ?? true }
        for id in before.subtracting(ids) { left[id] = now }
        for id in ids { left[id] = nil }
        return Set(new.compactMap { devices[$0] }).sorted()
    }
}

/// Apps whose purpose is recording the screen.
public enum ScreenRecorders {
    /// Starts of bundle identifiers: some carry a version.
    private static let known = ["com.obsproject.obs-studio", "net.telestream.screenflow", "com.techsmith.camtasia",
                                "com.timpler.screenstudio", "com.loom.desktop"]

    public static func isRecorder(_ bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased() else { return false }
        return known.contains(where: id.hasPrefix)
    }
}

public struct BluetoothDevice: Equatable, Identifiable, Sendable {
    public enum Kind: Sendable { case audio, keyboard, mouse, trackpad, phone, computer, controller, other }

    /// The address, as bare lowercase digits.
    public let id: String
    public var name: String
    public var kind: Kind
    /// "85%", or "L 80%", "R 85%", "Case 60%".
    public var battery: [String]

    public init(address: String, name: String, kind: Kind = .other, battery: [String] = []) {
        id = String(address.lowercased().filter(\.isHexDigit))
        (self.name, self.kind, self.battery) = (name, kind, battery)
    }

    public var symbol: String { Self.symbol(name: name, kind: kind) }

    public static func symbol(name: String, kind: Kind) -> String {
        let name = name.lowercased()
        if name.contains("airpods") {
            return name.contains("max") ? "airpodsmax" : name.contains("pro") ? "airpodspro" : "airpods"
        }
        switch kind {
        case .audio: return "headphones"
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .phone: return "iphone"
        case .computer: return "laptopcomputer"
        case .controller: return "gamecontroller"
        case .other: return "wave.3.right"
        }
    }

    /// Without the owner: "Ann's AirPods Pro" is "AirPods Pro" beside the notch.
    public static func shortName(_ name: String) -> String {
        for mark in ["\u{2019}s ", "'s "] {
            if let range = name.range(of: mark), range.upperBound < name.endIndex { return String(name[range.upperBound...]) }
        }
        return name
    }

    /// The connected devices in `system_profiler -json SPBluetoothDataType`. Anything
    /// not understood is left out.
    public static func report(_ data: Data) -> [BluetoothDevice] {
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let sections = root?["SPBluetoothDataType"] as? [[String: Any]] ?? []
        return sections.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }.flatMap { $0 }.compactMap { name, value in
            guard let facts = value as? [String: Any], let address = facts["device_address"] as? String else { return nil }
            let battery = [("Main", ""), ("Left", "L "), ("Right", "R "), ("Case", "Case ")].compactMap { key, label in
                (facts["device_batteryLevel" + key] as? String).map { label + $0 }
            }
            return BluetoothDevice(address: address, name: name, kind: kind(facts["device_minorType"] as? String), battery: battery)
        }
    }

    private static func kind(_ type: String?) -> Kind {
        switch type?.lowercased() {
        case "headphones", "headset", "speaker", "handsfree": .audio
        case "keyboard": .keyboard
        case "mouse": .mouse
        case "trackpad", "magic trackpad": .trackpad
        case "phone", "smartphone": .phone
        case "gamepad", "joystick": .controller
        default: .other
        }
    }

    /// What to keep of an older report: not the devices that were seen to go. Those only
    /// the report knows stay until there is a new one.
    public static func kept(_ report: [BluetoothDevice], before: Set<String>, now: Set<String>) -> [BluetoothDevice] {
        let gone = before.subtracting(now)
        return report.filter { !gone.contains($0.id) }
    }

    /// The devices known at once, completed with what the slower report says.
    public static func merged(_ known: [BluetoothDevice], with report: [BluetoothDevice]) -> [BluetoothDevice] {
        var result = known
        for device in report {
            if let index = result.firstIndex(where: { $0.id == device.id }) {
                result[index].battery = device.battery
                if result[index].kind == .other { result[index].kind = device.kind }
            } else {
                result.append(device)
            }
        }
        return result.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }
}

/// Two readings of the system's running totals make one set of rates.
public struct SystemReading: Equatable, Sendable {
    public var at: Double
    public var busy, idle: UInt32
    /// Bytes received and sent by interface; these totals start over at 4 GB.
    public var network: [String: (received: UInt32, sent: UInt32)]
    public var memoryUsed, memoryTotal, diskFree, diskTotal: Double

    public init(at: Double, busy: UInt32, idle: UInt32, network: [String: (received: UInt32, sent: UInt32)],
                memoryUsed: Double, memoryTotal: Double, diskFree: Double, diskTotal: Double) {
        (self.at, self.busy, self.idle, self.network) = (at, busy, idle, network)
        (self.memoryUsed, self.memoryTotal, self.diskFree, self.diskTotal) = (memoryUsed, memoryTotal, diskFree, diskTotal)
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.at == b.at && a.busy == b.busy && a.idle == b.idle && a.memoryUsed == b.memoryUsed && a.diskFree == b.diskFree
            && a.network.mapValues { [$0.received, $0.sent] } == b.network.mapValues { [$0.received, $0.sent] }
    }

    /// Free space moves slowly and is dear to ask for.
    public static func diskIsDue(last: Double?, at now: Double) -> Bool { last.map { now - $0 >= 30 } ?? true }

    /// The busy share of all processors since `earlier`.
    public func cpu(since earlier: SystemReading) -> Double? {
        let busy = Double(busy &- earlier.busy), idle = Double(idle &- earlier.idle)
        return busy + idle > 0 ? busy / (busy + idle) : nil
    }

    /// Bytes a second since `earlier`, on the interfaces present both times.
    public func traffic(since earlier: SystemReading) -> (down: Double, up: Double)? {
        let seconds = at - earlier.at
        guard seconds > 0 else { return nil }
        var down = 0.0, up = 0.0
        for (name, now) in network {
            guard let before = earlier.network[name] else { continue }
            down += Double(now.received &- before.received)
            up += Double(now.sent &- before.sent)
        }
        return (down / seconds, up / seconds)
    }
}

public enum Amount {
    /// "0 KB/s", "340 KB/s", "1.2 MB/s": nothing finer, so an idle line is still.
    public static func rate(_ bytes: Double) -> String {
        if bytes < 999_500 { return "\(Int((max(bytes, 0) / 1000).rounded())) KB/s" }
        let mega = bytes / 1e6
        return mega < 9.95 ? String(format: "%.1f MB/s", mega) : "\(Int(mega.rounded())) MB/s"
    }

    /// Memory in units of 1024, as Activity Monitor has it.
    public static func memory(_ bytes: Double) -> String { giga(bytes / 1_073_741_824) }
    /// Disks in units of 1000, as Finder has it.
    public static func disk(_ bytes: Double) -> String {
        bytes >= 999.5e9 ? String(format: "%.1f TB", bytes / 1e12) : giga(bytes / 1e9)
    }

    private static func giga(_ value: Double) -> String {
        value < 9.95 && value != value.rounded() ? String(format: "%.1f GB", value) : "\(Int(value.rounded())) GB"
    }
}
