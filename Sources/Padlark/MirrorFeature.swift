import AppKit
import AVFoundation
import Combine
import SwiftUI

/// What Mirror needs from a camera, so that tests never touch a real one.
protocol MirrorCamera: AnyObject {
    var access: AVAuthorizationStatus { get }
    /// Asks the user. Answers on the main thread.
    func ask(_ answer: @escaping (Bool) -> Void)
    /// Answers on the main thread; false when there is no camera to use.
    func start(_ answer: @escaping (Bool) -> Void)
    func stop()
    /// Called on the main thread when the picture stops by itself.
    var failed: () -> Void { get set }
    var layer: CALayer? { get }
}

/// The camera's picture, only while its view is on show. The session has no
/// output, so there is nothing that could record or keep a picture.
final class MirrorFeature: IslandFeature, ObservableObject {
    enum State { case off, asking, starting, running, denied, unavailable, paused }

    let id = "mirror"
    @Published private(set) var state = State.off
    let camera: MirrorCamera
    private weak var model: IslandModel?
    private var watching: Set<AnyCancellable> = []
    /// Changes whenever the camera is let go, so a late answer does not turn it on.
    private var turn = 0

    var tool: IslandTool? {
        IslandTool(id: id, title: "Mirror", symbol: "person.crop.square") { [self] in AnyView(MirrorView(feature: self)) }
    }

    /// Where the system says that the screen is locked or the screen saver starts.
    private let system: NotificationCenter

    init(camera: MirrorCamera = SystemCamera(), system: NotificationCenter = DistributedNotificationCenter.default()) {
        (self.camera, self.system) = (camera, system)
        camera.failed = { [weak self] in
            guard let self, state == .running || state == .starting else { return }
            letGo(.unavailable)
        }
    }

    func start(_ model: IslandModel) {
        self.model = model
        // These come before the change is made and before any animation, so the
        // camera goes off first.
        model.$open.combineLatest(model.$view).map { [id] in $0 && $1 == id }.removeDuplicates()
            .sink { [weak self] shown in shown ? self?.look() : self?.letGo(.off) }.store(in: &watching)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.publisher(for: name).sink { [weak self] _ in self?.away() }.store(in: &watching)
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screensaver.didstart"] {
            system.publisher(for: .init(name)).sink { [weak self] _ in self?.away() }.store(in: &watching)
        }
    }

    func stop() {
        watching = []
        letGo(.off)
        model = nil
    }

    private var onShow: Bool { model.map { $0.open && $0.view == id } ?? false }

    /// The view came up, or the user asks again.
    func look() {
        guard state != .starting, state != .running, state != .asking else { return }
        turn += 1
        let turn = turn
        switch camera.access {
        case .authorized: begin()
        case .notDetermined:
            state = .asking
            camera.ask { [weak self] allowed in
                guard let self, self.turn == turn, state == .asking else { return }
                if allowed, onShow { begin() } else { state = allowed ? .paused : .denied }
            }
        default: state = .denied
        }
    }

    private func begin() {
        state = .starting
        let turn = turn
        camera.start { [weak self] running in
            guard let self, self.turn == turn else { return }
            if running { state = .running } else { letGo(.unavailable) }
        }
    }

    /// Asleep or locked: off, and only the user turns it on again.
    private func away() {
        if state == .running || state == .starting || state == .asking { letGo(.paused) }
    }

    private func letGo(_ next: State) {
        turn += 1
        camera.stop()
        if state != next { state = next }
    }

    func preview(_ state: State) { self.state = state }
}

/// The Mac's own camera, else whichever there is.
final class SystemCamera: MirrorCamera {
    var failed: () -> Void = {}
    private(set) var layer: CALayer?
    private let work = DispatchQueue(label: "local.padlark.mirror", qos: .userInitiated)
    private let lock = NSLock()
    /// The latest wish; the queue skips a start that is no longer wanted.
    private var wanted = 0
    private var session: AVCaptureSession?     // work queue only
    private var observers: [NSObjectProtocol] = []     // work queue only

