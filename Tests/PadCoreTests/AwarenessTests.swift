import Foundation
import Testing
@testable import PadCore

private let start = Date(timeIntervalSince1970: 1_798_000_000)

private func meeting(_ title: String = "m", at minutes: Double, lasting: Double = 30, allDay: Bool = false) -> Meeting {
    Meeting(id: title, title: title, start: start + minutes * 60, end: start + (minutes + lasting) * 60, allDay: allDay)
}

@Test func meetingSignRunsFromTenMinutesBeforeUntilJustAfterTheStart() {
    let plan = MeetingPlan([meeting(at: 0)])
    #expect(plan.sign(at: start - 601) == nil)
    #expect(plan.sign(at: start - 600) != nil)
    #expect(plan.sign(at: start + 119) != nil)
    #expect(plan.sign(at: start + 120) == nil)
    #expect(plan.row(at: start - 3601) == nil)
    #expect(plan.row(at: start - 3600) != nil)
    #expect(plan.row(at: start + 599) != nil)
    #expect(plan.row(at: start + 600) == nil)
}

@Test func meetingMinutesAreCoarse() {
    let next = meeting(at: 0)
    #expect(MeetingPlan.minutes(to: next, at: start - 601) == nil)
    #expect(MeetingPlan.minutes(to: next, at: start - 600) == 10)
    #expect(MeetingPlan.minutes(to: next, at: start - 541) == 10)
    #expect(MeetingPlan.minutes(to: next, at: start - 540) == 9)
    #expect(MeetingPlan.minutes(to: next, at: start - 1) == 1)
    #expect(MeetingPlan.minutes(to: next, at: start + 60) == 0)
}

@Test func meetingWakesOncePerChange() {
    let plan = MeetingPlan([meeting(at: 0), meeting("day", at: -60, lasting: 1440, allDay: true)])
    var now = start - 7200, wakes: [Double] = []
    while let next = plan.nextChange(after: now) {
        wakes.append(next.timeIntervalSince(start))
        now = next
    }
    #expect(wakes == [-3600] + stride(from: -600.0, through: 0, by: 60) + [120, 600, 1800])
    #expect(MeetingPlan().nextChange(after: start) == nil)
}

@Test func meetingAboutToStartWinsOverOneUnderWay() {
    let plan = MeetingPlan([meeting("later", at: 14), meeting("now", at: 0)])
    #expect(plan.row(at: start + 200)?.title == "now")
    #expect(plan.row(at: start + 300)?.title == "later")
    // Too short to last until its row would go.
    #expect(MeetingPlan([meeting(at: 0, lasting: 5)]).row(at: start + 400) == nil)
    // An event without a length still gets its sign.
    #expect(MeetingPlan([meeting(at: 0, lasting: 0)]).sign(at: start + 30) != nil)
}

@Test func remainingEventsAreTodaysAndNotOver() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let noon = calendar.startOfDay(for: start) + 43_200, offset = noon.timeIntervalSince(start) / 60
    let plan = MeetingPlan([meeting("day", at: offset - 720, lasting: 1440, allDay: true), meeting("over", at: offset - 60),
                            meeting("on", at: offset - 10), meeting("late", at: offset + 700), meeting("tomorrow", at: offset + 721)])
    #expect(plan.remaining(at: noon, calendar: calendar).map(\.title) == ["on", "late", "day"])
}

@Test func meetingLinksAreHttpsAndKnown() {
    func find(_ notes: String, url: String? = nil, location: String? = nil) -> String? {
        MeetingLink.find(url: url.flatMap(URL.init), location: location, notes: notes)?.absoluteString
    }
    #expect(find("Join: https://us02web.zoom.us/j/123?pwd=a.") == "https://us02web.zoom.us/j/123?pwd=a")
    #expect(find(#"<a href="https://teams.microsoft.com/l/meetup-join/x?a=1&amp;b=2">Join</a>"#)
        == "https://teams.microsoft.com/l/meetup-join/x?a=1&b=2")
    #expect(find("Agenda https://example.com/a then (https://meet.google.com/abc)") == "https://meet.google.com/abc")
    #expect(find("https://meet.google.com/notes", url: "https://zoom.us/j/1", location: "https://webex.com/x") == "https://zoom.us/j/1")
    #expect(find("https://meet.google.com/notes", url: "https://example.com/1") == "https://meet.google.com/notes")
    for bad in ["http://zoom.us/j/1", "https://evilzoom.us/j/1", "https://zoom.us.example.com/j/1", "https://zoom.us@example.com/j/1",
                "https://me@zoom.us/j/1", "https://zoom.us", "zoommtg://zoom.us/join", "Room 4", ""] {
        #expect(find(bad) == nil, "\(bad)")
    }
}

