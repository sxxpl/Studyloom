import SwiftUI
import UniformTypeIdentifiers

enum CustomRunner: Identifiable, Equatable {
    case local(LocalRunner)
    case external(ExternalRunner)

    var id: String {
        switch self {
        case .local(let runner): runner.selectionID
        case .external(let runner): runner.selectionID
        }
    }

    var name: String {
        switch self {
        case .local(let runner): runner.name
        case .external(let runner): runner.name
        }
    }

    var runtime: String {
        switch self {
        case .local(let runner): runner.runtime
        case .external(let runner): runner.runtime
        }
    }

    var detail: String {
        switch self {
        case .local(let runner): runner.executable.path
        case .external(let runner): runner.endpoint.absoluteString
        }
    }
}

struct RunnerOption: Identifiable, Equatable {
    enum Provider: Equatable {
        case builtIn(ExerciseRuntime)
        case native(NativeToolchain)
        case custom(CustomRunner)
    }

    let provider: Provider

    var id: String {
        switch provider {
        case .builtIn(let runtime): "builtin:\(runtime.rawValue)"
        case .native(let toolchain): toolchain.id
        case .custom(let runner): runner.id
        }
    }

    var title: String {
        switch provider {
        case .builtIn: "Встроенный раннер"
        case .native(let toolchain): toolchain.title
        case .custom(let runner): runner.name
        }
    }

    var detail: String? {
        switch provider {
        case .builtIn: nil
        case .native(let toolchain): toolchain.compiler
        case .custom(let runner): runner.detail
        }
    }

    @MainActor
    func makeRunner(fileExtension: String?) -> any CodeRunner {
        switch provider {
        case .builtIn(let runtime): runtime.makeRunner()
        case .native(let toolchain): NativeCodeRunner(tool: .swift(toolchain), fileExtension: fileExtension)
        case .custom(.local(let runner)): NativeCodeRunner(tool: .local(runner), fileExtension: fileExtension)
        case .custom(.external(let runner)): ExternalCodeRunner(configuration: runner)
        }
    }

    @MainActor
    func diagnose(runtime: String) async -> RunnerDiagnostic {
        let suffix: String?
        if case .custom(.local(let runner)) = provider { suffix = runner.launch.fileExtension } else { suffix = nil }
        if let probe = RunnerProbe.find(runtime: runtime, fileExtension: suffix) {
            let result = await makeRunner(fileExtension: probe.fileExtension).run(probe.source, input: "")
            switch result {
            case .success(let output):
                if output.trimmingCharacters(in: .whitespacesAndNewlines) == "42" { return .ready }
                let preview = output.isEmpty ? "пустой вывод" : "«\(output.prefix(160))»"
                return .failed("Пробный код должен вывести 42. Раннер вернул \(preview).")
            case .failure(let failure):
                return .failed(failure.message)
            }
        }

        switch provider {
        case .custom(.local(let runner)):
            do {
                _ = try runner.executable.serviceBookmark()
                return .partial("Исполняемый файл доступен. Для проверки запуска используйте код задания.")
            } catch {
                return .failed(error.localizedDescription)
            }
        case .custom(.external(let runner)):
            switch await ExternalCodeRunner(configuration: runner).checkConnection() {
            case .success:
                return .partial("HTTP-раннер ответил. Для проверки запуска используйте код задания.")
            case .failure(let failure):
                return .failed(failure.message)
            }
        case .native, .builtIn:
            return .partial("Раннер подключён. Для проверки запуска используйте код задания.")
        }
    }
}

enum RunnerDiagnostic: Equatable {
    case ready
    case partial(String)
    case failed(String)
}

private struct RunnerProbe {
    let fileExtension: String
    let source: String

    static func find(runtime: String, fileExtension: String?) -> Self? {
        let runtimeByExtension = ["js": "javascript", "swift": "swift", "py": "python", "rb": "ruby",
                                  "rs": "rust", "java": "java", "c": "c", "cpp": "cpp"]
        let fallback = fileExtension.flatMap { runtimeByExtension[$0] }
        return probe(for: runtime) ?? fallback.flatMap(probe(for:))
    }