    /// Asking without the text for the prompt would end the app.
    private var describes: Bool { Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil }

    var access: AVAuthorizationStatus { describes ? AVCaptureDevice.authorizationStatus(for: .video) : .denied }

    func ask(_ answer: @escaping (Bool) -> Void) {
        guard describes else { return answer(false) }
        AVCaptureDevice.requestAccess(for: .video) { allowed in DispatchQueue.main.async { answer(allowed) } }
    }

    func start(_ answer: @escaping (Bool) -> Void) {
        let turn = lock.withLock { () -> Int in
            wanted += 1
            return wanted
        }
        work.async { [self] in
            func current() -> Bool { lock.withLock { wanted == turn } }
            guard current() else { return }
            let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified)
            guard let device = found.devices.first ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device) else { return DispatchQueue.main.async { answer(false) } }
            let session = AVCaptureSession()
            guard session.canAddInput(input) else { return DispatchQueue.main.async { answer(false) } }
            if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
            session.addInput(input)
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            if let connection = layer.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
            observers = [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification].map {
                NotificationCenter.default.addObserver(forName: $0, object: session, queue: .main) { [weak self] _ in self?.failed() }
            }
            self.session = session
            guard current() else { return release() }
            session.startRunning()
            guard current(), session.isRunning else {
                release()
                return DispatchQueue.main.async { answer(false) }
            }
            DispatchQueue.main.async {
                guard current() else { return }
                self.layer = layer
                answer(true)
            }
        }
    }

    func stop() {
        lock.withLock { wanted += 1 }
        layer?.removeFromSuperlayer()
        layer = nil
        work.async { [self] in release() }
    }

    private func release() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let session else { return }
        session.stopRunning()
        session.inputs.forEach(session.removeInput)
        self.session = nil
    }
}

struct MirrorView: View {
    @ObservedObject var feature: MirrorFeature

    var body: some View {
        switch feature.state {
        case .running, .starting, .off:
            VStack(spacing: 5) {
                CameraPicture(layer: feature.state == .running ? feature.camera.layer : nil)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .background(Color(white: 0.13))
                    .overlay {
                        if feature.state == .starting { Text("Starting\u{2026}").font(.system(size: 11)).foregroundStyle(Ink.dim) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityLabel("Camera picture, mirrored")
                Text("Only while this is open. Nothing is recorded.").font(.system(size: 9.5)).foregroundStyle(Color(white: 0.5))
            }
        case .asking:
            ToolMessage(symbol: "camera", title: "Waiting for your answer", text: "macOS asks whether Padlark may use the camera.") {}
        case .denied:
            ToolMessage(symbol: "lock", title: "No access to the camera", text: "Allow Padlark under Privacy & Security > Camera.") {
                SmallButton("Open Settings") {
                    URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera").map { _ = NSWorkspace.shared.open($0) }
                }
                SmallButton("Try Again") { feature.look() }
            }
        case .unavailable:
            ToolMessage(symbol: "video.slash", title: "No picture from the camera", text: "It may be missing, covered by a closed lid or in use.") {
                SmallButton("Try Again") { feature.look() }
            }
        case .paused:
            ToolMessage(symbol: "pause.circle", title: "The camera is off", text: "It stopped when the Mac was left, locked or asleep.") {
                SmallButton("Show Again") { feature.look() }
            }
        }
    }
}

private struct CameraPicture: NSViewRepresentable {
    let layer: CALayer?

    final class Host: NSView {
        var picture: CALayer? {
            didSet {
                guard picture !== oldValue else { return }
                oldValue?.removeFromSuperlayer()
                if let picture { layer?.addSublayer(picture) }
                needsLayout = true
            }
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture?.frame = bounds
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> Host {
        let host = Host()
        host.wantsLayer = true
        return host
    }

    func updateNSView(_ host: Host, context: Context) { host.picture = layer }
}
