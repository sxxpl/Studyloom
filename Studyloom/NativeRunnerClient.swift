import Foundation

enum NativeRunnerClient {
    static func check(_ request: NativeRunnerRequest) async throws -> NativeRunnerReply {
        let input = try JSONEncoder().encode(request)
        let service = request.usesCompilerService ? NativeRunnerRequest.compilerServiceName : NativeRunnerRequest.serviceName
        let data = try await requestData(service: service, timeout: 60) { $0.check(input, reply: $1) }
        return try JSONDecoder().decode(NativeRunnerReply.self, from: data)
    }

    static func toolchains() async throws -> [String: [NativeToolchain]] {
        let data = try await requestData(timeout: 8) { $0.toolchains(reply: $1) }
        return try JSONDecoder().decode([String: [NativeToolchain]].self, from: data)
    }

    private static func requestData(
        service: String = NativeRunnerRequest.serviceName, timeout: TimeInterval,
        send: (NativeRunnerService, @escaping (Data?) -> Void) -> Void
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let connection = NSXPCConnection(serviceName: service)
            let pending = PendingRequest(connection: connection, continuation: continuation)
            connection.remoteObjectInterface = NSXPCInterface(with: NativeRunnerService.self)
            connection.interruptionHandler = { pending.fail() }
            connection.invalidationHandler = { pending.fail() }
            connection.resume()

            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in pending.fail() }) as? NativeRunnerService else {
                pending.fail()
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak pending] in
                pending?.fail("Среда выполнения не ответила вовремя.")
            }
            send(proxy) { data in
                if let data { pending.finish(.success(data)) } else { pending.fail() }
            }
        }
    }

    private final class PendingRequest: @unchecked Sendable {
        let connection: NSXPCConnection
        let lock = NSLock()
        var continuation: CheckedContinuation<Data, Error>?

        init(connection: NSXPCConnection, continuation: CheckedContinuation<Data, Error>) {
            self.connection = connection
            self.continuation = continuation
        }

        func fail(_ message: String = "Не удалось связаться с локальной средой выполнения.") {
            finish(.failure(CourseIssue(message)))
        }

        func finish(_ result: Result<Data, Error>) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            guard let pending else { return }
            connection.invalidationHandler = nil
            connection.interruptionHandler = nil
            connection.invalidate()
            pending.resume(with: result)
        }
    }
}

@MainActor
struct NativeCodeRunner: CodeRunner {
    enum Tool {
        case swift(NativeToolchain)
        case local(LocalRunner)
    }

    let tool: Tool
    let fileExtension: String?

    func check(_ source: String, tests: [CodeTest]) async -> CodeCheckResult {
        do {
            let reply = try await execute(source, operation: .check(tests))
            switch reply.outcome {
            case .passed:
                return .passed(reply.count ?? tests.count)
            case .mismatch:
                return .mismatch(test: reply.test ?? 1, input: reply.input ?? "",
                                 expected: reply.expected ?? "", actual: reply.actual ?? "")
            case .compileError:
                return .compileError(reply.message ?? "Компилятор завершился с ошибкой.")
            case .error:
                return .error(reply.message ?? "Не удалось выполнить код.")
            case .output:
                return .error("Локальная среда вернула вывод вместо результата проверки.")
            }
        } catch {
            return .error(error.localizedDescription)
        }
    }

    func run(_ source: String, input: String) async -> CodeRunResult {
        do {
            let reply = try await execute(source, operation: .run(input: input))
            switch reply.outcome {
            case .output:
                guard let output = reply.actual else { return .failure(.runner("Среда не вернула вывод.")) }
                return .success(output)
            case .compileError:
                return .failure(.compilation(reply.message ?? "Компилятор завершился с ошибкой."))
            case .error:
                return .failure(.execution(reply.message ?? "Не удалось выполнить код."))
            case .passed, .mismatch:
                return .failure(.runner("Локальная среда вернула результат проверки вместо вывода."))
            }
        } catch {
            return .failure(.runner(error.localizedDescription))
        }
    }

    private func execute(_ source: String, operation: NativeRunnerRequest.Operation) async throws -> NativeRunnerReply {
        let target: NativeRunnerRequest.Tool
        switch tool {
        case .swift(let toolchain):
            target = .swift(toolchain, fileExtension: fileExtension)
        case .local(let runner):
            let launch = LocalToolLaunch(mode: runner.launch.mode,
                                         fileExtension: fileExtension ?? runner.launch.fileExtension,
                                         arguments: runner.launch.arguments)
            target = .local(bookmark: try runner.executable.serviceBookmark(), launch: launch)
        }
        return try await NativeRunnerClient.check(NativeRunnerRequest(tool: target, source: source, operation: operation))
    }
}

struct LocalRunner: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let runtime: String
    let executable: LocalExecutable
    let launch: LocalToolLaunch

    var selectionID: String { "local:\(id.uuidString)" }

    init(id: UUID = UUID(), name: String, runtime: String, executable: LocalExecutable, launch: LocalToolLaunch) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let runtime = runtime.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...80).contains(name.count) else { throw CourseIssue("Укажите название раннера длиной от 1 до 80 символов.") }
        guard Course.isValidID(runtime) else {
            throw CourseIssue("Идентификатор среды может содержать строчные латинские буквы, цифры, дефис и подчёркивание.")
        }
        guard launch.isValid else {
            throw CourseIssue("Проверьте аргументы запуска. Укажите {source}, а для компилятора ещё и {output}.")
        }
        self.id = id
        self.name = name
        self.runtime = runtime
        self.executable = executable
        self.launch = launch
    }
}

struct LocalExecutable: Codable, Equatable {
    let path: String
    private let bookmark: Data

    init(url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard Self.isExecutable(url) else { throw CourseIssue("Выберите исполняемый файл компилятора или интерпретатора.") }
        path = url.path
        bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func serviceBookmark() throws -> Data {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else {
            throw CourseIssue("Studyloom потерял доступ к файлу раннера. Выберите его заново в настройках.")
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard Self.isExecutable(url) else { throw CourseIssue("Файл раннера недоступен. Выберите его заново в настройках.") }
        return try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func isExecutable(_ url: URL) -> Bool {
        let file = url.resolvingSymlinksInPath()
        return (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            && FileManager.default.isExecutableFile(atPath: file.path)
    }
}
