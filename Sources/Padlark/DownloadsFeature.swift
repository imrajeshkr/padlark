import AppKit
import PadCore
import SwiftUI

/// Recent downloads, and a sign while one is under way. Reading the folder makes
/// macOS ask the user, so nothing is touched until the feature is switched on.
final class DownloadsFeature: IslandFeature, ObservableObject {
    enum Access { case waiting, denied, unreadable, granted }

    let id = "downloads"
    @Published private(set) var access = Access.waiting
    @Published private(set) var recent: [DownloadEntry] = []
    @Published private(set) var active: [DownloadEntry] = []
    @Published private(set) var fraction: Double?
    let folder: URL
    private weak var model: IslandModel?
    private var tracker = DownloadsTracker()
    private var watch: FolderWatch?
    private var progress: DownloadProgress?
    private var check: DispatchWorkItem?
    private var shown: (count: Int, percent: Int?) = (0, nil)
    /// One reading at a time, and a last one if something changed meanwhile.
    private var reading = false, again = false
    private var pace = ReadPace()
    private var later: DispatchWorkItem?
    /// Changes when it stops, so a late reading is dropped.
    private var run = 0
    /// The first reading waits here for the user's answer.
    private let disk = DispatchQueue(label: "local.padlark.downloads", qos: .utility)

    var tool: IslandTool? {
        IslandTool(id: id, title: "Downloads", symbol: "arrow.down.circle") { [self] in
            AnyView(DownloadsView(feature: self))
        }
    }

    init(folder: URL = .downloadsDirectory) { self.folder = folder }

    func start(_ model: IslandModel) {
        self.model = model
        read()
    }

    func stop() {
        run += 1
        (watch, progress, model) = (nil, nil, nil)
        check?.cancel()
        later?.cancel()
        (later, pace) = (nil, ReadPace())
        (reading, again) = (false, false)
        tracker = DownloadsTracker()
        shown = (0, nil)
        (access, recent, active, fraction) = (.waiting, [], [], nil)
    }

    /// Shows made-up files, for rendering.
    func preview(_ access: Access, recent: [DownloadEntry] = [], active: [DownloadEntry] = [], fraction: Double? = nil) {
        (self.access, self.recent, self.active, self.fraction) = (access, recent, active, fraction)
    }

    func read() {
        guard model != nil else { return }
        guard !reading else { return again = true }
        guard later == nil else { return }
        let wait = pace.wait(at: ProcessInfo.processInfo.systemUptime, downloading: tracker.entries.contains(where: \.isPartial))
        if wait > 0 {
            let work = DispatchWorkItem { [weak self] in
                self?.later = nil
                self?.read()
            }
            later = work
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
            return
        }
        reading = true
        let folder = folder, run = run
        disk.async { [weak self] in
            let result = Result { try DownloadsFolder.read(folder) }
            DispatchQueue.main.async {
                guard let self, self.run == run else { return }
                self.reading = false
                self.took(result)
                if self.again {
                    self.again = false
                    self.read()
                }
            }
        }
    }

    private func took(_ result: Result<[DownloadEntry], Error>) {
        switch result {
        case .success(let entries):
            if access != .granted { access = .granted }
            let finished = tracker.update(entries)
            let next = DownloadsFolder.recent(entries)
            if next != recent { recent = next }
            if watch == nil {
                watch = FolderWatch(folder) { [weak self] in self?.read() }
                progress = DownloadProgress(folder) { [weak self] in self?.show() }
                // For what changed between the reading and the watch.
                again = true
            }
            if finished > 0 {
                let text = finished == 1 ? "Saved" : "\(finished) saved"
                model?.flash(id, Sign(rank: 0, leading: .symbol("arrow.down.circle.fill"), trailing: .text(text)))
            }
        case .failure(let error):
            let denied = (error as? CocoaError)?.code == .fileReadNoPermission
            let next = denied ? Access.denied : .unreadable
            if access != next {
                access = next
                note("downloads \(denied ? "denied" : "unreadable")")
            }
            (watch, progress) = (nil, nil)
            tracker = DownloadsTracker()
            if !recent.isEmpty { recent = [] }
        }
        show()
    }

