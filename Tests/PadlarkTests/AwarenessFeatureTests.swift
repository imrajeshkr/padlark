import AppKit
import PadCore
import SwiftUI
import Testing
@testable import Padlark

@MainActor @Test func meetingSignAndRowSayTheSame() {
    let now = Date(timeIntervalSince1970: 1_798_000_000), link = URL(string: "https://zoom.us/j/1")
    let plan = MeetingPlan([Meeting(id: "a", title: "Plans", start: now + 450, end: now + 2000, link: link)])
    #expect(MeetingsFeature.sign(plan, at: now)?.trailing == .text("in 8 min"))
    #expect(MeetingsFeature.row(plan, at: now)?.detail == .text("8 min"))
    #expect(MeetingsFeature.row(plan, at: now)?.action == "video.fill")
    #expect(MeetingsFeature.sign(plan, at: now + 460)?.trailing == .text("Now"))
    #expect(MeetingsFeature.sign(plan, at: now - 200) == nil)
    #expect(MeetingsFeature.row(plan, at: now - 200) != nil)
}

@MainActor @Test func microphoneAndCameraShareOneSign() {
    #expect(MicCameraFeature.look(mic: false, camera: false) == nil)
    #expect(MicCameraFeature.look(mic: true, camera: false)?.sign.compact == .symbol("circlebadge.fill"))
    #expect(MicCameraFeature.look(mic: true, camera: true)?.sign.trailing == .symbol("video.fill"))
}

/// Reads this Mac's totals, which need no permission.
@Test func systemReadingIsPlausible() throws {
    let reading = try #require(SystemReading.now(disk: SystemReading.disk()))
    #expect(reading.memoryUsed > 0 && reading.memoryUsed < reading.memoryTotal * 1.5)
    #expect(reading.diskFree > 0 && reading.diskFree <= reading.diskTotal)
    #expect(reading.idle > 0)
}

@Test func aCommandIsReadToItsEndOrEndedInTime() {
    #expect(output(of: "/bin/echo", ["hello"], within: 5) == Data("hello\n".utf8))
    #expect(output(of: "/usr/bin/head", ["-c", "300000", "/dev/zero"], within: 5)?.count == 300_000)
    #expect(output(of: "/nonexistent", [], within: 1) == nil)
    let start = Date()
    #expect(output(of: "/bin/sleep", ["20"], within: 0.3) == nil)
    // Its child still holds the pipe.
    #expect(output(of: "/bin/sh", ["-c", "sleep 4 & exit 0"], within: 0.3) == nil)
    #expect(Date().timeIntervalSince(start) < 3)
}

@MainActor @Test func everySwitchHasAFeatureAndItsSymbolsExist() {
    #expect(Set(Island.switches.map(\.0)).count == Island.switches.count)
    #expect(Settings.islandAskFirst.isSubset(of: Island.switches.map(\.0)))
    let kinds: [BluetoothDevice.Kind] = [.audio, .keyboard, .mouse, .trackpad, .phone, .computer, .controller, .other]
    let symbols = kinds.map { BluetoothDevice.symbol(name: "", kind: $0) }
        + ["AirPods", "AirPods Pro", "AirPods Max"].map { BluetoothDevice.symbol(name: $0, kind: .audio) }
        + ["circlebadge.fill", "mic.fill", "video.fill", "record.circle", "display", "network", "network.slash", "calendar",
           "gauge.medium", "cpu", "memorychip", "internaldrive"]
    for symbol in symbols { #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)") }
}

@MainActor @Test func statsStopSamplingOnceTheirViewIsGone() async throws {
    _ = NSApplication.shared
    let feature = StatsFeature()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 120), styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0.01
    window.contentView = NSHostingView(rootView: StatsView(feature: feature))
    window.orderFrontRegardless()
    for _ in 0..<50 where feature.figures == nil { try await Task.sleep(for: .milliseconds(100)) }
    #expect(feature.figures != nil)
    window.contentView = NSView()
    try await Task.sleep(for: .milliseconds(500))
    // Cleared by hand: anything that appears now was sampled after the view went.
    feature.stop()
    try await Task.sleep(for: .seconds(5))
    #expect(feature.figures == nil)
    window.orderOut(nil)
}
