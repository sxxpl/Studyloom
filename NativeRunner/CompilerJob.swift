import Darwin
import Foundation

struct JobError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) { errorDescription = message }
}

struct CompilerJob {
    private static let sandboxLauncher = URL(filePath: "/usr/bin/sandbox-exec")
    let request: NativeRunnerRequest

    func check() throws -> NativeRunnerReply {
        guard request.source.utf8.count <= 16_384, request.operation.isValid else {
            throw JobError("Код или данные для запуска превышают лимиты тренажёра.")
        }

        let manager = FileManager.default
        let folder = URL.temporaryDirectory.appending(path: "Studyloom-\(UUID().uuidString)", directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: folder) }
        let process = JobProcess(folder: folder)
        switch request.tool {
        case .swift(let toolchain, let fileExtension): return try checkSwift(toolchain, fileExtension: fileExtension, process: process)
        case .local(let bookmark, let launch): return try checkLocal(bookmark, launch: launch, process: process)
        }
    }

    private func checkSwift(_ toolchain: NativeToolchain, fileExtension: String?, process: JobProcess) throws -> NativeRunnerReply {
        let compiler = URL(filePath: toolchain.compiler)
        guard ToolchainDiscovery().available()[NativeLanguage.swift.rawValue]?.contains(toolchain) == true else {
            throw JobError("Компилятор недоступен. Проверьте среду в настройках.")
        }
        let folder = process.folder
        let suffix = fileExtension.flatMap { $0.isEmpty ? nil : $0 } ?? "swift"
        guard LocalToolLaunch.isValidFileExtension(suffix) else { throw JobError("Недопустимое расширение исходника.") }
        let source = folder.appending(path: "main.\(suffix)")
        try Data(request.source.utf8).write(to: source)
        let flags = ["-module-cache-path", folder.appending(path: "modules").path, "-sdk", toolchain.sdk]
        let environment = environment(for: compiler, in: folder, sdk: toolchain.sdk)
        let compilation = try process.run(
            executable: compiler, arguments: ["-typecheck", source.path] + flags,
            environment: environment, input: "", timeout: 25
        )
        guard compilation.exitCode == 0 else {
            return compileError(compilation, in: folder)
        }

        // Run the installed Swift interpreter inside the service's sandbox for each test.
        let frontend = compiler.deletingLastPathComponent().appending(path: "swift-frontend")
        return try runProgram(executable: frontend, arguments: ["-frontend", "-interpret", source.path] + flags,
                            environment: environment, process: process)
    }

    private func checkLocal(_ bookmark: Data, launch: LocalToolLaunch, process: JobProcess) throws -> NativeRunnerReply {
        guard launch.isValid else { throw JobError("Проверьте параметры запуска раннера в настройках.") }
        var stale = false
        guard let executable = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                        relativeTo: nil, bookmarkDataIsStale: &stale),
              (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw JobError("Файл раннера недоступен. Выберите его заново в настройках.")
        }

        let folder = process.folder
        let source = folder.appending(path: launch.sourceFilename)
        let output = folder.appending(path: "program")
        try Data(request.source.utf8).write(to: source)
        let sdk = ToolchainDiscovery().defaultSDK()
        let environment = environment(for: executable, in: folder, sdk: sdk)
        let arguments = try launch.arguments.map { argument in
            if argument.contains("{sdk}"), sdk == nil { throw JobError("Для этого раннера нужен установленный SDK macOS.") }
            return argument.replacingOccurrences(of: "{source}", with: source.path)
                .replacingOccurrences(of: "{output}", with: output.path)
                .replacingOccurrences(of: "{sdk}", with: sdk ?? "")
        }

        switch launch.mode {
        case .interpreter:
            return try runProgram(executable: executable, arguments: arguments, environment: environment, process: process)
        case .compiler:
            let compile = isolationArguments(executable, in: folder, compiler: true, sdk: sdk) + arguments
            let compilation = try process.run(executable: launcher(), arguments: ["--compiler", Self.sandboxLauncher.path] + compile,
                                              environment: environment, input: "", timeout: 25, memoryLimit: 1024 * 1024 * 1024)
            guard compilation.exitCode == 0 else { return compileError(compilation, in: folder) }
            let attributes = try? FileManager.default.attributesOfItem(atPath: output.path)
            guard attributes?[.type] as? FileAttributeType == .typeRegular else {
                throw JobError("Компилятор не создал исполняемый файл {output}. Проверьте аргументы раннера.")
            }
            return try runProgram(executable: Self.sandboxLauncher, arguments: isolationArguments(output, in: folder),
                                environment: environment, process: process)
        }
    }

    private func isolationArguments(_ executable: URL, in folder: URL, compiler: Bool = false, sdk: String? = nil) -> [String] {
        // The build service enters a restricted profile for each child, before starting any tool or learner code.
        var profile = """
        (version 1)
        (deny default)
        (import "system.sb")
        (deny network*)
        (allow process-exec)
        (allow process-info* (target self))
        (allow sysctl-read)
        (allow file-read-metadata file-test-existence)
        (deny file-read* file-map-executable (subpath "/System/Volumes/Data"))
        (allow file-read* file-map-executable (subpath "/usr/bin") (subpath (param "JOB")))
        (allow file-write* (subpath (param "JOB")))
        """
        var paths = ["-D", "JOB=\(canonicalPath(folder.path))"]
        if compiler {
            let binary = URL(filePath: canonicalPath(executable.path))
            let bin = binary.deletingLastPathComponent()
            let root = bin.deletingLastPathComponent()
            profile += "\n(allow process-fork)\n(allow file-read* file-map-executable (literal (param \"TOOL\")))"
            paths += ["-D", "TOOL=\(binary.path)"]
            if bin.lastPathComponent == "bin" {
                profile += "\n(allow file-read* file-map-executable (subpath (param \"BIN\")) (subpath (param \"LIB\")))"
                paths += ["-D", "BIN=\(bin.path)", "-D", "LIB=\(root.appending(path: "lib").path)"]
            }
            if let sdk {
                profile += "\n(allow file-read* file-map-executable (subpath (param \"SDK\")))"
                paths += ["-D", "SDK=\(canonicalPath(sdk))"]
            }
        }
        return ["-p", profile] + paths + [executable.path]
    }

    private func canonicalPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func environment(for executable: URL, in folder: URL, sdk: String?) -> [String: String] {
        var variables = [
            "PATH": [executable.deletingLastPathComponent().path, "/usr/bin", "/bin"].joined(separator: ":"),
            "HOME": folder.path,
            "TMPDIR": folder.path,
            "LC_ALL": "en_US.UTF-8"
        ]
        variables["SDKROOT"] = sdk
        return variables
    }

    private func compileError(_ result: JobProcess.Result, in folder: URL) -> NativeRunnerReply {
        let detail = result.diagnostic(fallback: "Компилятор завершился с ошибкой.")
            .replacingOccurrences(of: folder.path + "/", with: "")
        return NativeRunnerReply(outcome: .compileError, message: detail)
    }

    private func runProgram(executable: URL, arguments: [String], environment: [String: String],
                            process: JobProcess) throws -> NativeRunnerReply {
        let launcher = try launcher()
        func execute(input: String) throws -> String {
            let run = try process.run(
                executable: launcher, arguments: ["--student", executable.path] + arguments,
                environment: environment, input: input, timeout: 6, memoryLimit: 512 * 1024 * 1024
            )
            guard run.exitCode == 0 else {
                let detail = run.diagnostic(fallback: "Программа завершилась с кодом \(run.exitCode).")
                    .replacingOccurrences(of: process.folder.path + "/", with: "")
                throw JobError(detail)
            }
            return run.stdout
        }

        switch request.operation {
        case .run(let input):
            return NativeRunnerReply(outcome: .output, actual: try execute(input: input))
        case .check(let tests):
            for (index, test) in tests.enumerated() {
                let actual: String
                do {
                    actual = try execute(input: test.input)
                } catch {
                    return NativeRunnerReply(outcome: .error, message: "Тест \(index + 1). \(error.localizedDescription)")
                }
                if !test.matches(actual) {
                    return NativeRunnerReply(outcome: .mismatch, test: index + 1, input: test.input,
                                             expected: test.output, actual: actual)
                }
            }
            return NativeRunnerReply(outcome: .passed, count: tests.count)
        }
    }

    private func launcher() throws -> URL {
        guard let url = Bundle.main.executableURL else { throw JobError("Среда выполнения недоступна.") }
        return url
    }
}
