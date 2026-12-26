import Foundation
import Testing
@testable import PadCore

private let rightOnly = ActivationKeys([ActivationKey(.command, .right)])
private let cmd: UInt64 = 0x10_0000, leftCmd: UInt64 = 0x08, rightCmd: UInt64 = 0x10
private let opt: UInt64 = 0x08_0000, leftOpt: UInt64 = 0x20, rightOpt: UInt64 = 0x40
private let shift: UInt64 = 0x02_0000, fn: UInt64 = 0x80_0000

@Test func sidesAreRespected() {
    let right = rightOnly
    #expect(right.isDown(in: cmd | rightCmd))
    #expect(right.isDown(in: cmd | rightCmd | leftCmd))
    #expect(!right.isDown(in: cmd | leftCmd))
    let either = ActivationKeys([ActivationKey(.command)])
    #expect(either.isDown(in: cmd | leftCmd))
    #expect(!either.isDown(in: opt | leftOpt))
    #expect(ActivationKeys([ActivationKey(.fn, .left)]).isDown(in: fn))
}

@Test func combinationNeedsEveryKey() {
    let combo = ActivationKeys([ActivationKey(.command, .right), ActivationKey(.option, .right)])
    #expect(!combo.isDown(in: cmd | rightCmd))
    #expect(!combo.isDown(in: cmd | rightCmd | opt | leftOpt))
    #expect(combo.isDown(in: cmd | rightCmd | opt | rightOpt))
    #expect(!ActivationKeys([]).isDown(in: cmd | rightCmd))
}

@Test func strippingKeepsOtherKeys() {
    let right = rightOnly
    #expect(right.stripped(from: cmd | rightCmd | shift) == shift)
    #expect(right.stripped(from: cmd | rightCmd | leftCmd) == cmd | leftCmd)
    #expect(right.stripped(from: cmd | leftCmd) == cmd | leftCmd)
    #expect(ActivationKeys([ActivationKey(.command)]).stripped(from: cmd | rightCmd) == 0)
}

@Test func lostReleaseCheckFollowsChosenKeys() {
    func down(_ keys: ActivationKeys, _ codes: Set<UInt16>, flags: UInt64 = 0) -> Bool {
        keys.isPhysicallyDown(flags: flags) { codes.contains($0) }
    }
    #expect(down(rightOnly, [54]))
    #expect(!down(rightOnly, [55]))
    #expect(down(ActivationKeys([ActivationKey(.option, .left)]), [58]))
    #expect(down(ActivationKeys([ActivationKey(.shift)]), [60]))
    #expect(down(ActivationKeys([ActivationKey(.fn)]), [], flags: fn))
    #expect(!down(ActivationKeys([ActivationKey(.command, .right), ActivationKey(.option, .right)]), [54]))
}

@Test func shortcutTurnsPadOffUntilRelease() {
    var activation = Activation(keys: rightOnly)
    activation.flagsChanged(cmd | rightCmd)
    #expect(activation.active)
    activation.keyPressed()
    #expect(!activation.active)
    activation.flagsChanged(cmd | rightCmd | shift)
    #expect(!activation.active)
    activation.flagsChanged(0)
    activation.flagsChanged(cmd | rightCmd)
    #expect(activation.active)
}

@Test func keyPressWithoutHoldDoesNotBlock() {
    var activation = Activation(keys: rightOnly)
    activation.keyPressed()
    activation.flagsChanged(cmd | rightCmd)
    #expect(activation.active)
}

@Test func keyPressedDuringDragDoesNotEngage() {
    var activation = Activation(keys: rightOnly)
    activation.flagsChanged(cmd | rightCmd, buttonDown: true)
    #expect(!activation.active)
    activation.flagsChanged(cmd | rightCmd)
    #expect(!activation.active)
    activation.flagsChanged(0)
    activation.flagsChanged(cmd | rightCmd)
    #expect(activation.active)
}

@Test func clickDuringHoldKeepsPadOn() {
    var activation = Activation(keys: rightOnly)
    activation.flagsChanged(cmd | rightCmd)
    activation.flagsChanged(cmd | rightCmd | shift, buttonDown: true)
    #expect(activation.active)
}

@Test func changingKeysReleases() {
    var activation = Activation(keys: rightOnly)
    activation.flagsChanged(cmd | rightCmd)
    activation.keys = ActivationKeys([ActivationKey(.fn)])
    #expect(!activation.active)
}

@Test func combinationStaysBlockedUntilEveryKeyIsUp() {
    let combo = ActivationKeys([ActivationKey(.command, .right), ActivationKey(.option, .right)])
    let both = cmd | rightCmd | opt | rightOpt
    var activation = Activation(keys: combo)
    activation.flagsChanged(both)
    activation.keyPressed()
    activation.flagsChanged(cmd | rightCmd)
    activation.flagsChanged(both)
    #expect(!activation.active)
    activation.flagsChanged(0)
    activation.flagsChanged(both)
    #expect(activation.active)
}

@Test func decodedFnHasNoSide() throws {
    let key = try JSONDecoder().decode(ActivationKey.self, from: Data(#"{"kind":"fn","side":"left"}"#.utf8))
    #expect(key == ActivationKey(.fn))
}

@Test func heldModifierIsNotReleasedWhenKeyStateReadsFalse() {
    let noKeys: (UInt16) -> Bool = { _ in false }
    let right = rightOnly
    #expect(right.isPhysicallyDown(flags: cmd | rightCmd | 0x100, keyDown: noKeys))
    #expect(right.isPhysicallyDown(flags: cmd, keyDown: noKeys))            // state without side bits
    #expect(!right.isPhysicallyDown(flags: cmd | leftCmd, keyDown: noKeys))  // only the other side
    #expect(!right.isPhysicallyDown(flags: 0, keyDown: noKeys))
    #expect(right.isPhysicallyDown(flags: 0) { $0 == 54 })
}

@Test func modifierFlagsNameTheSide() {
    let command = Modifier.command
    #expect(command.flagsShow(54, in: cmd | rightCmd) && !command.flagsShow(55, in: cmd | rightCmd))
    #expect(command.flagsShow(54, in: cmd) && command.flagsShow(55, in: cmd))
    #expect(!command.flagsShow(59, in: cmd) && !command.flagsShow(54, in: 0))
}

@Test func onlyAnEventWithoutTheKeyShowsARelease() {
    let left = ActivationKeys.standard
    #expect(!left.released(accordingTo: 0x10_0108))        // left Command held
    #expect(!left.released(accordingTo: cmd))              // no side bits
    #expect(left.released(accordingTo: 0x100))             // nothing held
    #expect(left.released(accordingTo: cmd | rightCmd))    // only the other side
    #expect(left.codes == [55])
}
