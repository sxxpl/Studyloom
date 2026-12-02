import CFNetwork
import Foundation

struct ExternalRunner: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let runtime: String
    let endpoint: URL

    var selectionID: String { "external:\(id.uuidString)" }

    init(id: UUID = UUID(), name: String, runtime: String, address: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let runtime = runtime.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else {
            throw CourseIssue("Укажите название раннера длиной от 1 до 80 символов.")
        }
        guard Course.isValidID(runtime) else {
            throw CourseIssue("Идентификатор среды может содержать строчные латинские буквы, цифры, дефис и подчёркивание.")
        }
        guard var url = URLComponents(string: address),
              let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil,
              url.port.map({ (1...65_535).contains($0) }) ?? true else {
            throw CourseIssue("Укажите полный адрес раннера без логина, пароля и фрагмента.")
        }

        if scheme == "http" {
            guard ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host) else {
                throw CourseIssue("HTTP доступен только на этом Mac. Для удалённого раннера используйте HTTPS.")
            }
            if host == "localhost" { url.host = "127.0.0.1" }
        } else if scheme != "https" {
            throw CourseIssue("Укажите адрес HTTPS или локальный HTTP-адрес.")
        }

        url.scheme = scheme
        guard let endpoint = url.url else { throw CourseIssue("Не удалось прочитать адрес раннера.") }
        self.id = id
        self.name = name
        self.runtime = runtime
        self.endpoint = endpoint
    }
}

@MainActor
struct ExternalCodeRunner: CodeRunner {
    let configuration: ExternalRunner

    private struct Request: Encodable {
        let version = 1
        let runtime: String
        let source: String
        let inputs: [String]
    }

    private struct Reply: Decodable {
        let version: Int
        let status: Status
        let outputs: [String]?
        let message: String?

        enum Status: String, Decodable {
            case ok
            case compileError = "compile_error"
            case runtimeError = "runtime_error"
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let localSession = makeSession(local: true)
    private static let secureSession = makeSession(local: false)
    private static let responseLimit = 96 * 1024

    func check(_ source: String, tests: [CodeTest]) async -> CodeCheckResult {
        guard tests.allSatisfy({ $0.output.utf8.count <= 4_096 }) else {
            return .error("Код или тесты превышают лимиты тренажёра.")
        }
        switch await execute(source, inputs: tests.map(\.input)) {
        case .success(let outputs):
            for (index, test) in tests.enumerated() {
                let actual = outputs[index]
                if !test.matches(actual) {
                    return .mismatch(test: index + 1, input: test.input, expected: test.output, actual: actual)
                }
            }
            return .passed(tests.count)
        case .failure(let failure):
            return failure.checkResult
        }
    }

    func run(_ source: String, input: String) async -> CodeRunResult {
        await execute(source, inputs: [input]).map { $0[0] }
    }

    func checkConnection() async -> Result<Void, CodeRunFailure> {
        // A valid compiler or runtime error also confirms that the endpoint speaks the protocol.
        if case .failure(.runner(let message)) = await execute("", inputs: [""]) {
            return .failure(.runner(message))
        }
        return .success(())
    }

    private func execute(_ source: String, inputs: [String]) async -> Result<[String], CodeRunFailure> {
        guard source.utf8.count <= 16_384, (1...5).contains(inputs.count), inputs.allSatisfy({ $0.utf8.count <= 4_096 }) else {
            return .failure(.runner("Код или данные для запуска превышают лимиты тренажёра."))
        }

        do {
            var request = URLRequest(url: configuration.endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = try JSONEncoder().encode(Request(
                runtime: configuration.runtime, source: source, inputs: inputs
            ))
            let session = configuration.endpoint.scheme == "http" ? Self.localSession : Self.secureSession
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else {
                return .failure(.runner("Раннер вернул ответ в неизвестном формате."))
            }
            guard (200..<300).contains(http.statusCode) else {
                return .failure(.runner("Раннер вернул HTTP \(http.statusCode). Проверьте адрес и протокол."))
            }
            guard http.expectedContentLength <= Self.responseLimit else {
                return .failure(.runner("Ответ раннера превышает 96 КБ."))
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < Self.responseLimit else { return .failure(.runner("Ответ раннера превышает 96 КБ.")) }
                data.append(byte)
            }
            let reply = try JSONDecoder().decode(Reply.self, from: data)
            guard reply.version == 1 else { return .failure(.runner("Раннер использует неподдерживаемую версию протокола.")) }

            switch reply.status {
            case .compileError, .runtimeError:
                let message = reply.message.map { String($0.prefix(6_000)) } ?? "Раннер не прислал описание ошибки."
                return .failure(reply.status == .compileError ? .compilation(message) : .execution(message))
            case .ok:
                guard let outputs = reply.outputs, outputs.count == inputs.count,
                      outputs.allSatisfy({ $0.utf8.count <= 8_192 }) else {
                    return .failure(.runner("Раннер должен вернуть вывод для каждого запуска, до 8 КБ на результат."))
                }

                return .success(outputs)
            }
        } catch is DecodingError {
            return .failure(.runner("Ответ раннера не соответствует протоколу Studyloom."))
        } catch let error as URLError where error.code == .timedOut {
            return .failure(.runner("Раннер не ответил вовремя."))
        } catch {
            return .failure(.runner("Не удалось связаться с «\(configuration.name)». Проверьте, что раннер запущен."))
        }
    }

    private static func makeSession(local: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        if local {
            configuration.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: 0,
                kCFNetworkProxiesHTTPSEnable as String: 0,
                kCFNetworkProxiesSOCKSEnable as String: 0,
                kCFNetworkProxiesProxyAutoConfigEnable as String: 0,
                kCFNetworkProxiesProxyAutoDiscoveryEnable as String: 0
            ]
        }
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }
}
