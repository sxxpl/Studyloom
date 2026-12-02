import Foundation

enum NativeLanguage: String, Codable, CaseIterable {
    case swift

}

struct NativeToolchain: Codable, Hashable, Identifiable {
    let title: String
    let compiler: String
    let sdk: String

    var id: String { compiler }
}

struct NativeRunnerRequest: Codable {
    static let serviceName = "app.studyloom.learn.runner"
    static let compilerServiceName = "app.studyloom.learn.compiler"

    enum Tool: Codable {
        case swift(NativeToolchain, fileExtension: String?)
        case local(bookmark: Data, launch: LocalToolLaunch)
    }

    enum Operation: Codable {
        case check([CodeTest])
        case run(input: String)

        var isValid: Bool {
            switch self {
            case .run(let input): input.utf8.count <= 4_096
            case .check(let tests):
                (1...5).contains(tests.count) && tests.allSatisfy { $0.input.utf8.count <= 4_096 && $0.output.utf8.count <= 4_096 }
            }
        }
    }

    let tool: Tool
    let source: String
    let operation: Operation

    var usesCompilerService: Bool {
        if case .local(_, let launch) = tool { return launch.mode == .compiler }
        return false
    }
}

struct LocalToolLaunch: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case interpreter, compiler

        var title: String { self == .interpreter ? "Интерпретатор" : "Компилятор" }

        var defaultArguments: [String] {
            self == .interpreter ? ["{source}"] : ["{source}", "-o", "{output}"]
        }
    }

    let mode: Mode
    let fileExtension: String
    let arguments: [String]

    var sourceFilename: String { fileExtension.isEmpty ? "main" : "main.\(fileExtension)" }

    static func isValidFileExtension(_ suffix: String) -> Bool {
        suffix.utf8.count <= 16
            && suffix.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
    }

    var isValid: Bool {
        Self.isValidFileExtension(fileExtension)
            && (1...24).contains(arguments.count)
            && arguments.allSatisfy { !$0.isEmpty && $0.utf8.count <= 1_024 && !$0.utf8.contains(0) }
            && arguments.contains { $0.contains("{source}") }
            && (mode == .compiler) == arguments.contains { $0.contains("{output}") }
    }
}

struct CodeTest: Codable, Equatable {
    let input: String
    let output: String

    func matches(_ actual: String) -> Bool {
        actual.trimmingCharacters(in: .whitespacesAndNewlines) == output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct NativeRunnerReply: Codable {
    let outcome: Outcome
    var count: Int? = nil
    var test: Int? = nil
    var input: String? = nil
    var expected: String? = nil
    var actual: String? = nil
    var message: String? = nil

    enum Outcome: String, Codable {
        case passed, mismatch, output, compileError, error
    }
}

@objc(StudyloomNativeRunnerService)
protocol NativeRunnerService {
    func toolchains(reply: @escaping (Data?) -> Void)
    func check(_ request: Data, reply: @escaping (Data?) -> Void)
}
