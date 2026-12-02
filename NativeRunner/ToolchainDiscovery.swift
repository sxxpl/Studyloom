import Darwin
import Foundation

struct ToolchainDiscovery {
    private let manager = FileManager.default

    func defaultSDK() -> String? {
        developerDirectories().lazy.map { sdk(in: $0).path }.first { manager.fileExists(atPath: $0) }
    }

    func available() -> [String: [NativeToolchain]] {
        let home = getpwuid(getuid()).map { URL(filePath: String(cString: $0.pointee.pw_dir)) }
        let xcodes = developerDirectories()
        let installedXcodes: [(bin: URL, sdk: URL, title: String)] = xcodes.compactMap { developer in
            let cli = developer.lastPathComponent == "CommandLineTools"
            let bin = developer.appending(path: cli ? "usr/bin" : "Toolchains/XcodeDefault.xctoolchain/usr/bin")
            let sdk = sdk(in: developer)
            guard manager.fileExists(atPath: sdk.path) else { return nil }
            return (bin, sdk, xcodeTitle(developer))
        }
        let bundledSwift = installedXcodes.compactMap { option(in: $0.bin, title: $0.title, sdk: $0.sdk) }
        let installedSwift = ["Library/Developer/Toolchains", ".swiftly/toolchains"].flatMap { relative in
            children(of: home?.appending(path: relative)).compactMap { directory in
                option(in: directory.appending(path: "usr/bin"), title: directory.deletingPathExtension().lastPathComponent,
                       sdk: installedXcodes.first?.sdk)
            }
        }
        return ["swift": unique(bundledSwift + installedSwift)]
    }

    private func sdk(in developer: URL) -> URL {
        developer.appending(path: developer.lastPathComponent == "CommandLineTools"
            ? "SDKs/MacOSX.sdk" : "Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk")
    }

    private func option(in bin: URL, title: String, sdk: URL?) -> NativeToolchain? {
        let compiler = bin.appending(path: "swiftc")
        let frontend = bin.appending(path: "swift-frontend")
        guard manager.isExecutableFile(atPath: compiler.path), manager.isExecutableFile(atPath: frontend.path),
              let sdk else { return nil }
        return NativeToolchain(title: title, compiler: compiler.path, sdk: sdk.path)
    }

    private func developerDirectories() -> [URL] {
        let selected = URL(filePath: "/var/db/xcode_select_link").resolvingSymlinksInPath()
        let installed = children(of: URL(filePath: "/Applications")).filter {
            $0.pathExtension == "app" && $0.lastPathComponent.hasPrefix("Xcode")
        }.map { $0.appending(path: "Contents/Developer") }
        var seen = Set<String>()
        return ([selected] + installed + [URL(filePath: "/Library/Developer/CommandLineTools")])
            .filter { seen.insert($0.path).inserted }
    }

    private func children(of root: URL?) -> [URL] {
        guard let root else { return [] }
        return (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles))?
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending } ?? []
    }

    private func xcodeTitle(_ developer: URL) -> String {
        if developer.lastPathComponent == "CommandLineTools" { return "Xcode Command Line Tools" }
        return developer.deletingLastPathComponent().deletingLastPathComponent().deletingPathExtension().lastPathComponent
    }

    private func unique(_ options: [NativeToolchain]) -> [NativeToolchain] {
        var seen = Set<String>()
        return options.filter { seen.insert($0.id).inserted }
    }
}
