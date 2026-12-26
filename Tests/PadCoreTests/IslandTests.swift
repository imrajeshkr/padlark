import CoreGraphics
import Foundation
import Testing
@testable import PadCore

private func line(_ payload: String, diff: Bool = false) -> Data {
    Data(#"{"type":"data","diff":\#(diff),"payload":\#(payload)}"#.utf8)
}

@Test func feedMergesDiffsAndClearsWhenNothingPlays() {
    var feed = MediaFeed()
    let full = feed.apply(line(#"{"playing":true,"title":"Song","artist":"A","durationMicros":100000000,"artworkData":"aGk="}"#))
    #expect(full && feed.title == "Song" && feed.item?.duration == 100 && feed.artwork == "aGk=")
    let diff = feed.apply(line(#"{"playing":false,"artworkData":null}"#, diff: true))
    #expect(diff && feed.item?.playing == false && feed.title == "Song" && feed.artwork == nil)
    let empty = feed.apply(line("{}"))
    #expect(empty && feed.item == nil && feed.title == "")
}

@Test func feedIgnoresWhatIsNotAnUpdate() {
    var feed = MediaFeed()
    _ = feed.apply(line(#"{"playing":true,"title":"Song"}"#))
    let noise = feed.apply(Data("Failed to load framework".utf8))
    let other = feed.apply(Data(#"{"type":"error","payload":{}}"#.utf8))
    #expect(!noise && !other && feed.title == "Song")
}

@Test func untrustedTextIsOneBoundedPlainLine() {
    #expect(MediaFeed.clean("a\nb\u{202E}c\u{0}d") == "a bcd")
    #expect(MediaFeed.clean(String(repeating: "x", count: 10_000)).count == MediaFeed.textLimit)
}

@Test func clockShowsHoursOnlyWhenNeeded() {
    #expect(clockText(65) == "1:05" && clockText(3725) == "1:02:05")
    #expect(clockText(.infinity) == "0:00" && clockText(-5) == "0:00")
}

@Test func islandHugsTheNotchOrBecomesAPill() {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let notched = IslandGeometry(screen: screen, topInset: 32, leftWidth: 664, rightWidth: 664)
    #expect(notched.closed() == CGRect(x: 664, y: 950, width: 184, height: 32))
    #expect(notched.closed(left: 36, right: 50) == CGRect(x: 628, y: 950, width: 270, height: 32))
    #expect(notched.open().maxY == 982 && notched.open().midX == 756 && notched.open().height == 182)
    #expect(notched.open(wide: true).width == 600)
    let plain = IslandGeometry(screen: screen, topInset: 0, leftWidth: nil, rightWidth: nil)
    #expect(plain.notch == nil && plain.closed().size == IslandGeometry.pill)
    #expect(plain.closed(left: 28, right: 28).height == 30 && plain.open().height == 174 && plain.strip == 24)
}

@Test func onlyTheNotchOpensItAndTheTopEdgeCounts() {
    let island = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), notch: CGSize(width: 184, height: 32))
    #expect(island.isOver(CGPoint(x: 756, y: 982), island.closed()))
    #expect(!island.isOver(CGPoint(x: 650, y: 970), island.closed()))     // where a sign is
    #expect(!island.isOver(CGPoint(x: 600, y: 799), island.closed()))
    #expect(island.isOver(CGPoint(x: 600, y: 860), island.open()))
}

@Test func overlongLinesAreSkippedAndTheRestKept() {
    var lines = LineSplitter(limit: 8)
    let first = lines.add(Data("ab".utf8))
    let second = lines.add(Data("c\n0123456789".utf8))
    let third = lines.add(Data("still too long".utf8))
    let fourth = lines.add(Data("end\nok\n123456789\nfin\n".utf8))
    #expect(first.lines == [] && !first.skipped)
    #expect(second.lines == [Data("abc".utf8)] && second.skipped)
    #expect(third.lines == [] && !third.skipped)
    #expect(fourth.lines == [Data("ok".utf8), Data("fin".utf8)] && fourth.skipped)
}

@Test func hugeArtworkIsNotDecoded() {
    #expect(acceptableArtwork(width: 3000, height: 3000))
    #expect(!acceptableArtwork(width: 30_000, height: 30_000) && !acceptableArtwork(width: 8000, height: 8000))
    #expect(!acceptableArtwork(width: 0, height: 10))
}

@Test func staleStreamPatternMatchesOnlyOurStream() throws {
    let script = "/Applications/Padlark.app/Contents/Resources/mediaremote-adapter.pl"
    let pattern = try NSRegularExpression(pattern: streamPattern(script: script))
    func matches(_ command: String) -> Bool {
        pattern.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) != nil
    }
    #expect(matches("/usr/bin/perl \(script) /x/MediaRemoteAdapter.framework stream --micros"))
    #expect(!matches("/usr/bin/perl \(script) /x/MediaRemoteAdapter.framework get --micros"))
    #expect(!matches("/usr/bin/perl /other/mediaremote-adapter.pl /x stream --micros"))
}

@Test func aChosenPositionIsRememberedForTheNextStep() {
    var memory = SeekMemory()
    let song = NowPlaying(playing: false, durationMicros: 100e6, elapsedTimeMicros: 10e6)
    let jumped = memory.jump(song, to: 60, at: 0)
    let stepped = memory.target(song, by: 5, at: 0.5)
    #expect(jumped == 60 && stepped == 65)
    #expect(memory.jump(song, to: .infinity, at: 1) == nil && memory.jump(song, to: 500, at: 1) == 99)
}

@Test func theWindowHoldsTheWidestShapeAndItsShadow() {
    let island = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), notch: CGSize(width: 184, height: 32))
    let open = island.open(wide: true)
    #expect(island.window.maxY == 982 && island.window.midX == open.midX)
    #expect(island.window.contains(open) && island.window.contains(island.closed(left: 90, right: 90)))
    #expect(island.window.width == open.width + 48 && island.window.minY == open.minY - 24)
}

private let music = Sign(rank: 4, leading: .artwork, trailing: .bars)
private let ninety = RunningTime(total: 90, elapsed: 0, at: 0, speed: 1)
private let timer = Sign(rank: 1, leading: .ring("timer", ninety), trailing: .left(ninety), compact: .ringLeft(ninety))

@Test func oneStayingSignUsesBothSidesAndTwoShare() {
    var board = IslandBoard()
    #expect(board.sides == nil && board.reach == (0, 0))
    board.stay("music", music)
    #expect(board.sides?.left == .artwork && board.sides?.right == .bars)
    board.stay("timer", timer)
    #expect(board.sides?.left == .ringLeft(ninety) && board.sides?.right == .artwork)
    board.stay("third", Sign(rank: 5, leading: .symbol("x"), trailing: .symbol("y")))
    #expect(board.sides?.right == .artwork)      // only two ever show
    board.stay("timer", nil)
    board.remove("third")
    #expect(board.sides?.right == .bars)
}

@Test func aFlashCoversForAMomentThenWhatStaysReturns() {
    var board = IslandBoard()
    board.stay("music", music)
    board.flash("volume", Sign(rank: 0, leading: .symbol("speaker"), trailing: .level(0.5)), at: 10)
    #expect(board.sides?.right == .level(0.5) && board.reach == (32, 52))
    board.flash("caps", Sign(rank: 0, leading: .symbol("capslock"), trailing: .text("On")), at: 11)
    board.expire(at: 12)      // the first flash's time; the second goes on
    #expect(board.sides?.left == .symbol("capslock"))
    board.expire(at: 13)
    #expect(board.sides?.left == .artwork)
    board.flash("volume", music, at: 20)
    board.remove("volume")
    #expect(board.sides?.left == .artwork)
}

@Test func theColumnShowsTheThreeMostImportantRows() {
    var board = IslandBoard()
    for (id, rank) in [("battery", 4), ("timer", 1), ("download", 5), ("awake", 2)] {
        board.row(id, NowRow(rank: rank, symbol: "x", title: id, detail: .text("")))
    }
    #expect(board.rows.map(\.id) == ["timer", "awake", "battery"])
    board.row("timer", nil)
    #expect(board.rows.map(\.id) == ["awake", "battery", "download"])
}

@Test func eachSideHugsItsContentAndTheWidthIgnoresTheCurrentTime() {
    var board = IslandBoard()
    board.stay("music", music)
    let short = board.reach
    #expect(short.left == 36 && short.right == 26)     // ringed picture, calm bars, no digits
    // Ten minutes counting down keeps the room for "10:00" at "9:59".
    let early = RunningTime(total: 600, elapsed: 0, at: 0, speed: 1), late = RunningTime(total: 600, elapsed: 500, at: 0, speed: 1)
    #expect(SignPart.left(early).width == SignPart.left(late).width)
    #expect(SignPart.left(early).width > SignPart.left(ninety).width)
}

@Test func theArtworkStaysClearOfTheNotchAndLandsInThePlayer() {
    let island = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), notch: CGSize(width: 185, height: 32))
    let left = island.artwork(.left(ring: true)), right = island.artwork(.right(ring: true))
    // The ring reaches 3 pt further than the picture.
    #expect(left.maxX + 3 == -97.5 && right.minX - 3 == 97.5 && left.midY == 16)
    #expect(island.artwork(.open(wide: false)) == CGRect(x: -190, y: 38, width: 56, height: 56))
    #expect(island.artwork(.open(wide: true)).minX == -280)
}

@Test func timeInAndTimeLeftChangeTogetherAndAddUp() {
    let song = RunningTime(total: 214.6, elapsed: 71.4, at: 1000, speed: 1)
    #expect(song.shown(at: 1000) == (71, 143))
    #expect(song.shown(at: 1000.61) == (72, 142))
    #expect(song.shown(at: 5000) == (214, 0) && song.fraction(at: 5000) == 1)
    #expect(song.shown(at: 900) == (71, 143))
}

@Test func itDrawsWhenTheSecondChangesAndNotWhilePaused() throws {
    let song = RunningTime(total: 200, elapsed: 71.4, at: 1000, speed: 1)
    let ticks = try #require(song.ticks(from: 1000))
    #expect(abs(ticks.first - 1000.61) < 0.001 && ticks.every == 1)
    #expect(song.shown(at: ticks.first).elapsed == 72 && song.shown(at: ticks.first + 1).elapsed == 73)
    #expect(song.shown(at: ticks.end).left == 0)
    // Never more than once a second, however fast it plays.
    #expect(RunningTime(total: 200, elapsed: 0, at: 0, speed: 2).ticks(from: 0)?.every == 1)
    #expect(RunningTime(total: 200, elapsed: 0, at: 0, speed: 0.5).ticks(from: 0)?.every == 2)
    #expect(RunningTime(total: 200, elapsed: 5, at: 0, speed: 0).ticks(from: 0) == nil)
    #expect(song.ticks(from: 2000) == nil)
}

@Test func onlyAnItemWithALengthHasProgress() {
    #expect(NowPlaying(playing: true, elapsedTimeMicros: 5e6).running(at: 0) == nil)
    #expect(NowPlaying(playing: true, durationMicros: 100e6).running(at: 0) == nil)
    let playing = NowPlaying(playing: true, durationMicros: 100e6, elapsedTimeMicros: 5e6, timestampEpochMicros: 0)
    #expect(playing.running(at: 10)?.shown(at: 12).elapsed == 17)
    let paused = NowPlaying(playing: false, durationMicros: 100e6, elapsedTimeMicros: 5e6, timestampEpochMicros: 0)
    #expect(paused.running(at: 10)?.shown(at: 12).elapsed == 5 && paused.running(at: 10)?.ticks(from: 10) == nil)
}

@Test func aTimerRemembersWhatItWasSetTo() throws {
    var timer = Countdown(seconds: 600, at: 0)
    timer.pause(at: 100)
    timer.resume(at: 200)
    #expect(timer.total == 600 && timer.remaining(at: 200) == 500)
    #expect(Countdown(timer.saved(at: 200, date: 5000), at: 0, date: 5000).total == 600)
    // Written by an older version.
    let old = try JSONDecoder().decode(Countdown.Saved.self, from: Data(#"{"left":300}"#.utf8))
    #expect(Countdown(old, at: 0, date: 0).total == 300)
}
