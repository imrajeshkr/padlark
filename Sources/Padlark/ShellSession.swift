import Darwin
import Foundation
import PadCore

/// One shell in its own terminal. Ending it ends everything started from it.
/// Input comes only from `send`; nothing is ever sent on a program's behalf.
final class ShellSession {
    struct Failed: Error { let code: Int32 }

    let pid: pid_t
    /// Called on the main thread, at most thirty times a second.
    var changed: () -> Void = {}
    /// Called once on the main thread when the shell ends by itself.
    var ended: () -> Void = {}

    /// Used only through `withTerminal`: once closed, its number may belong to
    /// something else.
    private let terminal: Int32
    private let gate = NSLock()
    private var closed = false
    private let lock = NSLock()
    private var screen: TerminalScreen
    private var telling = false, told = 0.0
    private var over = false
    private let cleaning = NSLock()
    private var cleaned = false
    private let reading = DispatchQueue(label: "local.padlark.terminal.read", qos: .userInitiated)
    private let writing = DispatchQueue(label: "local.padlark.terminal.write", qos: .userInitiated)
    private var output: DispatchSourceRead?
    private var exit: DispatchSourceProcess?

    /// The shell chosen for this user account.
    static var userShell: String {
        let shell = getpwuid(getuid())?.pointee.pw_shell.map { String(cString: $0) } ?? ""
        return FileManager.default.isExecutableFile(atPath: shell) ? shell : "/bin/zsh"
    }

    /// Little of the app's own surroundings: a login shell sets up the rest.
    static var environment: [String: String] {
        let own = ProcessInfo.processInfo.environment
        var values = own.filter { key, _ in
            ["USER", "LOGNAME", "TMPDIR", "SSH_AUTH_SOCK", "LANG", "__CF_USER_TEXT_ENCODING"].contains(key) || key.hasPrefix("LC_")
        }
        values["HOME"] = NSHomeDirectory()
        values["PATH"] = "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        (values["TERM"], values["COLORTERM"], values["TERM_PROGRAM"]) = ("xterm-256color", "truecolor", "Padlark")
        // For our own install script, which would end the shell it runs in.
        values["PADLARK_TERMINAL"] = "1"
        if values["LANG"] == nil, values["LC_ALL"] == nil { values["LC_CTYPE"] = "UTF-8" }
        return values
    }

    init(shell: String = userShell, folder: String = NSHomeDirectory(), environment: [String: String] = environment,
         columns: Int, rows: Int) throws {
        screen = TerminalScreen(columns: columns, rows: rows)
        var ours: Int32 = 0, theirs: Int32 = 0, size = Self.size(columns, rows)
        var name = [CChar](repeating: 0, count: 128)
        guard openpty(&ours, &theirs, &name, nil, &size) == 0 else { throw Failed(code: errno) }
        defer { close(theirs) }
        // No other program the app starts may hold this open.
        _ = fcntl(ours, F_SETFD, FD_CLOEXEC)
        _ = fcntl(ours, F_SETFL, O_NONBLOCK)
        var modes = termios()
        if tcgetattr(theirs, &modes) == 0 {
            modes.c_iflag |= tcflag_t(IUTF8)
            tcsetattr(theirs, TCSANOW, &modes)
        }

        var attributes: posix_spawnattr_t?, actions: posix_spawn_file_actions_t?
        posix_spawnattr_init(&attributes)
        posix_spawn_file_actions_init(&actions)
        defer {
            posix_spawnattr_destroy(&attributes)
            posix_spawn_file_actions_destroy(&actions)
        }
        // A session of its own, whose terminal is the first one it opens. The app
        // ignores some signals; the shell must not inherit that.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT
                                                        | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        var signals = sigset_t()
        sigfillset(&signals)
        posix_spawnattr_setsigdefault(&attributes, &signals)
        sigemptyset(&signals)
        posix_spawnattr_setsigmask(&attributes, &signals)
        Self.standAlone(&attributes)
        posix_spawn_file_actions_addopen(&actions, 0, name, O_RDWR, 0)
        posix_spawn_file_actions_adddup2(&actions, 0, 1)
        posix_spawn_file_actions_adddup2(&actions, 0, 2)
        posix_spawn_file_actions_addchdir_np(&actions, folder)

        // The dash asks for a login shell.
        var arguments = [strdup("-" + (shell as NSString).lastPathComponent), nil]
        var variables = environment.merging(["SHELL": shell]) { $1 }.map { strdup("\($0)=\($1)") } + [nil]
        defer { (arguments + variables).forEach { free($0) } }
        var child: pid_t = 0
        let result = posix_spawn(&child, shell, &actions, &attributes, &arguments, &variables)
        guard result == 0 else {
            close(ours)
            throw Failed(code: result)
        }
        (pid, terminal) = (child, ours)
    }

