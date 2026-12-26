import CPrivate
import Foundation
import IOKit
import PadCore

/// Finger positions per trackpad, delivered on the trackpad framework's thread.
protocol TouchSource {
    /// Returns the number of trackpads started, or nil if touches are unavailable.
    func start(_ handler: @escaping (_ device: Int, [Touch]) -> Void) -> Int?
    /// The trackpad's width in units of its height.
    func aspect(of device: Int) -> Double
    /// The surface in millimetres, zero if unknown. Nil device is the first one.
    func size(of device: Int?) -> CGSize
}

/// A typical Mac trackpad, for when the size cannot be read.
private let usualAspect = 1.6
private var frameHandler: ((Int, [Touch]) -> Void)?
/// The first few raw frames are logged: no lines means no frames, odd values a wrong layout.
private var rawFramesToLog = 5

struct MultitouchSource: TouchSource {
    func size(of device: Int?) -> CGSize {
        var width: Float = 0, height: Float = 0
        let found = CTSurfaceSize(device.flatMap { UnsafeRawPointer(bitPattern: $0) }, &width, &height)
        return found ? CGSize(width: Double(width), height: Double(height)) : .zero
    }

    func aspect(of device: Int) -> Double {
        let aspect = Double(CTAspect(UnsafeRawPointer(bitPattern: device)))
        return aspect > 0 ? aspect : usualAspect
    }

    func start(_ handler: @escaping (_ device: Int, [Touch]) -> Void) -> Int? {
        // Set once: on a restart the trackpad thread may still be reading it.
        if frameHandler == nil { frameHandler = handler }
        let started = CTStart { device, fingers, count in
            let id = Int(bitPattern: device)
            if count > 0, rawFramesToLog > 0, let first = fingers?.pointee {
                rawFramesToLog -= 1
                note(String(format: "raw frame count=%d state=%d x=%.2f y=%.2f", count, first.state,
                            first.normalized.position.x, first.normalized.position.y))
            }
            let touches: [Touch] = (0..<Int(count)).compactMap {
                let finger = fingers![$0]
                guard finger.state == 3 || finger.state == 4 else { return nil }
                return Touch(id: Int(finger.identifier), x: Double(finger.normalized.position.x),
                             y: Double(finger.normalized.position.y))
            }
            frameHandler?(id, touches)
        }
        return started < 0 ? nil : Int(started)
    }
}

/// Calls back on the main thread when a trackpad is connected or removed.
final class TrackpadWatcher {
    private let port = IONotificationPortCreate(kIOMainPortDefault)
    private var iterators: [io_iterator_t] = []
    private let changed: () -> Void

    init(changed: @escaping () -> Void) {
        self.changed = changed
        IONotificationPortSetDispatchQueue(port, .main)
        let callback: IOServiceMatchingCallback = { context, iterator in
            TrackpadWatcher.drain(iterator)
            Unmanaged<TrackpadWatcher>.fromOpaque(context!).takeUnretainedValue().changed()
        }
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(port, event, IOServiceMatching("AppleMultitouchDevice"), callback,
                                                   Unmanaged.passUnretained(self).toOpaque(), &iterator) == KERN_SUCCESS
            else { continue }
            Self.drain(iterator)   // arms it, skipping the devices already there
            iterators.append(iterator)
        }
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let object = IOIteratorNext(iterator), object != 0 { IOObjectRelease(object) }
    }
}
