import AppKit
import CPrivate
import PadCore

// Reads what the app depends on, changes nothing, needs no permission.
if CommandLine.arguments.contains("--selftest") {
    let trackpads = MultitouchSource().start { _, _ in }
    func show(_ name: String, _ value: Float?) {
        print("\(name)=\(value.map { String($0) } ?? "unavailable")")
    }
    print("trackpads=\(trackpads.map(String.init) ?? "unavailable")")
    print("aspect=\(CTFirstAspect())")
    let surface = MultitouchSource().size(of: nil)
    print("surface mm=\(surface.width)x\(surface.height)")
    print("haptic actuators=\(MultitouchHaptics().count)")
    // Starting again is what happens after wake or a reconnect.
    let again = MultitouchSource().start { _, _ in }
    print("restart=\(again.map(String.init) ?? "unavailable") actuators=\(MultitouchHaptics().count)")
    show("volume", VolumeAction.outputDevice().flatMap(VolumeAction.volume(of:)))
    show("display brightness", DisplayServicesBrightness().value)
    show("keyboard brightness", KeyboardBacklight().value)
    for player in Player.allCases {
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.rawValue) != nil
        print("\(player)=\(installed ? "installed" : "not installed")")
    }
    let item = MediaAdapter.bundled.map { $0.nowPlaying() == nil ? "nothing playing" : "reads what is playing" }
    print("media adapter=\(item ?? "not bundled")")
    print("dock=\(CoreDock().available ? "available" : "unavailable")")
    print("shortcuts=\(shortcutNames().count)")
    let codes = KeyboardLayout.codes()
    print("key codes z=\(codes.z) zoomIn=\(codes.zoomIn) zoomOut=\(codes.zoomOut)")
    exit(0)
}

// Moves whatever is playing by this many seconds, to check seeking by hand.
if let flag = CommandLine.arguments.firstIndex(of: "--seek") {
    guard let seconds = CommandLine.arguments.dropFirst(flag + 1).first.flatMap({ Int($0) }),
          (-86_400...86_400).contains(seconds) else {
        print("usage: Padlark --seek <whole seconds, e.g. 5 or -5>")
        exit(2)
    }
    print(TrackSeeker().seek(by: seconds))
    exit(0)
}

// Drives a made-up track slide, to see that the pad's line is drawn and timed.
if let flag = CommandLine.arguments.firstIndex(of: "--check-scrub"), CommandLine.arguments.count > flag + 1 {
    checkScrub(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
    exit(0)
}

if CommandLine.arguments.contains("--check-ticks") {
    MainActor.assumeIsolated { checkTicks() }
    exit(0)
}

// Draws the pad's states, in light and dark mode, to a PNG for looking at.
if let flag = CommandLine.arguments.firstIndex(of: "--render-pad"), CommandLine.arguments.count > flag + 1 {
    renderPad(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
    exit(0)
}

if let flag = CommandLine.arguments.firstIndex(of: "--render-island"), CommandLine.arguments.count > flag + 1 {
    MainActor.assumeIsolated { renderIsland(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1])) }
    exit(0)
}

if let flag = CommandLine.arguments.firstIndex(of: "--render-battery"), CommandLine.arguments.count > flag + 1 {
    MainActor.assumeIsolated { renderBattery(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1])) }
    exit(0)
}

if let flag = CommandLine.arguments.firstIndex(of: "--render-files"), CommandLine.arguments.count > flag + 1 {
    MainActor.assumeIsolated { renderFileTools(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1])) }
    exit(0)
}

if let flag = CommandLine.arguments.firstIndex(of: "--render-extras"), CommandLine.arguments.count > flag + 1 {
    MainActor.assumeIsolated { renderExtras(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1])) }
    exit(0)
}

if let flag = CommandLine.arguments.firstIndex(of: "--render-timer"), CommandLine.arguments.count > flag + 1 {
    MainActor.assumeIsolated { renderTimer(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1])) }
    exit(0)
}

if let flag = CommandLine.arguments.firstIndex(of: "--render-aware"), CommandLine.arguments.count > flag + 1 {
    MainActor.assumeIsolated { renderAwareness(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1])) }
    exit(0)
}

if let flag = CommandLine.arguments.firstIndex(of: "--render-docs"), CommandLine.arguments.count > flag + 1 {
    MainActor.assumeIsolated { renderDocs(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1])) }
    exit(0)
}

if let flag = CommandLine.arguments.firstIndex(of: "--render-pages"), CommandLine.arguments.count > flag + 1 {
    MainActor.assumeIsolated { renderDocs(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]), pages: true) }
    exit(0)
}

// A mistyped or unknown option must not start a second copy of the app.
if let option = CommandLine.arguments.dropFirst().first, option.hasPrefix("--") {
    print("unknown option or missing value: \(option)")
    exit(2)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
// `pkill` and Ctrl-C quit properly too, so no synthetic modifier is left down.
let signalSources = [SIGTERM, SIGINT].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { app.terminate(nil) }
    source.resume()
    return source
}
app.run()
