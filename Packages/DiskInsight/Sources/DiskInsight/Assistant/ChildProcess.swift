import Darwin
import Foundation

struct SpawnError: Error {
    let message: String

    init(_ code: Int32) {
        message = String(cString: strerror(code))
    }
}

/// A child in its own process group, so that its helpers can be stopped with it.
struct ChildProcess {
    let pid: pid_t
    /// Parent ends of the child's standard streams.
    let input: Int32
    let output: Int32
    let errors: Int32

    init(executable: String, arguments: [String], environment: [String: String], folder: String) throws {
        let stdin = try Self.pipe()
        let stdout = try Self.pipe()
        let stderr = try Self.pipe()
        let childEnds = [stdin.read, stdout.write, stderr.write]
        let parentEnds = [stdin.write, stdout.read, stderr.read]
        defer { childEnds.forEach { _ = close($0) } }
        do {
            pid = try Self.spawn(executable, [executable] + arguments,
                                 environment.map { "\($0.key)=\($0.value)" }, folder, childEnds)
        } catch {
            parentEnds.forEach { _ = close($0) }
            throw error
        }
        (input, output, errors) = (stdin.write, stdout.read, stderr.read)
        parentEnds.forEach { _ = fcntl($0, F_SETFL, O_NONBLOCK) }
        // A child that exits without reading must not raise SIGPIPE.
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
    }

    private static func pipe() throws -> (read: Int32, write: Int32) {
        var ends: [Int32] = [0, 0]
        guard Darwin.pipe(&ends) == 0 else { throw SpawnError(errno) }
        ends.forEach { _ = fcntl($0, F_SETFD, FD_CLOEXEC) }
        return (ends[0], ends[1])
    }

    private static func spawn(_ executable: String, _ arguments: [String], _ environment: [String],
                              _ folder: String, _ streams: [Int32]) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        for (number, descriptor) in streams.enumerated() {
            posix_spawn_file_actions_adddup2(&actions, descriptor, Int32(number))
        }
        posix_spawn_file_actions_addchdir_np(&actions, folder)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)
        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.map { strdup($0) } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        guard code == 0 else { throw SpawnError(code) }
        return pid
    }

    /// True once the child has exited. It stays unreaped, so its group id cannot be reused.
    var hasExited: Bool {
        var info = siginfo_t()
        return waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0 && info.si_pid == pid
    }

    /// Stops whatever is left of the group, reaps the child and returns its wait status.
    func finish(graceful: Bool) -> Int32 {
        if graceful && !hasExited {
            kill(-pid, SIGTERM)
            for _ in 0..<50 where !hasExited { usleep(10_000) }
        }
        kill(-pid, SIGKILL)
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        return status
    }
}
