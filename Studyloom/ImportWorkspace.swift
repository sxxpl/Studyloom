import SwiftUI
import UniformTypeIdentifiers

struct ImportFailure {
    let issue: CourseIssue
    let filename: String?

    init(issue: CourseIssue, filename: String? = nil) {
        self.issue = issue
        self.filename = filename
    }

    init(_ error: Error, filename: String) {
        self.init(issue: (error as? CourseIssue) ?? CourseIssue(error.localizedDescription), filename: filename)
    }
}

struct ImportWorkspace: View {
    @EnvironmentObject private var toolchains: ToolchainSettings
    let draft: Library.ImportDraft?
    let failure: ImportFailure?
    let chooseFile: () -> Void
    let openExample: () -> Void
    let confirmImport: () -> Void
    let cancelPreview: () -> Void

    @State private var exporting = false
    @State private var exportIssue: String?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let draft {
                        heading(draft.isUpdate ? "Обновление курса" : "Предпросмотр курса",
                                subtitle: draft.filename, icon: "doc.text")
                        if let failure { errorPanel(failure) }
                        courseSummary(draft.course, isUpdate: draft.isUpdate)
                        let missingRuntimes = toolchains.unavailableRuntimes(for: draft.course)
                        if !missingRuntimes.isEmpty {
                            RuntimeWarning(runtimes: missingRuntimes)
                        }
                        if let previous = draft.previousCourse {
                            updateSummary(from: previous, to: draft.course)
                        }
                        program(draft.course)
                    } else {
                        heading("Импорт курса", subtitle: "Добавьте курс, который вы написали или подготовили с ИИ.")
                        if let failure { errorPanel(failure) }
                        chooseCard
                        exampleCard
                    }
                }
                .padding(32)
                .frame(maxWidth: 920)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .id(draft?.filename)
            if let draft { previewActions(isUpdate: draft.isUpdate) }
        }
        .fileExporter(
            isPresented: $exporting,
            document: bundledExample,
            contentType: .json,
            defaultFilename: Course.importExampleResource
        ) { result in
            if case let .failure(error) = result { exportIssue = error.localizedDescription }
        }
        .alert("Не удалось сохранить пример", isPresented: Binding(
            get: { exportIssue != nil },
            set: { if !$0 { exportIssue = nil } }
        )) {
            Button("Понятно") { exportIssue = nil }
        } message: {
            Text(exportIssue ?? "")
        }
    }

    private func heading(_ title: String, subtitle: String, icon: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 38, weight: .bold))
                .tracking(-1.8)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .accessibilityHidden(true)
                }
                Text(subtitle)
                    .textSelection(.enabled)
            }
            .font(.system(size: 14))
            .foregroundStyle(Theme.subtle)
        }
    }

    private var chooseCard: some View {
        VStack(alignment: .leading, spacing: 15) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 24))
                .frame(width: 52, height: 52)
                .foregroundStyle(Theme.violet)
                .background(Theme.lilac, in: .rect(cornerRadius: 12))
                .accessibilityHidden(true)
            Text("Файл курса")
                .font(.system(size: 24, weight: .bold))
                .tracking(-0.7)
                .accessibilityAddTraits(.isHeader)
            Text("Выберите JSON до 1 МБ или папку с course.json и локальными изображениями.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.subtle)
            LoomButton(title: "Выбрать файл или папку", icon: "arrow.right", action: chooseFile)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .panel()
    }

    private var exampleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Пример курса по SwiftUI", systemImage: "swift")
                .font(.system(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)

            Text("Профиль, настройки и список привычек. Откройте программу или сохраните JSON как образец для ИИ.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.subtle)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                LoomButton(title: "Открыть пример", icon: "arrow.right", action: openExample)
                LoomButton(title: "Сохранить JSON", icon: "square.and.arrow.down", style: .outline) {
                    exporting = true
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(Theme.lilac.opacity(0.60), in: .rect(cornerRadius: 17))
    }

    private func updateSummary(from previous: Course, to course: Course) -> some View {
        let previousIDs = Set(previous.lessons.map(\.id))
        let incomingIDs = Set(course.lessons.map(\.id))
        let added = incomingIDs.subtracting(previousIDs).count
        let removed = previousIDs.subtracting(incomingIDs).count

        return VStack(alignment: .leading, spacing: 7) {
            Label("Прогресс сохранится у частей и заданий с прежними ID", systemImage: "checkmark.circle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.greenInk)
            if added > 0 || removed > 0 {
                HStack(spacing: 16) {
                    if added > 0 { Text("Новых уроков: \(added)") }
                    if removed > 0 { Text("Убрано уроков: \(removed)") }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.subtle)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: 12)
    }

    private func courseSummary(_ course: Course, isUpdate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 10) {
                Text(course.category)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.lilac)
                Spacer()
                if failure == nil {
                    Label(isUpdate ? "Готов к обновлению" : "Готов к импорту", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.green)
                }
            }

            Text(course.title)
                .font(.system(size: 31, weight: .bold))
                .tracking(-0.9)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text(course.summary)
                .font(.system(size: 14))
                .foregroundStyle(Theme.lilac)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 24) {
                statistic(course.sections.count, "Разделов")
                statistic(course.lessons.count, "Уроков")
                statistic(course.lessons.reduce(0) { $0 + $1.parts.count }, "Частей")
                statistic(course.duration, "Минут")
            }
            .padding(.top, 5)
        }
        .padding(24)
        .background {
            LinearGradient(colors: [Theme.night, Color(rgb: 0x432955)], startPoint: .leading, endPoint: .trailing)
        }
        .clipShape(.rect(cornerRadius: 17))
    }

    private func statistic(_ count: Int, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(count)")
                .font(.system(size: 20, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.lilac)
        }
        .accessibilityElement(children: .combine)
    }

    private func program(_ course: Course) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            Text("Программа")
                .font(.system(size: 24, weight: .bold))
                .tracking(-0.65)
                .accessibilityAddTraits(.isHeader)
            ForEach(course.sections) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Label(section.title, systemImage: "folder")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.violet)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 3)
                    ForEach(section.lessons) { lesson in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(lesson.parts) { part in
                                    Text(part.title)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.subtle)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 5)
                        } label: {
                            HStack(spacing: 8) {
                                Text(lesson.title)
                                    .font(.system(size: 13, weight: .medium))
                                Spacer(minLength: 6)
                                Text("Части: \(lesson.parts.count) · \(lesson.minutes) мин")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.subtle)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panel(radius: 13)
            }
        }
    }

    private func errorPanel(_ failure: ImportFailure) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Курс не добавлен", systemImage: "exclamationmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if let filename = failure.filename {
                Text(filename).font(.system(size: 12, weight: .medium))
            }
            if let location = failure.issue.location {
                Text(location)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
            }
            Text(failure.issue.message)
                .font(.system(size: 13))
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .foregroundStyle(Theme.redInk)
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.peach, in: .rect(cornerRadius: 12))
    }

    private func previewActions(isUpdate: Bool) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 8) {
                LoomButton(title: "Другой файл", icon: "doc", style: .outline, action: chooseFile)
                Spacer()
                LoomButton(title: "Отмена", icon: nil, style: .outline, action: cancelPreview)
                LoomButton(title: isUpdate ? "Обновить курс" : "Добавить курс",
                           icon: isUpdate ? "arrow.clockwise" : "plus", action: confirmImport)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 13)
            .frame(maxWidth: 920)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.paper)
    }

    private var bundledExample: ExampleDocument? {
        guard let url = Bundle.main.url(forResource: Course.importExampleResource, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return ExampleDocument(data: data)
    }

    private struct ExampleDocument: FileDocument {
        static let readableContentTypes: [UTType] = [.json]
        let data: Data

        init(data: Data) { self.data = data }

        init(configuration: ReadConfiguration) throws {
            guard let data = configuration.file.regularFileContents else {
                throw CocoaError(.fileReadCorruptFile)
            }
            self.data = data
        }

        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: data)
        }
    }
}