@Test func networkFlapsAreNotNews() {
    var link = SteadyLink()
    link.saw(online: true, at: 0)
    #expect(link.wait(at: 0) == nil)
    link.saw(online: false, at: 10)
    #expect(link.wait(at: 10) == SteadyLink.lostAfter)
    link.saw(online: true, at: 11)
    #expect(link.wait(at: 11) == nil && link.settle(at: 14) == nil)
    // Another report of the same does not start the wait again.
    link.saw(online: false, at: 20)
    link.saw(online: false, at: 22)
    #expect(link.settle(at: 23) == nil && link.settle(at: 24) == false)
    #expect(link.settle(at: 30) == nil)
    link.saw(online: true, at: 40)
    #expect(link.wait(at: 40) == SteadyLink.backAfter && link.settle(at: 41) == true)
}

@Test func startingOfflineIsNotNewsButComingBackIs() {
    var link = SteadyLink()
    link.saw(online: false, at: 0)
    #expect(link.settle(at: 9) == nil)
    link.saw(online: true, at: 10)
    #expect(link.settle(at: 11) == true)
}

@Test func sleepIsNoNetworkNews() {
    var link = SteadyLink()
    link.saw(online: true, at: 0)
    link.slept(at: 100)
    link.saw(online: false, at: 100.5)
    #expect(link.settle(at: 106) == nil)        // still falling asleep, or awake in the dark
    link.woke(at: 110)
    #expect(link.wait(at: 110) == SteadyLink.wakeQuiet)
    link.saw(online: true, at: 113)
    #expect(link.wait(at: 113) == nil && link.settle(at: 120) == nil)
}

@Test func wakingWithoutTheNetworkIsToldOnce() {
    var link = SteadyLink()
    link.saw(online: true, at: 0)
    link.slept(at: 100)
    link.woke(at: 101)
    // Back, then lost just before the quiet ends: it must last from there.
    link.saw(online: false, at: 102)
    link.saw(online: true, at: 104)
    link.saw(online: false, at: 110)
    #expect(link.settle(at: 111) == nil && link.wait(at: 111) == 3)
    #expect(link.settle(at: 114) == false && link.settle(at: 115) == nil)
    // Sleep that never came does not silence it for good.
    link.slept(at: 200)
    link.saw(online: true, at: 201)
    #expect(link.settle(at: 202) == nil && link.settle(at: 200 + SteadyLink.sleepQuiet) == true)
}

@Test func onlyNewAudioDevicesArrive() {
    var arrivals = AudioArrivals()
    #expect(arrivals.update(["a": "Old"], at: 0) == [])
    #expect(arrivals.update(["a": "Old", "b": "Buds"], at: 1) == ["Buds"])
    #expect(arrivals.update(["a": "Old", "b": "Buds"], at: 2) == [])
    // Gone for a moment, then for good.
    #expect(arrivals.update(["a": "Old"], at: 3) == [])
    #expect(arrivals.update(["a": "Old", "b": "Buds"], at: 5) == [])
    #expect(arrivals.update([:], at: 10) == [])
    #expect(arrivals.update(["b": "Buds"], at: 60) == ["Buds"])
}

@Test func recordersAreKnownByIdentifier() {
    #expect(ScreenRecorders.isRecorder("com.obsproject.obs-studio"))
    #expect(ScreenRecorders.isRecorder("net.telestream.ScreenFlow10"))
    #expect(!ScreenRecorders.isRecorder("com.apple.QuickTimePlayerX"))
    #expect(!ScreenRecorders.isRecorder(nil))
}

