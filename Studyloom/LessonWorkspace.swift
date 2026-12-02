import SwiftUI

struct LessonWorkspace: View {
    @ObservedObject var library: Library
    let course: Course
    let lesson: Lesson
    let part: LessonPart
    let openPart: (LessonPart) -> Void
    let openLesson: (Lesson, String?) -> Void
    let openProgram: () -> Void

    @State private var showingContents = false

    private var partIndex: Int { lesson.parts.firstIndex { $0.id == part.id } ?? 0 }
    private var finishedCount: Int { lesson.parts.filter(isComplete).count }
    private var completed: Bool { finishedCount == lesson.parts.count }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    partContent
                }
                .padding(.horizontal, 32)
                .padding(.top, 28)
                .padding(.bottom, 32)
                .frame(maxWidth: 800)
                .frame(maxWidth: .infinity)
            }
            pageNavigation
        }
        .background(Theme.paper)
        .environment(\.openURL, OpenURLAction { url in
            guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
                return .discarded
            }
            return .systemAction
        })
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 9) {
                        if let section = course.section(containing: lesson) {
                            Text(section.title)
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.violet)
                            Text("·").accessibilityHidden(true)
                        }
                        Label("\(lesson.minutes) мин", systemImage: "clock")
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.subtle)

                    Text(lesson.title)
                        .font(.system(size: 34, weight: .bold))
                        .tracking(-1.2)
                        .accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if lesson.parts.count > 1 {
                    LoomButton(title: "Содержание", icon: "list.bullet", style: .outline) {
                        showingContents.toggle()
                    }
                    .popover(isPresented: $showingContents, arrowEdge: .bottom) {
                        contents
                    }
                }
            }

            Rectangle().fill(Theme.line).frame(height: 1)
                .accessibilityHidden(true)

            HStack(alignment: .top, spacing: 11) {
                partBadge(part, number: partIndex + 1, size: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Часть \(partIndex + 1) из \(lesson.parts.count)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.violet)
                    Text(part.title)
                        .font(.system(size: 24, weight: .bold))
                        .tracking(-0.55)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Содержание урока")
                .font(.system(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(lesson.parts.enumerated()), id: \.element.id) { index, item in
                        let selected = item.id == part.id
                        Button {
                            showingContents = false
                            if !selected { openPart(item) }
                        } label: {
                            HStack(spacing: 8) {
                                partBadge(item, number: index + 1, size: 22)
                                Text(item.title)
                                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                if selected {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(Theme.violet)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(6)
                            .background(selected ? Theme.lilac.opacity(0.55) : .clear, in: .rect(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .modifier(PressFeedback())
                        .accessibilityValue(isComplete(item) ? "Пройдена" : "Не пройдена")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .frame(height: min(CGFloat(lesson.parts.count) * 42, 330))
        }
        .padding(14)
        .frame(width: 328)
        .foregroundStyle(Theme.ink)
        .background(Theme.paper)
    }

    private var partContent: some View {
        VStack(alignment: .leading, spacing: 17) {
            ForEach(Array(part.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .theory(let content):
                    theoryBlock(content)
                case .image(let image):
                    CourseImageView(image: image, assetFolder: library.assetsFolder(for: course))
                case .exercise(let exercise):
                    exerciseBlock(exercise, in: part)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var pageNavigation: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 12) {
                previousButton
                Spacer(minLength: 0)
                partStatus
                primaryButton
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 13)
            .frame(maxWidth: 800)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.paper)
    }

    @ViewBuilder private var previousButton: some View {
        if partIndex > 0 {
            LoomButton(title: "Предыдущая часть", icon: "arrow.left", style: .outline) {
                openPart(lesson.parts[partIndex - 1])
            }
        } else if let previous = course.adjacentLesson(to: lesson, offset: -1) {
            LoomButton(title: "Предыдущий урок", icon: "arrow.left", style: .outline) {
                openLesson(previous, previous.parts.last?.id)
            }
        }
    }

    @ViewBuilder private var partStatus: some View {
        if completed || isComplete(part) {
            Label(completed ? "Урок пройден" : "Часть пройдена", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.greenInk)
        } else if !library.canFinish(part, in: lesson, of: course) {
            Text("Выполните задания этой части")
                .font(.system(size: 12))
                .foregroundStyle(Theme.subtle)
        }
    }

    @ViewBuilder private var primaryButton: some View {
        if !isComplete(part) {
            LoomButton(title: "Завершить часть", icon: "checkmark") {
                library.finish(part, in: lesson, of: course)
                if let next = library.resumePart(in: lesson, of: course) {
                    openPart(next)
                }
            }
            .disabled(!library.canFinish(part, in: lesson, of: course))
        } else if lesson.parts.indices.contains(partIndex + 1) {
            LoomButton(title: "Следующая часть", icon: "arrow.right") {
                openPart(lesson.parts[partIndex + 1])
            }
        } else if let pending = lesson.parts.first(where: { !isComplete($0) }) {
            LoomButton(title: "К незавершённой части", icon: "arrow.right") {
                openPart(pending)
            }
        } else if let next = course.adjacentLesson(to: lesson, offset: 1) {
            let newSection = course.section(containing: next)?.id != course.section(containing: lesson)?.id
            LoomButton(title: newSection ? "Следующий раздел" : "Следующий урок", icon: "arrow.right") {
                openLesson(next, library.resumePart(in: next, of: course)?.id)
            }
        } else {
            LoomButton(title: "К программе", icon: "arrow.right", action: openProgram)
        }
    }

    private func partBadge(_ part: LessonPart, number: Int, size: CGFloat) -> some View {
        let finished = isComplete(part)
        return Group {
            if finished {
                Image(systemName: "checkmark")
            } else {
                Text("\(number)").monospacedDigit()
            }
        }
        .font(.system(size: size * 0.40, weight: .semibold))
        .foregroundStyle(finished ? Theme.greenInk : Theme.violet)
        .frame(width: size, height: size)
        .background(finished ? Theme.green : Theme.lilac, in: .rect(cornerRadius: 7))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func theoryBlock(_ block: TheoryBlock) -> some View {
        switch block.kind {
        case .text:
            VStack(alignment: .leading, spacing: 7) {
                if let title = block.title {
                    Text(title)
                        .font(.system(size: 19, weight: .semibold))
                        .tracking(-0.35)
                        .accessibilityAddTraits(.isHeader)
                }
                InlineMarkdown(block.body)
            }
        case .code:
            VStack(alignment: .leading, spacing: 8) {
                if let title = block.title {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                }
                CodeSample(source: block.body)
            }
        case .note:
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "lightbulb")
                    .foregroundStyle(Theme.violet)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    if let title = block.title {
                        Text(title).font(.system(size: 13, weight: .semibold))
                    }
                    InlineMarkdown(block.body)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(13)
            .background(Theme.lilac.opacity(0.70), in: .rect(cornerRadius: 11))
        }
    }

    private func exerciseBlock(_ exercise: Exercise, in part: LessonPart) -> some View {
        let solved = library.isSolved(exercise, in: lesson, of: course)
        let runtime = course.runtime(for: exercise)
        let label = runtime?.title ?? (exercise.kind == .choice ? "Выбор ответа" : "Код")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Label("Практика · \(label)", systemImage: exercise.kind.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.violet)
                Spacer()
                if solved {
                    Label("Решено", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.greenInk)
                }
            }

            Text(exercise.title)
                .font(.system(size: 19, weight: .bold))
                .tracking(-0.4)
                .accessibilityAddTraits(.isHeader)
            InlineMarkdown(exercise.prompt)

            switch exercise.kind {
            case .choice:
                ChoiceExercise(exercise: exercise, solved: solved) {
                    library.visit(part, in: lesson, of: course)
                    library.solve(exercise, in: lesson, of: course)
                }
            case .code:
                if let runtime {
                    CodeExercise(
                        exercise: exercise,
                        runtime: runtime,
                        course: course,
                        code: Binding(
                            get: { library.draft(for: exercise, in: lesson, of: course) },
                            set: {
                                library.visit(part, in: lesson, of: course)
                                library.saveDraft($0, for: exercise, in: lesson, of: course)
                            }
                        ),
                        onSolve: { library.solve(exercise, in: lesson, of: course) }
                    )
                }
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: 13, color: Theme.sidebar.opacity(0.65))
    }

    private func isComplete(_ part: LessonPart) -> Bool {
        library.isComplete(part, in: lesson, of: course)
    }
}

private struct InlineMarkdown: View {
    let source: String

    init(_ source: String) { self.source = source }

    var body: some View {
        Text(Self.formatted(source))
        .font(.system(size: 14))
        .lineSpacing(4)
        .foregroundStyle(Theme.ink)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }

    static func formatted(_ source: String) -> AttributedString {
        (try? AttributedString(
            markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(source)
    }
}

private struct CodeSample: View {
    let source: String

    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(source.components(separatedBy: "\n").enumerated()), id: \.offset) { index, line in
                    HStack(alignment: .top, spacing: 13) {
                        Text("\(index + 1)")
                            .foregroundStyle(Color(rgb: 0xAE9EBD))
                            .frame(width: 19, alignment: .trailing)
                            .accessibilityHidden(true)
                        Text(Self.highlight(line))
                            .foregroundStyle(Color(rgb: 0xF2E8FA))
                            .fixedSize(horizontal: true, vertical: false)
                            .textSelection(.enabled)
                    }
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .padding(.vertical, 13)
            .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.night, in: .rect(cornerRadius: 10))
    }

    private static let syntax = #/\/\/.*|"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|@\w+|\b(?:const|let|function|return|if|else|true|false|import|struct|private|var|some|func)\b|\b\d+\b/#

    private static func highlight(_ line: String) -> AttributedString {
        var styled = AttributedString(line)
        for match in line.matches(of: syntax) {
            guard let range = Range(match.range, in: styled) else { continue }
            let token = line[match.range]
            switch token.first {
            case "/": styled[range].foregroundColor = Color(rgb: 0xAE9EBD)
            case "\"", "'": styled[range].foregroundColor = Color(rgb: 0xFAC9A9)
            default: styled[range].foregroundColor = Color(rgb: 0xD6B8FB)
            }
        }
        return styled
    }
}

private struct ChoiceExercise: View {
    let exercise: Exercise
    let solved: Bool
    let onSolve: () -> Void
    @State private var selection: Int?
    @State private var checked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array((exercise.options ?? []).enumerated()), id: \.offset) { index, option in
                optionButton(index, option)
            }

            if solved {
                FeedbackBanner(
                    title: "Верно", message: exercise.explanation ?? "",
                    icon: "checkmark.circle.fill", tint: Theme.greenInk, fill: Theme.green, usesMarkdown: true
                )
                .padding(.top, 4)
            } else if checked {
                FeedbackBanner(
                    title: "Попробуйте ещё раз", message: "Ещё раз сверьтесь с теорией и выберите ответ.",
                    icon: "arrow.counterclockwise", tint: Theme.redInk, fill: Theme.peach
                )
                .padding(.top, 4)
            }

            if !solved {
                LoomButton(title: "Проверить ответ", icon: "checkmark") {
                    checked = true
                    if selection == exercise.answer { onSolve() }
                }
                .disabled(selection == nil)
                .padding(.top, 4)
            }
        }
        .padding(.top, 3)
    }

    private func optionButton(_ index: Int, _ option: String) -> some View {
        let isRight = solved && exercise.answer == index
        let isSelected = !solved && selection == index
        return Button {
            selection = index
            checked = false
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: isRight ? "checkmark.circle.fill" : isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(isRight ? Theme.greenInk : isSelected ? Theme.violet : Theme.subtle)
                    .accessibilityHidden(true)
                Text(InlineMarkdown.formatted(option))
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10)
            .panel(radius: 8, color: isRight ? Theme.green : isSelected ? Theme.lilac : Theme.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isRight || isSelected ? .isSelected : [])
        .disabled(solved)
    }
}

private struct CodeExercise: View {
    private enum Operation: Equatable {
        case check
        case run(input: String)
    }

    private enum Feedback {
        case check(CodeCheckResult)
        case run(input: String, result: CodeRunResult)
    }

    @EnvironmentObject private var toolchains: ToolchainSettings
    let exercise: Exercise
    let runtime: CourseRuntime
    let course: Course
    @Binding var code: String
    let onSolve: () -> Void
    @State private var result: Feedback?
    @State private var activeOperation: Operation?
    @State private var runTask: Task<Void, Never>?
    @State private var customInput = ""
    @State private var showCustomInput = false
    @State private var showHint = false

    private var missingRuntime: String? { toolchains.unavailableRuntime(for: runtime.id) }
    private var canRun: Bool {
        activeOperation == nil && missingRuntime == nil && !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var inputTooLarge: Bool { customInput.utf8.count > 4_096 }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(spacing: 0) {
                HStack {
                    Label(runtime.title, systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    Spacer()
                    if let selected = toolchains.selected(for: runtime.id),
                       case .custom(let runner) = selected.provider {
                        Text(runner.name)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .help(runner.detail)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .foregroundStyle(Color(rgb: 0xDDCBEC))
                .background(.white.opacity(0.04))

                Rectangle().fill(.white.opacity(0.10)).frame(height: 1)

                TextEditor(text: $code)
                    .font(.system(size: 13, design: .monospaced))
                    .autocorrectionDisabled(true)
                    .foregroundStyle(Color(rgb: 0xF8F1FA))
                    .tint(Theme.orange)
                    .scrollContentBackground(.hidden)
                    .environment(\.colorScheme, .dark)
                    .padding(6)
                    .frame(height: 181)
                    .accessibilityLabel("Редактор кода")
                    .onChange(of: code) { _, _ in result = nil }
            }
            .background(Theme.night)
            .clipShape(.rect(cornerRadius: 10))

            HStack(spacing: 11) {
                LoomButton(title: activeOperation == .check ? "Проверяем…" : "Проверить код", icon: "checkmark") {
                    start(.check)
                }
                .disabled(!canRun)

                LoomButton(title: "Свой ввод", icon: "terminal", style: .outline) { showCustomInput.toggle() }
                    .accessibilityValue(showCustomInput ? "Развёрнуто" : "Свёрнуто")

                if let hint = exercise.hint, !hint.isEmpty {
                    Button(showHint ? "Скрыть подсказку" : "Подсказка") { showHint.toggle() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.violet)
                        .modifier(PressFeedback())
                }
            }

            if let missingRuntime {
                RuntimeWarning(runtimes: [missingRuntime])
            }

            if showCustomInput { customInputPanel }

            if showHint, let hint = exercise.hint {
                FeedbackBanner(title: "Подсказка", message: hint, icon: "lightbulb",
                               tint: Theme.violet, fill: Theme.lilac)
            }

            if let result { feedback(result) }
        }
        .padding(.top, 3)
        .onDisappear {
            runTask?.cancel()
            runTask = nil
            activeOperation = nil
        }
    }

    private var customInputPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Ввод для программы")
                .font(.system(size: 12, weight: .semibold))
            TextEditor(text: $customInput)
                .font(.system(size: 12, design: .monospaced))
                .autocorrectionDisabled(true)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 74)
                .panel(radius: 7, color: Theme.card)
                .accessibilityLabel("Ввод для программы")
                .onChange(of: customInput) { _, _ in
                    if case .run? = result { result = nil }
                }
            if inputTooLarge {
                Text("Сократите ввод до 4 КБ.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.redInk)
            }
            LoomButton(title: activeOperation != nil && activeOperation != .check ? "Запускаем…" : "Запустить",
                       icon: "play.fill", style: .outline) { start(.run(input: customInput)) }
                .disabled(!canRun || inputTooLarge)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: 9)
    }

    private func start(_ operation: Operation) {
        guard canRun, let runner = toolchains.runner(for: exercise, in: course) else { return }
        let source = code
        activeOperation = operation
        result = nil
        runTask = Task {
            let reply: Feedback
            switch operation {
            case .check:
                reply = .check(await runner.check(source, tests: exercise.tests ?? []))
            case .run(let input):
                reply = .run(input: input, result: await runner.run(source, input: input))
            }
            guard !Task.isCancelled else { return }
            activeOperation = nil
            runTask = nil
            guard code == source else { return }
            if case .run(let input, _) = reply, input != customInput { return }
            result = reply
            if case .check(.passed) = reply { onSolve() }
        }
    }

    @ViewBuilder private func feedback(_ result: Feedback) -> some View {
        switch result {
        case .check(let check):
            checkFeedback(check)
        case .run(let input, let run):
            switch run {
            case .success(let output):
                VStack(alignment: .leading, spacing: 8) {
                    Label("Пробный запуск", systemImage: "terminal")
                        .font(.system(size: 12, weight: .semibold))
                    outputBlock("Ввод", input, empty: "Без ввода")
                    outputBlock("Вывод", output)
                }
                .foregroundStyle(Theme.ink)
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.lilac.opacity(0.55), in: .rect(cornerRadius: 8))
            case .failure(let failure):
                checkFeedback(failure.checkResult)
            }
        }
    }

    @ViewBuilder private func checkFeedback(_ result: CodeCheckResult) -> some View {
        switch result {
        case .passed(let count):
            FeedbackBanner(
                title: "Код прошёл проверку", message: "Успешных проверок: \(count).",
                icon: "checkmark.circle.fill", tint: Theme.greenInk, fill: Theme.green
            )
        case .mismatch(let test, let input, let expected, let actual):
            VStack(alignment: .leading, spacing: 8) {
                Label("Тест \(test) из \(exercise.tests?.count ?? test) · результат отличается", systemImage: "exclamationmark.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                outputBlock("Ввод", input, empty: "Без ввода")
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 8) {
                        outputBlock("Ожидалось", expected).frame(minWidth: 150)
                        outputBlock("Получилось", actual).frame(minWidth: 150)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        outputBlock("Ожидалось", expected)
                        outputBlock("Получилось", actual)
                    }
                }
            }
            .foregroundStyle(Theme.redInk)
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.peach, in: .rect(cornerRadius: 8))
        case .compileError(let message):
            FeedbackBanner(title: "Ошибка компиляции", message: message, icon: "exclamationmark.triangle",
                           tint: Theme.redInk, fill: Theme.peach)
        case .error(let message):
            FeedbackBanner(
                title: "Ошибка выполнения", message: message,
                icon: "exclamationmark.circle", tint: Theme.redInk, fill: Theme.peach
            )
        }
    }

    private func outputBlock(_ label: String, _ value: String, empty: String = "Пустой вывод") -> some View {
        let content = Text(verbatim: value.isEmpty ? empty : value)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(value.isEmpty ? Theme.subtle : Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        return VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11, weight: .medium))
            if value.count > 320 || value.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count > 5 {
                ScrollView { content.frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 108)
            } else {
                content
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 6))
    }
}

private struct FeedbackBanner: View {
    let title: String
    let message: String
    let icon: String
    let tint: Color
    let fill: Color
    var usesMarkdown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
            Text(usesMarkdown ? InlineMarkdown.formatted(message) : AttributedString(message))
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .foregroundStyle(tint)
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}