    /// The sign and the row, only when they would look different.
    private func show() {
        guard let model else { return }
        let now = Date(), partial = tracker.active(at: now)
        // A growing file is still the same one to show.
        if active.map(\.id) != partial.map(\.id) { active = partial }
        let published = progress?.count ?? 0, count = max(partial.count, published)
        // Known only if every one of them says.
        let fraction = published >= partial.count ? progress?.fraction : nil
        if self.fraction != fraction { self.fraction = fraction }
        watchForStall(now)
        let next = (count, fraction.map { Int($0 * 100) })
        guard next != shown else { return }
        shown = next
        let percent = next.1.map { "\($0)%" }
        let part = next.1.map { SignPart.ring("arrow.down", RunningTime(total: 100, elapsed: Double($0), at: 0, speed: 0)) }
            ?? .symbol("arrow.down.circle")
        let trailing: SignPart = percent.map { .text($0) } ?? .symbol("ellipsis")
        model.animate(opening: count > 0) {
            model.board.stay(id, count == 0 ? nil : Sign(rank: 3, leading: part, trailing: trailing))
            model.board.row(id, count == 0 ? nil : NowRow(rank: 4, symbol: "arrow.down.circle",
                                                          title: count == 1 ? "Download" : "\(count) downloads",
                                                          detail: .text(percent ?? "")))
        }
    }

    /// A download that dies leaves its file and no event. One look when it would
    /// count as stalled, and only while there is one.
    private func watchForStall(_ now: Date) {
        check?.cancel()
        check = nil
        guard let wait = tracker.nextStall(at: now) else { return }
        let work = DispatchWorkItem { [weak self] in self?.read() }
        check = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait + 1, execute: work)
    }
}

struct DownloadsView: View {
    @ObservedObject var feature: DownloadsFeature

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { feature.read() }
    }

    @ViewBuilder private var content: some View {
        switch feature.access {
        case .waiting:
            ToolMessage(symbol: "folder.badge.questionmark", title: "Waiting for access to Downloads",
                        text: "macOS asks you first. Padlark only lists recent files and never sends them anywhere.") {}
        case .denied:
            ToolMessage(symbol: "lock", title: "No access to Downloads",
                        text: "Allow Padlark under Privacy & Security > Files & Folders.") {
                SmallButton("Open Settings") {
                    URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
                        .map { _ = NSWorkspace.shared.open($0) }
                }
                SmallButton("Try Again") { feature.read() }
            }
        case .unreadable:
            ToolMessage(symbol: "folder", title: "Downloads could not be read", text: "The folder may have been moved.") {
                SmallButton("Try Again") { feature.read() }
            }
        case .granted:
            if feature.recent.isEmpty && feature.active.isEmpty {
                ToolMessage(symbol: "arrow.down.circle", title: "Nothing in Downloads",
                            text: "New files show up here as they arrive.") {}
            } else {
                files
            }
        }
    }

    private var files: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 2) {
                    ForEach(feature.active) { entry in
                        // Chrome names it once the user has.
                        FileTile(name: entry.name.hasPrefix("Unconfirmed ") ? "New file" : entry.finalName,
                                 state: .downloading(feature.active.count == 1 ? feature.fraction : nil))
                    }
                    ForEach(feature.recent) { FileTile(name: $0.name, state: .ready($0.url), changed: $0.changed) }
                }
            }
            .frame(height: FileTile.height)
            .mask(EdgeFade())
            Button { NSWorkspace.shared.open(feature.folder) } label: {
                VStack(spacing: 4) {
                    Image(systemName: "folder").font(.system(size: 18))
                    Text("Show all").font(.system(size: 11))
                }
                .frame(width: 60, height: 52).contentShape(Rectangle())
            }
            .buttonStyle(Pressable())
        }
    }
}
