import Testing
@testable import PadCore

/// 30 s into 100 s, reported at epoch 0.
private let song = NowPlaying(bundleIdentifier: "b", playing: true, durationMicros: 100e6, elapsedTimeMicros: 30e6,
                              timestampEpochMicros: 0, playbackRate: 1)

private func changed(_ edit: (inout NowPlaying) -> Void) -> NowPlaying {
    var item = song
    edit(&item)
    return item
}

@Test func readsTheAdapterOutput() {
    let parsed = NowPlaying.parse(#"{"bundleIdentifier":"b","playing":true,"durationMicros":100000000,"elapsedTimeMicros":30000000,"timestampEpochMicros":0,"playbackRate":1,"title":"x"}"#)
    #expect(parsed == song)
    #expect(NowPlaying.parse("null") == nil && NowPlaying.parse("Failed to load framework") == nil)
}

@Test func positionComesFromElapsedAndTimestamp() {
    #expect(song.position(at: 10) == 40)
    #expect(changed { $0.playing = false }.position(at: 10) == 30)
    #expect(changed { $0.playbackRate = 0 }.position(at: 10) == 40)      // stale rate on a playing item
    #expect(changed { $0.playbackRate = nil }.position(at: 10) == 40)
    #expect(changed { $0.playbackRate = 2 }.position(at: 10) == 50)
    #expect(changed { $0.timestampEpochMicros = nil }.position(at: 10) == 30)
    #expect(song.position(at: 500) == 100)
}

@Test func absurdValuesAreRefusedOrClamped() {
    var memory = SeekMemory()
    let huge = changed { $0.durationMicros = 1e300 }
    let endless = changed { $0.durationMicros = nil }
    #expect(huge.duration == nil && memory.target(huge, by: 5, at: 0) == nil)
    #expect(changed { $0.durationMicros = 1e13 }.duration == nil)
    #expect(memory.target(endless, by: 5, at: 0) == nil)
    #expect(changed { $0.elapsedTimeMicros = 1e300 }.position(at: 0) == 100)
    #expect(changed { $0.elapsedTimeMicros = -1e300 }.position(at: 0) == 0)
    #expect(changed { $0.playbackRate = 1e300 }.position(at: 10) == 40)
    #expect(changed { $0.timestampEpochMicros = -1e300 }.position(at: 10) == 100)
}

@Test func seekingNeedsTheCommandWhenCommandsAreListed() {
    #expect(song.canSeek && changed { $0.supportedCommands = [] }.canSeek)
    #expect(changed { $0.supportedCommands = [.init(id: 2), .init(id: 24)] }.canSeek)
    #expect(!changed { $0.supportedCommands = [.init(id: 2)] }.canSeek)
    #expect(!changed { $0.supportedCommands = [.init(id: 24, enabled: false)] }.canSeek)
}

@Test func quickSeeksAddUpWhileThePositionLags() {
    var memory = SeekMemory()
    let paused = changed { $0.playing = false }
    let first = memory.target(paused, by: 5, at: 10)
    let second = memory.target(paused, by: 5, at: 10.5)     // still reports 30
    let later = memory.target(paused, by: 5, at: 20)
    #expect(first == 35 && second == 40 && later == 35)
}

@Test func seeksStayInsideTheItem() {
    var memory = SeekMemory()
    #expect(memory.target(song, by: -90, at: 0) == 0)
    #expect(memory.target(song, by: 500, at: 100) == 99)
    let other = changed { $0.durationMicros = 200e6; $0.playing = false }
    #expect(memory.target(other, by: 5, at: 100.1) == 35)     // another item forgets the last jump
}
