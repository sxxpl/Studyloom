import Darwin
import Foundation

#if STUDYLOOM_LOCAL_COMPILER
private let isCompilerService = true
#else
private let isCompilerService = false
#endif

private final class Service: NSObject, NativeRunnerService, NSXPCListenerDelegate {
    private let queue = DispatchQueue(label: "app.studyloom.learn.runner.jobs")

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: NativeRunnerService.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func check(_ data: Data, reply: @escaping (Data?) -> Void) {
        queue.async {
            let result: NativeRunnerReply
            do {
                guard data.count <= 256 * 1024 else { throw JobError("Запрос превышает лимит тренажёра.") }
                let request = try JSONDecoder().decode(NativeRunnerRequest.self, from: data)
                guard request.usesCompilerService == isCompilerService else {
                    throw JobError("Запрос отправлен несовместимой среде выполнения.")
                }
                result = try CompilerJob(request: request).check()
            } catch {
                result = NativeRunnerReply(outcome: .error, message: error.localizedDescription)
            }
            reply(try? JSONEncoder().encode(result))
        }
    }

    func toolchains(reply: @escaping (Data?) -> Void) {
        guard !isCompilerService else { reply(nil); return }
        DispatchQueue.global(qos: .userInitiated).async {
            reply(try? JSONEncoder().encode(ToolchainDiscovery().available()))
        }
    }
}

// Set process limits before handing control to a compiler or student program.
if CommandLine.arguments.count >= 3, ["--student", "--compiler"].contains(CommandLine.arguments[1]) {
    let compiling = CommandLine.arguments[1] == "--compiler"
    let fileSize = rlim_t(64 * 1024 * 1024)
    let files = rlimit(rlim_cur: fileSize, rlim_max: fileSize)
    let processes = rlimit(rlim_cur: 0, rlim_max: 0)
    let cpuTime: rlim_t = compiling ? 25 : 5
    let cpu = rlimit(rlim_cur: cpuTime, rlim_max: cpuTime)
    let descriptors = rlimit(rlim_cur: 32, rlim_max: 32)
    let core = rlimit(rlim_cur: 0, rlim_max: 0)
    var limits = [(RLIMIT_FSIZE, files), (RLIMIT_CPU, cpu), (RLIMIT_CORE, core)]
    if !compiling { limits += [(RLIMIT_NPROC, processes), (RLIMIT_NOFILE, descriptors)] }
    for (resource, var limit) in limits where setrlimit(resource, &limit) != 0 {
        fputs("Не удалось установить ограничение \(resource): \(String(cString: strerror(errno))).\n", stderr)
        _exit(125)
    }
    let path = CommandLine.arguments[2]
    var arguments = CommandLine.arguments.dropFirst(2).map { strdup($0) } + [nil]
    execv(path, &arguments)
    fputs("Не удалось выполнить файл: \(String(cString: strerror(errno))).\n", stderr)
    _exit(126)
}

private let service = Service()
let listener = NSXPCListener.service()
listener.delegate = service
listener.resume()
