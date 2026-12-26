import CoreAudio
import CoreMediaIO

/// Calls back on the main thread when properties of audio devices or cameras
/// change. It only reads what the system says about them: nothing is opened.
///
/// The system may still be delivering a change while the watch ends, so the owner
/// must keep it for the life of the app.
final class HardwareWatch {
    struct Item: Hashable {
        let camera: Bool
        let object, selector: UInt32
    }

    private let changed: () -> Void
    private var watched: Set<Item> = []

    init(_ changed: @escaping () -> Void) { self.changed = changed }

    private static let audioChanged: AudioObjectPropertyListenerProc = { _, count, addresses, client in
        let restarted = (0..<Int(count)).contains { addresses[$0].mSelector == kAudioHardwarePropertyServiceRestarted }
        HardwareWatch.pass(client, restarted: restarted)
        return noErr
    }
    private static let cameraChanged: CMIOObjectPropertyListenerProc = { _, _, _, client in
        HardwareWatch.pass(client)
        return noErr
    }

    /// Called on a thread of the system's choosing.
    private static func pass(_ client: UnsafeMutableRawPointer?, restarted: Bool = false) {
        guard let client else { return }
        let watch = Unmanaged<HardwareWatch>.fromOpaque(client).takeUnretainedValue()
        DispatchQueue.main.async {
            guard !watch.watched.isEmpty else { return }
            if restarted {
                // The audio service has forgotten every listener.
                let items = watch.watched
                watch.watch([])
                watch.watch(items)
            }
            watch.changed()
        }
    }

    /// Watches exactly these from now on, and the audio service itself.
    func watch(_ wanted: Set<Item>) {
        let items = wanted.isEmpty ? wanted : wanted.union([AudioDevices.service])
        let client = Unmanaged.passUnretained(self).toOpaque()
        for item in watched.subtracting(items) {
            if item.camera {
                var address = Cameras.address(item.selector)
                CMIOObjectRemovePropertyListener(item.object, &address, Self.cameraChanged, client)
            } else {
                var address = AudioDevices.address(item.selector)
                AudioObjectRemovePropertyListener(item.object, &address, Self.audioChanged, client)
            }
        }
        // One that could not be added, as its object has gone, is tried again next time.
        var added = watched.intersection(items)
        for item in items.subtracting(watched) {
            let result: OSStatus
            if item.camera {
                var address = Cameras.address(item.selector)
                result = CMIOObjectAddPropertyListener(item.object, &address, Self.cameraChanged, client)
            } else {
                var address = AudioDevices.address(item.selector)
                result = AudioObjectAddPropertyListener(item.object, &address, Self.audioChanged, client)
            }
            if result == noErr { added.insert(item) }
        }
        watched = added
    }
}

enum AudioDevices {
    static let list = HardwareWatch.Item(camera: false, object: AudioObjectID(kAudioObjectSystemObject),
                                         selector: kAudioHardwarePropertyDevices)
    /// The apps and services using audio.
    static let processes = HardwareWatch.Item(camera: false, object: AudioObjectID(kAudioObjectSystemObject),
                                              selector: kAudioHardwarePropertyProcessObjectList)
    static let service = HardwareWatch.Item(camera: false, object: AudioObjectID(kAudioObjectSystemObject),
                                            selector: kAudioHardwarePropertyServiceRestarted)

    static func address(_ selector: UInt32, _ scope: UInt32 = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func all() -> [AudioDeviceID] { objects(kAudioHardwarePropertyDevices) }

    static func objects(_ selector: UInt32) -> [AudioObjectID] {
        var address = address(selector), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))
    }

    static func number(_ device: AudioDeviceID, _ selector: UInt32) -> UInt32? {
        var address = address(selector), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func text(_ device: AudioDeviceID, _ selector: UInt32) -> String? {
        var address = address(selector), size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func hasStreams(_ device: AudioDeviceID, _ scope: UInt32) -> Bool {
        var address = address(kAudioDevicePropertyStreams, scope), size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }
}

enum Cameras {
    static let list = HardwareWatch.Item(camera: true, object: CMIOObjectID(kCMIOObjectSystemObject),
                                         selector: UInt32(kCMIOHardwarePropertyDevices))

    static func address(_ selector: UInt32) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: selector, mScope: UInt32(kCMIOObjectPropertyScopeGlobal),
                                  mElement: UInt32(kCMIOObjectPropertyElementMain))
    }

    static func all() -> [CMIODeviceID] {
        var address = address(UInt32(kCMIOHardwarePropertyDevices)), size: UInt32 = 0, used: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIODeviceID](repeating: 0, count: Int(size) / MemoryLayout<CMIODeviceID>.size)
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIODeviceID>.size))
    }

    static func isRunning(_ device: CMIODeviceID) -> Bool {
        var address = address(UInt32(kCMIODevicePropertyDeviceIsRunningSomewhere)), value: UInt32 = 0, used: UInt32 = 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return CMIOObjectGetPropertyData(device, &address, 0, nil, size, &used, &value) == noErr && value != 0
    }
}
