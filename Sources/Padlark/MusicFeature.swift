import AppKit
import PadCore
import SwiftUI

/// Now playing: the stream, the sign while it plays, and the player's controls.
final class MusicFeature: IslandFeature {
    let id = "music"
    /// The island moved the player, so a position held elsewhere is stale.
    var elsewhere: () -> Void = {}
    private let stream = MediaStream()
    private weak var model: IslandModel?
    /// How long a paused item keeps its sign.
    private static let pausedFor = 1.5
    private var signed = false
    private var leaving: DispatchWorkItem?
    private let commands = DispatchQueue(label: "local.padlark.island", qos: .userInitiated)

    func start(_ model: IslandModel) {
        self.model = model
        stream.onChange = { [weak self] in self?.update($0) }
        model.send = { [weak self, weak model] command in
            if command != .toggle {
                model?.drop()
                self?.elsewhere()
            }
            self?.commands.async { note("island command \(command) ok=\(MediaAdapter.bundled?.send(command) == true)") }
        }
        model.seek = { [weak self] in self?.seek(to: $0, duration: $1) }
        stream.start()
    }

    func stop() { stream.stop() }

    private func update(_ media: MediaSnapshot) {
        guard let model else { return }
        let old = model.media, playing = media.item?.playing == true
        // Publishing what is already shown would only render the island again.
        guard old.item != media.item || old.title != media.title || old.artist != media.artist
                || old.art !== media.art else { return }
        // A position asked for belongs to the item it was asked about.
        if old.title != media.title || old.artist != media.artist || old.item?.duration != media.item?.duration {
            model.drop()
        }
        model.animate(opening: playing) {
            model.media = media
            // Also a new item in the moment's grace after a pause; it still leaves.
            if playing || (signed && media.item != nil) {
                model.board.stay(id, Sign(rank: 4, leading: .artwork, trailing: .bars))
            } else if media.item == nil {
                model.board.stay(id, nil)
            }
        }
        if playing || media.item == nil {
            leaving?.cancel()
            leaving = nil
            signed = playing
        } else if signed, leaving == nil {
            leave()
        }
        model.settleHold()
    }

    /// Takes the sign down a moment after a pause; a short one leaves it be.
    private func leave() {
        let work = DispatchWorkItem { [weak self] in
            guard let self, let model else { return }
            (leaving, signed) = (nil, false)
            model.animate(opening: false) { model.board.stay(self.id, nil) }
        }
        leaving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pausedFor, execute: work)
    }

    private func seek(to seconds: Double, duration: Double) {
        TrackSeeker.shared.seek(to: seconds, duration: duration)
        elsewhere()
        model?.hold(seconds, duration: duration)
    }
}
