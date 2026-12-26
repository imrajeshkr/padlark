/// The battery, from the system's power source description.
public struct BatteryState: Equatable, Sendable {
    public var percent: Int
    public var charging, pluggedIn: Bool
    /// Until empty or full, when the system has an estimate.
    public var minutes: Int?

    public init(percent: Int, charging: Bool, pluggedIn: Bool, minutes: Int? = nil) {
        (self.percent, self.charging, self.pluggedIn, self.minutes) = (percent, charging, pluggedIn, minutes)
    }

    /// Nil for a source that is not an internal battery.
    public init?(description: [String: Any]) {
        guard description["Type"] as? String == "InternalBattery",
              let current = description["Current Capacity"] as? Int,
              let full = description["Max Capacity"] as? Int, full > 0 else { return nil }
        percent = min(max((current * 100 + full / 2) / full, 0), 100)
        charging = description["Is Charging"] as? Bool ?? false
        pluggedIn = description["Power Source State"] as? String == "AC Power"
        let estimate = description[charging ? "Time to Full Charge" : "Time to Empty"] as? Int ?? -1
        minutes = estimate > 0 && (charging || !pluggedIn) ? estimate : nil
    }

    /// "45 min", or "1:05 h" from an hour up.
    public var time: String? {
        minutes.map { $0 < 60 ? "\($0) min" : "\($0 / 60):\($0 % 60 < 10 ? "0" : "")\($0 % 60) h" }
    }

    /// Worth a line on the island without being asked.
    public var noteworthy: Bool { charging || (!pluggedIn && percent <= 20) }

    public var look: BatteryLook {
        let full = pluggedIn && percent >= 100
        // Plugged in but held below full is not charging, so it is not green.
        return BatteryLook(percent: percent, bolt: charging || pluggedIn, green: charging || full)
    }

    /// For a screen reader, so colour is not the only cue.
    public var spoken: String {
        let state = charging ? "charging" : !pluggedIn ? "on battery"
            : percent >= 100 ? "full, plugged in" : "plugged in, not charging"
        return "Battery \(percent) percent, \(state)"
    }
}

/// What the battery picture shows.
public struct BatteryLook: Equatable, Sendable {
    public var percent: Int
    public var bolt, green: Bool

    public init(percent: Int, bolt: Bool, green: Bool) { (self.percent, self.bolt, self.green) = (percent, bolt, green) }
}
