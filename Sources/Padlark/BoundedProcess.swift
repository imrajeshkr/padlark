import Foundation

/// What a command writes, or nil if it cannot be run or is not done in time. Then
/// it is ended: only the process started here, never one found by name.
func output(of path: String, _ arguments: [String], within seconds: Double) -> Data? {
    let process = Process(), pipe = Pipe(), exited = DispatchSemaphore(value: 0)
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    (process.standardInput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
    process.standardOutput = pipe
    process.terminationHandler = { _ in exited.signal() }
    guard (try? process.run()) != nil else { return nil }
    let deadline = DispatchTime.now() + seconds
    if let data = read(pipe.fileHandleForReading.fileDescriptor, until: deadline), exited.wait(timeout: deadline) == .success {
        return data
    }
    process.terminate()
    if exited.wait(timeout: .now() + 1) == .timedOut, process.isRunning { kill(process.processIdentifier, SIGKILL) }
    return nil
}

/// Everything up to the end. Never waits past the deadline, even when a child of the
/// command keeps the pipe open.
private func read(_ file: Int32, until deadline: DispatchTime) -> Data? {
    var data = Data(), chunk = [UInt8](repeating: 0, count: 65_536)
    while true {
        let now = DispatchTime.now()
        guard now < deadline else { return nil }
        var ready = pollfd(fd: file, events: Int16(POLLIN), revents: 0)
        let count = poll(&ready, 1, Int32((deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000) + 1)
        if count < 0, errno != EINTR { return nil }
        guard count > 0 else { continue }
        let size = Darwin.read(file, &chunk, chunk.count)
        if size == 0 { return data }
        if size < 0, errno != EINTR { return nil }
        if size > 0 { data.append(contentsOf: chunk[0..<size]) }
    }
}
