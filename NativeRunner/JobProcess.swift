import Darwin
import Foundation

struct JobProcess {
    let folder: URL
    private let outputLimit: UInt64 = 32_768

    struct Result {
        let exitCode: Int32
        let stdout: String
        let stderr: String

        func diagnostic(fallback: String) -> String {
            let text = (stderr.isEmpty ? stdout : stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? fallback : String(text.prefix(6_000))
        }
    }

    func run(executable: URL, arguments: [String], environment: [String: String], input: String,
             timeout: TimeInterval, memoryLimit: UInt64? = nil) throws -> Result {
        let token = UUID().uuidString
        let inputURL = folder.appending(path: "\(token).in")
        let stdout = folder.appending(path: "\(token).out")
        let stderr = folder.appending(path: "\(token).err")
        try Data(input.utf8).write(to: inputURL)
        try Data().write(to: stdout)
        try Data().write(to: stderr)
        let outputFile = try FileHandle(forReadingFrom: stdout)
        defer { try? outputFile.close() }
        let errorFile = try FileHandle(forReadingFrom: stderr)
        defer { try? errorFile.close() }

        var attributes: posix_spawnattr_t?
        var actions: posix_spawn_file_actions_t?
        try require(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        try require(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try require(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)))
        try require(posix_spawnattr_setpgroup(&attributes, 0))
        try require(posix_spawn_file_actions_addchdir_np(&actions, folder.path))
        try require(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, inputURL.path, O_RDONLY, 0))
        try require(posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, stdout.path, O_WRONLY, 0))
        try require(posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, stderr.path, O_WRONLY, 0))

        var argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
        var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            for pointer in argv + envp { free(pointer) }
        }
        var pid: pid_t = 0
        try require(posix_spawn(&pid, executable.path, &actions, &attributes, &argv, &envp))

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var status: Int32 = 0
        while true {
            let waited = waitpid(pid, &status, WNOHANG)
            if waited == pid {
                _ = kill(-pid, SIGKILL)
                break
            }
            if waited < 0, errno != EINTR {
                _ = kill(-pid, SIGKILL)
                throw JobError("Не удалось получить результат запуска.")
            }
            let outputExceeded = size(of: outputFile) > outputLimit || size(of: errorFile) > outputLimit
            let memoryExceeded = memoryLimit.map { residentMemory(of: pid) > $0 } ?? false
            if outputExceeded || memoryExceeded || ProcessInfo.processInfo.systemUptime >= deadline {
                _ = kill(-pid, SIGKILL)
                while waitpid(pid, &status, 0) < 0, errno == EINTR {}
                if outputExceeded { throw JobError("Программа превысила лимит вывода.") }
                if memoryExceeded { throw JobError("Программа превысила лимит памяти.") }
                throw JobError("Превышено время выполнения.")
            }
            Thread.sleep(forTimeInterval: 0.015)
        }

        // Reading is capped even when the child exits before the polling interval.
        let output = try boundedText(outputFile)
        let errors = try boundedText(errorFile)
        let exitCode = status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        return Result(exitCode: exitCode, stdout: output, stderr: errors)
    }

    private func require(_ status: Int32) throws {
        guard status == 0 else {
            throw JobError("Не удалось запустить инструмент (\(String(cString: strerror(status)))).")
        }
    }

    private func size(of file: FileHandle) -> UInt64 {
        var metadata = stat()
        guard fstat(file.fileDescriptor, &metadata) == 0 else { return 0 }
        return UInt64(metadata.st_size)
    }

    private func residentMemory(of pid: pid_t) -> UInt64 {
        var info = proc_taskinfo()
        let length = Int32(MemoryLayout<proc_taskinfo>.size)
        let read = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, length)
        return read == length ? info.pti_resident_size : 0
    }

    private func boundedText(_ file: FileHandle) throws -> String {
        let data = try file.read(upToCount: Int(outputLimit) + 1) ?? Data()
        guard data.count <= outputLimit else { throw JobError("Программа превысила лимит вывода.") }
        return String(decoding: data, as: UTF8.self)
    }
}