    private static func probe(for runtime: String) -> Self? {
        switch runtime {
        case "javascript": Self(fileExtension: "js", source: "console.log(42)")
        case "swift": Self(fileExtension: "swift", source: "print(42)")
        case "python", "python3", "python-demo": Self(fileExtension: "py", source: "print(42)")
        case "ruby": Self(fileExtension: "rb", source: "puts 42")
        case "rust": Self(fileExtension: "rs", source: "fn main() { println!(\"42\"); }")
        case "java": Self(fileExtension: "java", source: "class Main { public static void main(String[] args) { System.out.println(42); } }")
        case "c": Self(fileExtension: "c", source: "#include <stdio.h>\nint main(void) { puts(\"42\"); return 0; }")
        case "cpp", "cxx": Self(fileExtension: "cpp", source: "#include <iostream>\nint main() { std::cout << 42; }")
        default: nil
        }
    }
}

@MainActor
final class ToolchainSettings: ObservableObject {
    @Published private(set) var options: [String: [NativeToolchain]] = [:]
    @Published private(set) var selections: [String: String]
    @Published private(set) var customRunners: [CustomRunner]
    @Published private(set) var loading = false
    @Published private(set) var issue: String?

    private let defaults: UserDefaults
    private let selectionKey = "studyloom.toolchains"
    private let externalKey = "studyloom.external-runners.v1"
    private let localKey = "studyloom.local-runners.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selections = defaults.dictionary(forKey: selectionKey) as? [String: String] ?? [:]
        let external = defaults.data(forKey: externalKey).flatMap {
            try? JSONDecoder().decode([ExternalRunner].self, from: $0)
        } ?? []
        let local = defaults.data(forKey: localKey).flatMap {
            try? JSONDecoder().decode([LocalRunner].self, from: $0)
        } ?? []
        customRunners = local.filter { $0.launch.isValid }.map(CustomRunner.local) + external.compactMap {
            (try? ExternalRunner(id: $0.id, name: $0.name, runtime: $0.runtime, address: $0.endpoint.absoluteString))
                .map(CustomRunner.external)
        }
    }

    var runtimes: [String] {
        let local = ExerciseRuntime.allCases.map(\.rawValue) + NativeLanguage.allCases.map(\.rawValue)
        let additional = Set(customRunners.map(\.runtime)).subtracting(local)
        return local + additional.sorted()
    }

    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            options = try await NativeRunnerClient.toolchains()
            issue = nil
        } catch {
            issue = error.localizedDescription
        }
    }

    func runners(for runtime: String) -> [RunnerOption] {
        var result: [RunnerOption] = []
        if let builtIn = ExerciseRuntime.builtIn(for: runtime) {
            result.append(RunnerOption(provider: .builtIn(builtIn)))
        }
        result += (options[runtime] ?? []).map { RunnerOption(provider: .native($0)) }
        result += customRunners.filter { $0.runtime == runtime }.map { RunnerOption(provider: .custom($0)) }
        return result
    }

    func select(_ id: String, for runtime: String) {
        selections[runtime] = id.isEmpty ? nil : id
        defaults.set(selections, forKey: selectionKey)
    }

    func selected(for runtime: String) -> RunnerOption? {
        let candidates = runners(for: runtime)
        if let id = selections[runtime] {
            return candidates.first { $0.id == id }
        }
        return candidates.first
    }

    func unavailableRuntime(for identifier: String?) -> String? {
        guard let identifier, selected(for: identifier) == nil else { return nil }
        return ExerciseRuntime.title(for: identifier)
    }

    func unavailableRuntimes(for course: Course) -> [String] {
        course.runtimes.compactMap { unavailableRuntime(for: $0.id) }
    }

    func runner(for exercise: Exercise, in course: Course) -> (any CodeRunner)? {
        guard let runtime = course.runtime(for: exercise) else { return nil }
        let fileExtension = course.version >= 4 ? runtime.fileExtension ?? "" : nil
        return selected(for: runtime.id)?.makeRunner(fileExtension: fileExtension)
    }

    func save(_ runner: CustomRunner) throws {
        let duplicates = customRunners.filter { $0.id != runner.id && $0.runtime == runner.runtime }
        let duplicate = duplicates.contains { existing in
            switch (runner, existing) {
            case (.local(let new), .local(let old)):
                new.executable.path == old.executable.path && new.launch == old.launch
            case (.external(let new), .external(let old)): new.endpoint == old.endpoint
            default: false
            }
        }
        guard !duplicate else { throw CourseIssue("Раннер с такими настройками уже добавлен для этой среды.") }
        var updated = customRunners
        if let index = updated.firstIndex(where: { $0.id == runner.id }) {
            let previous = updated[index]
            updated[index] = runner
            try persist(updated)
            if previous.runtime != runner.runtime, selections[previous.runtime] == runner.id {
                select("", for: previous.runtime)
                select(runner.id, for: runner.runtime)
            }
        } else {
            updated.append(runner)
            try persist(updated)
            if case .local = runner { select(runner.id, for: runner.runtime) }
        }
    }

    func remove(_ runner: CustomRunner) throws {
        try persist(customRunners.filter { $0.id != runner.id })
        if selections[runner.runtime] == runner.id {
            select("", for: runner.runtime)
        }
    }

    private func persist(_ runners: [CustomRunner]) throws {
        let local = try JSONEncoder().encode(runners.compactMap { if case .local(let item) = $0 { item } else { nil } })
        let external = try JSONEncoder().encode(runners.compactMap { if case .external(let item) = $0 { item } else { nil } })
        defaults.set(local, forKey: localKey)
        defaults.set(external, forKey: externalKey)
        customRunners = runners
    }
}

