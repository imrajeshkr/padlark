import AppKit
import ImageIO
import PadCore

/// What the island shows.
struct MediaSnapshot {
    var item: NowPlaying?
    var title = ""
    var artist = ""
    var art: NSImage?
}

/// One long-lived `stream` of the adapter, restarted if it stops. Titles are
/// never logged. Start and stop on the main thread.
final class MediaStream {
    /// An update carries the artwork, so lines are long, but not this long.
    private static let longestLine = 16 << 20

    /// Called on the main thread.
    var onChange: ((MediaSnapshot) -> Void)?
    private var process: Process?
    private var running = false
    private var failures = 0

    func start() {
        guard !running else { return }
        running = true
        MediaAdapter.bundled?.killStaleStreams()
        launch()
    }

    func stop() {
        running = false
        kill()
        onChange?(MediaSnapshot())
    }

    private func kill() {
        // The adapter ignores a polite request to stop.
        if let process, process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
        process = nil
    }

    private func launch() {
        guard running, process == nil, let adapter = MediaAdapter.bundled else { return }
        let next = adapter.stream()
        let pipe = Pipe()
        next.standardOutput = pipe
        next.standardError = FileHandle.nullDevice
        let reader = Reader(limit: Self.longestLine)
        let started = ProcessInfo.processInfo.systemUptime
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak next] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                DispatchQueue.main.async { self?.ended(next, after: ProcessInfo.processInfo.systemUptime - started) }
                return
            }
            guard let snapshot = reader.read(data) else { return }
            DispatchQueue.main.async {
                guard let self, self.process === next else { return }
                self.onChange?(snapshot)
            }
        }
        do {
            try next.run()
            process = next
            note("media stream started")
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            retry(after: 60)
        }
    }

    private func ended(_ ended: Process?, after life: Double) {
        guard running, process === ended else { return }
        process = nil
        onChange?(MediaSnapshot())
        failures = life > 60 ? 0 : failures + 1
        note("media stream ended failures=\(failures)")
        retry(after: min(pow(2, Double(failures)), 60))
    }

    private func retry(after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.launch() }
    }

    /// Used only by the pipe's handler, one call at a time.
    private final class Reader {
        private var lines: LineSplitter
        private var feed = MediaFeed()
        private var artText: String?
        private var art: NSImage?

        init(limit: Int) { lines = LineSplitter(limit: limit) }

        /// The state after the last whole line, if anything changed.
        func read(_ data: Data) -> MediaSnapshot? {
            let (complete, skipped) = lines.add(data)
            // What the dropped line said is unknown, so nothing old is kept.
            if skipped { feed = MediaFeed() }
            var changed = skipped
            for line in complete where feed.apply(line) { changed = true }
            guard changed else { return nil }
            if feed.artwork != artText {
                artText = feed.artwork
                art = artText.flatMap(Self.thumbnail)
            }
            return MediaSnapshot(item: feed.item, title: feed.title, artist: feed.artist, art: art)
        }

        /// Decoded small, so a huge picture cannot use much memory.
        private static func thumbnail(_ base64: String) -> NSImage? {
            guard let data = Data(base64Encoded: base64), let source = CGImageSourceCreateWithData(data as CFData, nil),
                  // The size is read from the header, before any pixel is decoded.
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int,
                  let height = info[kCGImagePropertyPixelHeight] as? Int,
                  acceptableArtwork(width: width, height: height),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 256,
                  ] as CFDictionary) else { return nil }
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
    }
}