@Test func bluetoothReportGivesConnectedDevicesAndBatteries() {
    let json = #"""
    {"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_on"},
     "device_connected":[{"Buds":{"device_address":"AA:BB:CC:00:00:01","device_minorType":"Headphones",
       "device_batteryLevelLeft":"80%","device_batteryLevelRight":"85%","device_batteryLevelCase":"60%"}},
      {"Keys":{"device_address":"AA:BB:CC:00:00:02","device_minorType":"Keyboard","device_batteryLevelMain":"71%"}},
      {"Broken":{"device_minorType":"Mouse"}},{"Odd":"text"}],
     "device_not_connected":[{"Away":{"device_address":"AA:BB:CC:00:00:03"}}]}]}
    """#
    let report = BluetoothDevice.report(Data(json.utf8))
    #expect(report.map(\.name) == ["Buds", "Keys"])
    #expect(report.first?.battery == ["L 80%", "R 85%", "Case 60%"])
    #expect(BluetoothDevice.report(Data("[]".utf8)).isEmpty)
    #expect(BluetoothDevice.report(Data()).isEmpty)

    let known = [BluetoothDevice(address: "aa-bb-cc-00-00-01", name: "Buds", kind: .audio), BluetoothDevice(address: "aa-bb-cc-00-00-09", name: "A mouse", kind: .mouse)]
    let merged = BluetoothDevice.merged(known, with: report)
    #expect(merged.map(\.name) == ["A mouse", "Buds", "Keys"])
    #expect(merged.map(\.battery.count) == [0, 3, 1])
}

@Test func anOldReportKeepsWhatOnlyItKnows() {
    let report = ["01", "02", "03"].map { BluetoothDevice(address: $0, name: $0) }
    // 02 was seen to go; 03 the framework never listed.
    #expect(BluetoothDevice.kept(report, before: ["01", "02"], now: ["01"]).map(\.id) == ["01", "03"])
    #expect(BluetoothDevice.kept(report, before: [], now: []).count == 3)
}

@Test func diskIsReadNowAndThen() {
    #expect(SystemReading.diskIsDue(last: nil, at: 5))
    #expect(!SystemReading.diskIsDue(last: 5, at: 34))
    #expect(SystemReading.diskIsDue(last: 5, at: 35))
}

@Test func deviceNamesAreShortAndHaveSymbols() {
    #expect(BluetoothDevice.shortName("Ann\u{2019}s AirPods Pro") == "AirPods Pro")
    #expect(BluetoothDevice.shortName("Ann's AirPods") == "AirPods")
    #expect(BluetoothDevice.shortName("WH-1000XM5") == "WH-1000XM5")
    #expect(BluetoothDevice.symbol(name: "AirPods Pro", kind: .other) == "airpodspro")
    #expect(BluetoothDevice.symbol(name: "Thing", kind: .audio) == "headphones")
}

@Test func ratesComeFromTwoReadings() {
    func reading(_ at: Double, busy: UInt32, idle: UInt32, _ network: [String: (received: UInt32, sent: UInt32)]) -> SystemReading {
        SystemReading(at: at, busy: busy, idle: idle, network: network, memoryUsed: 1, memoryTotal: 2, diskFree: 1, diskTotal: 2)
    }
    let first = reading(0, busy: 100, idle: 100, ["en0": (UInt32.max - 999, 0)])
    // The totals start over, and an interface that has just appeared has no rate yet.
    let second = reading(2, busy: 130, idle: 170, ["en0": (1000, 500), "en7": (9_000_000, 9_000_000)])
    #expect(second.cpu(since: first) == 0.3)
    #expect(second.traffic(since: first)?.down == 1000)
    #expect(second.traffic(since: first)?.up == 250)
    #expect(first.cpu(since: first) == nil)
    #expect(first.traffic(since: first) == nil)
}

@Test func amountsAreShort() {
    #expect(Amount.rate(-1) == "0 KB/s")
    #expect(Amount.rate(340_400) == "340 KB/s")
    #expect(Amount.rate(999_600) == "1.0 MB/s")
    #expect(Amount.rate(118e6) == "118 MB/s")
    #expect(Amount.memory(17_179_869_184) == "16 GB")
    #expect(Amount.memory(9.8 * 1_073_741_824) == "9.8 GB")
    #expect(Amount.disk(212e9) == "212 GB")
    #expect(Amount.disk(1.4e12) == "1.4 TB")
}