    /// Call once `changed` and `ended` are set.
    func run() {
        let output = DispatchSource.makeReadSource(fileDescriptor: terminal, queue: reading)
        output.setEventHandler { [weak self] in self?.read() }
        // Closed only here: the source needs it until then.
        output.setCancelHandler { [self] in shut() }
        self.output = output
        output.resume()
        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global(qos: .userInitiated))
        exit.setEventHandler { [weak self] in
            guard let self, clean() else { return }
            DispatchQueue.main.async { self.ended() }
        }
        self.exit = exit
        exit.resume()
    }

    deinit { if !cleaned { end() } }

    /// The screen as it is now.
    var current: TerminalScreen { lock.withLock { screen } }

    func send(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        writing.async { [weak self] in
            var rest = bytes[...]
            while let self, !rest.isEmpty, !self.lock.withLock({ self.over }) {
                let done = withTerminal { file in rest.withUnsafeBytes { (write(file, $0.baseAddress, $0.count), errno) } }
                guard let done else { return }
                if done.0 > 0 {
                    rest = rest.dropFirst(done.0)
                } else if done.1 == EAGAIN {
                    // The program is not reading. Look again soon, without holding anything up.
                    usleep(20_000)
                } else if done.1 != EINTR {
                    return
                }
            }
        }
    }

    func resize(columns: Int, rows: Int) {
        let same = lock.withLock {
            defer { screen.resize(columns: columns, rows: rows) }
            return over || (screen.columns, screen.rows) == (columns, rows)
        }
        guard !same else { return }
        var size = Self.size(columns, rows)
        _ = withTerminal { ioctl($0, TIOCSWINSZ, &size) }
        changed()
    }

    func clear() {
        lock.withLock { screen.clear() }
        changed()
    }

    /// Where the shell is, for opening another terminal there.
    var folder: URL? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Ends the shell and everything started from it, and waits until it is gone:
    /// a fraction of a second.
    func end() { _ = clean() }

    /// Something runs in it, in front or behind. An idle prompt, with whatever helpers
    /// the shell itself keeps in its own group, does not count.
    var busy: Bool {
        guard !lock.withLock({ over }) else { return false }
        if let front = withTerminal({ tcgetpgrp($0) }), front > 0, front != pid { return true }
        return members().contains { getsid($0) == pid && getpgid($0) != pid }
    }

    // MARK: Inside

    /// Nil once it is closed. Nothing done with it may wait.
    private func withTerminal<Value>(_ use: (Int32) -> Value) -> Value? {
        gate.withLock { closed ? nil : use(terminal) }
    }

    private func shut() {
        gate.withLock {
            if !closed { close(terminal) }
            closed = true
        }
    }

    private static func size(_ columns: Int, _ rows: Int) -> winsize {
        winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns), ws_xpixel: 0, ws_ypixel: 0)
    }

    /// macOS counts a program started by an app as part of it, so the shell would
    /// get the app's own permissions. This makes it answer for itself.
    private static func standAlone(_ attributes: inout posix_spawnattr_t?) {
        typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") else {
            return note("terminal shares the app's permissions")
        }
        let result = unsafeBitCast(symbol, to: Disclaim.self)(&attributes, 1)
        if result != 0 { note("terminal shares the app's permissions \(result)") }
    }

    private func read() {
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        // A program that never stops talking still lets others have a turn.
        for _ in 0..<4 {
            guard let (count, error) = withTerminal({ (Darwin.read($0, &buffer, buffer.count), errno) }) else { break }
            guard count > 0 else {
                // Nothing holds the other end any more.
                if count == 0 || (error != EAGAIN && error != EINTR) { output?.cancel() }
                break
            }
            lock.withLock { screen.feed(buffer[..<count]) }
            tell()
        }
    }

    private func tell() {
        let now = ProcessInfo.processInfo.systemUptime
        let wait: Double? = lock.withLock {
            if telling { return nil }
            telling = true
            return max(told + 1.0 / 30 - now, 0)
        }
        guard let wait else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            lock.withLock { (self.telling, self.told) = (false, ProcessInfo.processInfo.systemUptime) }
            changed()
        }
    }

    /// Everything in the shell's session or started from it, apart from the shell.
    private func members() -> Set<pid_t> {
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        var children: [pid_t: [pid_t]] = [:], found: Set<pid_t> = []
        for other in pids.prefix(max(count, 0)) where other > 1 && other != pid {
            if getsid(other) == pid { found.insert(other) }
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            if proc_pidinfo(other, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size {
                children[pid_t(info.pbsi_ppid), default: []].append(other)
            }
        }
        var next = Array(found) + [pid]
        while let parent = next.popLast() {
            for child in children[parent] ?? [] where found.insert(child).inserted { next.append(child) }
        }
        return found
    }

    private var shellGone: Bool {
        var info = siginfo_t()
        // Left as it is, so its number stays taken until the rest is gone.
        return waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) != 0 || info.si_pid == pid
    }

    /// False if it had been done before.
    private func clean() -> Bool {
        cleaning.lock()
        defer { cleaning.unlock() }
        guard !cleaned else { return false }
        lock.withLock { over = true }
        exit?.cancel()
        let start = members()
        for member in start { kill(member, SIGHUP); kill(member, SIGCONT) }
        if !shellGone { kill(pid, SIGHUP); kill(pid, SIGCONT) }
        for _ in 0..<15 where !shellGone || start.contains(where: { kill($0, 0) == 0 }) { usleep(20_000) }
        // Whatever ignored that, or was started meanwhile.
        for _ in 0..<20 {
            let rest = members()
            for member in rest { kill(member, SIGKILL) }
            let gone = shellGone
            if !gone { kill(pid, SIGKILL) }
            if gone, rest.isEmpty { break }
            usleep(10_000)
        }
        var status: Int32 = 0
        waitpid(pid, &status, WNOHANG)
        // Its last words.
        reading.sync { read() }
        output?.cancel()
        if output == nil { shut() }
        cleaned = true
        return true
    }
}
