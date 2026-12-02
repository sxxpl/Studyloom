enum CodeCheckResult {
    case passed(Int)
    case mismatch(test: Int, input: String, expected: String, actual: String)
    case compileError(String)
    case error(String)
}

enum CodeRunFailure: Error {
    case compilation(String)
    case execution(String)
    case runner(String)

    var message: String {
        switch self {
        case .compilation(let message), .execution(let message), .runner(let message): message
        }
    }

    var checkResult: CodeCheckResult {
        switch self {
        case .compilation(let message): .compileError(message)
        case .execution(let message), .runner(let message): .error(message)
        }
    }
}

typealias CodeRunResult = Result<String, CodeRunFailure>

@MainActor
protocol CodeRunner {
    func check(_ source: String, tests: [CodeTest]) async -> CodeCheckResult
    func run(_ source: String, input: String) async -> CodeRunResult
}

enum ExerciseRuntime: String, CaseIterable {
    case javascript

    static func builtIn(for identifier: String) -> Self? {
        Self(rawValue: identifier)
    }

    @MainActor
    func makeRunner() -> any CodeRunner {
        switch self {
        case .javascript: JavaScriptRunner()
        }
    }

    static func title(for identifier: String) -> String {
        switch identifier {
        case "javascript": "JavaScript"
        case "swift": "Swift"
        case "rust": "Rust"
        case "cpp", "cxx": "C++"
        case "python", "python3": "Python"
        case "java": "Java"
        case "ruby": "Ruby"
        case "kotlin": "Kotlin"
        default: identifier
        }
    }
}