struct ToolchainSettingsView: View {
    @ObservedObject var settings: ToolchainSettings
    @State private var editor: EditorItem?
    @State private var issue: String?
    @State private var checkingRuntime: String?
    @State private var diagnostics: [String: (runner: RunnerOption, result: RunnerDiagnostic)] = [:]
    @State private var diagnosticTask: Task<Void, Never>?

    private struct EditorItem: Identifiable {
        let id = UUID()
        let runner: CustomRunner?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                Text("Среды выполнения")
                    .font(.system(size: 26, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                LoomButton(title: "Добавить раннер", icon: "plus") {
                    editor = EditorItem(runner: nil)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let issue = settings.issue {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.redInk)
                    }
                    ForEach(settings.runtimes, id: \.self) { runtime in
                        runtimeCard(runtime)
                    }

                    LoomButton(title: "Обновить список тулчейнов", icon: "arrow.clockwise", style: .outline) {
                        Task { await settings.refresh() }
                    }
                    .disabled(settings.loading)
                }
                .padding(.bottom, 2)
            }
        }
        .padding(22)
        .frame(width: 650, height: 465)
        .foregroundStyle(Theme.ink)
        .background(Theme.paper)
        .preferredColorScheme(.light)
        .sheet(item: $editor) { item in
            RunnerEditor(existing: item.runner) { try settings.save($0) }
        }
        .alert("Не удалось удалить раннер", isPresented: Binding(
            get: { issue != nil },
            set: { if !$0 { issue = nil } }
        )) {
            Button("Закрыть", role: .cancel) {}
        } message: {
            Text(issue ?? "")
        }
        .task {
            if settings.options.isEmpty {
                await settings.refresh()
            }
        }
        .onDisappear {
            diagnosticTask?.cancel()
            diagnosticTask = nil
            checkingRuntime = nil
        }
    }

    private func runtimeCard(_ runtime: String) -> some View {
        let options = settings.runners(for: runtime)
        let preferred = settings.selections[runtime] ?? ""
        let custom = settings.customRunners.filter { $0.runtime == runtime }
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ExerciseRuntime.title(for: runtime))
                        .font(.system(size: 14, weight: .semibold))
                    Text(runtime)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.subtle)
                }
                Spacer()
                if options.isEmpty {
                    Text(settings.loading ? "Поиск тулчейнов…" : "Нет доступных раннеров")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.subtle)
                } else {
                    Picker("Раннер для \(runtime)", selection: Binding(
                        get: { preferred }, set: { settings.select($0, for: runtime) }
                    )) {
                        Text("Автоматически").tag("")
                        if !preferred.isEmpty, !options.contains(where: { $0.id == preferred }) {
                            Text("Ранее выбранный недоступен").tag(preferred)
                        }
                        ForEach(options) { option in
                            Text(option.title).tag(option.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 235)
                }
            }

            if let selected = settings.selected(for: runtime) {
                Text(selected.detail.map { "\(selected.title) · \($0)" } ?? selected.title)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.subtle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    LoomButton(title: checkingRuntime == runtime ? "Проверяем…" : "Проверить среду",
                               icon: "stethoscope", style: .outline) {
                        diagnose(selected, runtime: runtime)
                    }
                    .accessibilityLabel("Проверить среду \(ExerciseRuntime.title(for: runtime))")
                    .disabled(checkingRuntime != nil)
                    if checkingRuntime == runtime {
                        ProgressView().controlSize(.small).accessibilityLabel("Проверяем среду")
                    }
                }
                if let diagnostic = diagnostics[runtime], diagnostic.runner == selected {
                    diagnosticStatus(diagnostic.result)
                }
            }

            ForEach(custom) { runner in
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(runner.name)
                            .font(.system(size: 12, weight: .medium))
                        Text(runner.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.subtle)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Menu {
                        Button("Изменить") { editor = EditorItem(runner: runner) }
                        Button("Удалить", role: .destructive) {
                            do { try settings.remove(runner) }
                            catch { issue = error.localizedDescription }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 15))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel("Действия для раннера \(runner.name)")
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: 12)
    }

    private func diagnose(_ runner: RunnerOption, runtime: String) {
        guard checkingRuntime == nil else { return }
        checkingRuntime = runtime
        diagnostics[runtime] = nil
        diagnosticTask = Task {
            let result = await runner.diagnose(runtime: runtime)
            guard !Task.isCancelled else { return }
            diagnostics[runtime] = (runner, result)
            checkingRuntime = nil
            diagnosticTask = nil
        }
    }

    private func diagnosticStatus(_ result: RunnerDiagnostic) -> some View {
        let status: (String, String, Color) = switch result {
        case .ready: ("Среда работает. Пробный код выполнился.", "checkmark.circle.fill", Theme.greenInk)
        case .partial(let message): (message, "info.circle", Theme.subtle)
        case .failed(let message): ("Проверка среды не прошла. \(message)", "exclamationmark.triangle.fill", Theme.redInk)
        }
        return Label(status.0, systemImage: status.1)
            .font(.system(size: 12))
            .foregroundStyle(status.2)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

private struct RunnerEditor: View {
    private enum Connection: String, CaseIterable {
        case local = "Локальный файл"
        case external = "HTTP-адрес"
    }

    @Environment(\.dismiss) private var dismiss
    let existing: CustomRunner?
    let save: (CustomRunner) throws -> Void
    @State private var name: String
    @State private var runtime: String
    @State private var connection: Connection
    @State private var address = ""
    @State private var executable: LocalExecutable?
    @State private var mode: LocalToolLaunch.Mode = .interpreter
    @State private var arguments: String?
    @State private var showLaunchOptions = false
    @State private var choosingExecutable = false
    @State private var issue: String?

    init(existing: CustomRunner?, save: @escaping (CustomRunner) throws -> Void) {
        self.existing = existing
        self.save = save
        _name = State(initialValue: existing?.name ?? "")
        _runtime = State(initialValue: existing?.runtime ?? "")
        switch existing {
        case .external(let runner):
            _connection = State(initialValue: .external)
            _address = State(initialValue: runner.endpoint.absoluteString)
        case .local(let runner):
            _connection = State(initialValue: .local)
            _executable = State(initialValue: runner.executable)
            _mode = State(initialValue: runner.launch.mode)
            _arguments = State(initialValue: runner.launch.arguments.joined(separator: "\n"))
        case nil:
            _connection = State(initialValue: .local)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(existing == nil ? "Новый раннер" : "Изменить раннер")
                .font(.system(size: 24, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            if existing == nil {
                Picker("Подключение", selection: $connection) {
                    ForEach(Connection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            switch connection {
            case .local: executablePicker
            case .external: field("Адрес проверки", placeholder: "http://127.0.0.1:8080/check", value: $address)
            }
            field("Название", placeholder: "Мой раннер", value: $name)
            field("Идентификатор среды", placeholder: "Например, python или zig", value: $runtime)
            if connection == .local { launchFields }
            Text(connection == .local
                 ? "Укажите идентификатор среды из JSON курса. Studyloom запускает выбранный файл при проверке кода."
                 : "Укажите идентификатор среды из JSON курса. При проверке Studyloom отправит код и тестовый ввод на этот адрес.")
            .font(.system(size: 12))
            .foregroundStyle(Theme.subtle)
            .fixedSize(horizontal: false, vertical: true)
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.redInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                LoomButton(title: "Отмена", icon: nil, style: .outline) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                LoomButton(title: existing == nil ? "Добавить" : "Сохранить", icon: "checkmark") {
                    do {
                        try save(makeRunner())
                        dismiss()
                    } catch {
                        issue = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(23)
        .frame(width: 480)
        .foregroundStyle(Theme.ink)
        .background(Theme.paper)
        .fileImporter(isPresented: $choosingExecutable, allowedContentTypes: [.data, .unixExecutable]) { result in
            do {
                let selected = try LocalExecutable(url: result.get())
                executable = selected
                if existing == nil { suggestSettings(for: selected) }
                issue = nil
            } catch {
                issue = error.localizedDescription
            }
        }
    }

    private var executablePicker: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Исполняемый файл")
                    .font(.system(size: 12, weight: .semibold))
                Text(executable?.path ?? "Файл ещё не выбран")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.subtle)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            LoomButton(title: "Выбрать файл", icon: "folder", style: .outline) { choosingExecutable = true }
        }
    }

    private var launchFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Режим", selection: $mode) {
                ForEach(LocalToolLaunch.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            DisclosureGroup("Параметры запуска", isExpanded: $showLaunchOptions) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Аргументы запуска")
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                    TextEditor(text: Binding(get: { arguments ?? suggestedArguments }, set: { arguments = $0 }))
                        .font(.system(size: 12, design: .monospaced))
                        .frame(height: 71)
                        .accessibilityLabel("Аргументы, по одному на строку")
                    Text(mode == .compiler
                         ? "По одному аргументу на строку. {source} — исходник, {output} — программа, {sdk} — SDK macOS."
                         : "По одному аргументу на строку. {source} — файл с кодом.")
                    .foregroundStyle(Theme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 6)
            }
            .font(.system(size: 12))
        }
    }

    private var executableName: String {
        executable.map { URL(filePath: $0.path).lastPathComponent } ?? ""
    }

    private var suggestedArguments: String {
        let driverFlag = mode == .compiler && executableName == "clang++" ? ["--driver-mode=g++"] : []
        return (driverFlag + mode.defaultArguments).joined(separator: "\n")
    }

    private func suggestSettings(for executable: LocalExecutable) {
        let filename = URL(filePath: executable.path).lastPathComponent
        if name.isEmpty { name = filename }
        guard let preset = Self.preset(for: filename) else { return }
        if runtime.isEmpty { runtime = preset.runtime }
        mode = preset.mode
    }

    private static func preset(for filename: String) -> (runtime: String, suffix: String, mode: LocalToolLaunch.Mode)? {
        switch filename {
        case let name where name.hasPrefix("python3"): ("python", "py", .interpreter)
        case "java": ("java", "java", .interpreter)
        case "clang++", "g++": ("cpp", "cpp", .compiler)
        case "clang", "gcc": ("c", "c", .compiler)
        case "rustc": ("rust", "rs", .compiler)
        default: nil
        }
    }

    private func makeRunner() throws -> CustomRunner {
        switch connection {
        case .external:
            let id: UUID
            if case .external(let runner) = existing { id = runner.id } else { id = UUID() }
            return .external(try ExternalRunner(id: id, name: name, runtime: runtime, address: address))
        case .local:
            guard let executable else { throw CourseIssue("Выберите исполняемый файл раннера.") }
            let previous: LocalRunner?
            if case .local(let runner) = existing { previous = runner } else { previous = nil }
            let legacyExtension = previous?.launch.fileExtension ?? Self.preset(for: executableName)?.suffix ?? ""
            let launch = LocalToolLaunch(mode: mode, fileExtension: legacyExtension,
                                         arguments: (arguments ?? suggestedArguments).split(whereSeparator: \.isNewline).map(String.init))
            return .local(try LocalRunner(id: previous?.id ?? UUID(), name: name, runtime: runtime,
                                          executable: executable, launch: launch))
        }
    }

    private func field(_ label: String, placeholder: String, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
            TextField(label, text: value, prompt: Text(placeholder))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
        }
    }
}
