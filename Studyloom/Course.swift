import Foundation

struct Course: Codable, Identifiable, Equatable {
    static let javascriptID = "javascript-basics"
    static let iosID = "swiftui-ios"
    static let defaultCourseID = iosID
    static let importExampleResource = "swiftui-profile-course"
    static let maximumFileSize = 1_048_576

    let version: Int
    let id: String
    let title: String
    let summary: String
    let category: String
    let sections: [CourseSection]
    let runtime: String?
    let runtimeDefinitions: [CourseRuntime]?

    private enum CodingKeys: String, CodingKey {
        case version, id, title, summary, category, sections, runtime
        case runtimeDefinitions = "runtimes"
    }

    var lessons: [Lesson] { sections.flatMap(\.lessons) }
    var duration: Int { lessons.reduce(0) { $0 + $1.minutes } }
    var runtimes: [CourseRuntime] {
        if version >= 4 { return runtimeDefinitions ?? [] }
        if version >= 3 { return runtime.map { [CourseRuntime(id: $0, fileExtension: nil)] } ?? [] }
        return lessons.contains { $0.exercises.contains { $0.kind == .code } }
            ? [CourseRuntime(id: "javascript", fileExtension: nil)] : []
    }
    var images: [CourseImage] {
        lessons.flatMap(\.parts).flatMap(\.blocks).compactMap {
            if case .image(let image) = $0 { return image }
            return nil
        }
    }

    func section(containing lesson: Lesson) -> CourseSection? {
        sections.first { $0.lessons.contains { $0.id == lesson.id } }
    }

    func runtime(for exercise: Exercise) -> CourseRuntime? {
        guard exercise.kind == .code else { return nil }
        let identifier = version >= 4 ? exercise.runtime : exercise.language
        return runtimes.first { $0.id == identifier }
    }

    func adjacentLesson(to lesson: Lesson, offset: Int) -> Lesson? {
        let ordered = lessons
        guard let index = ordered.firstIndex(where: { $0.id == lesson.id }),
              ordered.indices.contains(index + offset) else { return nil }
        return ordered[index + offset]
    }

    static func read(_ data: Data) throws -> Self {
        guard data.count <= maximumFileSize else {
            throw CourseIssue("Размер курса превышает 1 МБ.")
        }

        struct Version: Decodable { let version: Int }
        let decoder = JSONDecoder()
        do {
            let version = try decoder.decode(Version.self, from: data).version
            let course: Self

            switch version {
            case 1: course = try decoder.decode(LegacyCourse.self, from: data).converted()
            case 2, 3, 4: course = try decoder.decode(Self.self, from: data)
            default:
                throw CourseIssue("Версия \(version) пока не поддерживается. Укажите от 1 до 4 в поле «version».")
            }

            try course.validate()
            return course
        } catch let error as DecodingError {
            throw CourseIssue.decoding(error, in: data)
        }
    }

    private func validate() throws {
        try Self.validateID(id, at: "Курс")
        var sectionIDs = Set<String>()
        var lessonIDs = Set<String>()
        try Self.validateText(
            [("title", title), ("summary", summary), ("category", category)], at: "Курс"
        )
        guard !sections.isEmpty else {
            throw CourseIssue("Добавьте хотя бы один раздел в массив «sections».", location: "Курс")
        }
        if version >= 4, runtime != nil {
            throw CourseIssue("В версии 4 объявите среды в массиве «runtimes».", location: "Курс")
        }
        if version == 3, let runtime {
            try Self.validateID(runtime, field: "runtime", at: "Курс")
        }
        var runtimeIDs = Set<String>()
        for (index, runtime) in runtimes.enumerated() {
            let path = "Курс → Среда \(index + 1) («\(runtime.id)»)"
            try Self.validateID(runtime.id, among: &runtimeIDs, at: path)
            if let suffix = runtime.fileExtension, suffix.isEmpty || !LocalToolLaunch.isValidFileExtension(suffix) {
                throw CourseIssue("Поле «fileExtension» должно содержать от 1 до 16 латинских букв или цифр без точки.", location: path)
            }
        }

        for (sectionIndex, section) in sections.enumerated() {
            let sectionPath = CourseIssue.item("Раздел", at: sectionIndex, title: section.title)
            try Self.validateID(section.id, among: &sectionIDs, at: sectionPath)
            try Self.validateText([("title", section.title)], at: sectionPath)
            guard !section.lessons.isEmpty else {
                throw CourseIssue("Добавьте хотя бы один урок в массив «lessons».", location: sectionPath)
            }

            for (lessonIndex, lesson) in section.lessons.enumerated() {
                let lessonPath = sectionPath + " → " + CourseIssue.item("Урок", at: lessonIndex, title: lesson.title)
                try Self.validateID(lesson.id, among: &lessonIDs, at: lessonPath)
                try lesson.validate(at: lessonPath, runtimeIDs: runtimeIDs, version: version)
            }
        }
    }

    static func isValidID(_ id: String) -> Bool {
        let validCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789-_")
        return !id.isEmpty && id.count <= 100 && id.allSatisfy(validCharacters.contains)
    }

    private static func validateID(_ id: String, field: String = "id", at location: String) throws {
        guard isValidID(id) else {
            throw CourseIssue("Поле «\(field)» должно содержать от 1 до 100 символов из a–z, 0–9, дефиса и подчёркивания.",
                              location: location)
        }
    }

    fileprivate static func validateID(_ id: String, among seen: inout Set<String>, at location: String) throws {
        try validateID(id, at: location)
        guard seen.insert(id).inserted else {
            throw CourseIssue("Идентификатор «\(id)» уже использован. Укажите уникальное значение в поле «id».",
                              location: location)
        }
    }

    fileprivate static func validateText(_ fields: [(String, String)], at location: String) throws {
        for (field, value) in fields where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw CourseIssue("Заполните поле «\(field)».", location: location)
        }
    }
}

struct CourseRuntime: Codable, Identifiable, Equatable {
    let id: String
    let fileExtension: String?

    var title: String { ExerciseRuntime.title(for: id) }
}

struct CourseSection: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let lessons: [Lesson]
}

struct Lesson: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let minutes: Int
    let parts: [LessonPart]

    var exercises: [Exercise] { parts.flatMap(\.exercises) }

    fileprivate func validate(at location: String, runtimeIDs: Set<String>, version: Int) throws {
        try Course.validateText([("title", title)], at: location)
        guard (1...120).contains(minutes) else {
            throw CourseIssue("Укажите длительность от 1 до 120 минут в поле «minutes».", location: location)
        }
        guard !parts.isEmpty else {
            throw CourseIssue("Добавьте хотя бы одну часть в массив «parts».", location: location)
        }

        var partIDs = Set<String>()
        var exerciseIDs = Set<String>()
        for (index, part) in parts.enumerated() {
            let partPath = location + " → " + CourseIssue.item("Часть", at: index, title: part.title)
            try Course.validateID(part.id, among: &partIDs, at: partPath)
            try part.validate(at: partPath, exerciseIDs: &exerciseIDs, runtimeIDs: runtimeIDs, version: version)
        }
    }
}

struct LessonPart: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let blocks: [LessonBlock]

    var exercises: [Exercise] {
        blocks.compactMap { block in
            guard case .exercise(let exercise) = block else { return nil }
            return exercise
        }
    }

    fileprivate func validate(
        at location: String, exerciseIDs: inout Set<String>, runtimeIDs: Set<String>, version: Int
    ) throws {
        try Course.validateText([("title", title)], at: location)
        guard !blocks.isEmpty else {
            throw CourseIssue("Добавьте хотя бы один блок в массив «blocks».", location: location)
        }
        for (index, block) in blocks.enumerated() {
            let blockPath = location + " → " + CourseIssue.item("Блок", at: index, title: nil)
            switch block {
            case .theory(let content):
                try Course.validateText([("body", content.body)], at: blockPath)
            case .image(let image):
                guard version >= 3 else {
                    throw CourseIssue("Блок «image» доступен начиная с версии 3.", location: blockPath)
                }
                try Course.validateText([("alt", image.alt)], at: blockPath)
                do {
                    _ = try image.reference()
                } catch let issue as CourseIssue {
                    throw CourseIssue(issue.message, location: blockPath)
                }
            case .exercise(let exercise):
                let exercisePath = blockPath + " → " + CourseIssue.item("Задание", title: exercise.title)
                try Course.validateID(exercise.id, among: &exerciseIDs, at: exercisePath)
                try exercise.validate(at: exercisePath, runtimeIDs: runtimeIDs, version: version)
            }
        }
    }
}

enum LessonBlock: Codable, Equatable {
    case theory(TheoryBlock)
    case image(CourseImage)
    case exercise(Exercise)

    private enum CodingKeys: String, CodingKey { case kind, image, exercise }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switch try values.decode(String.self, forKey: .kind) {
        case "exercise":
            self = .exercise(try values.decode(Exercise.self, forKey: .exercise))
        case "image":
            self = .image(try values.decode(CourseImage.self, forKey: .image))
        default:
            self = .theory(try TheoryBlock(from: decoder))
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .theory(let content):
            try content.encode(to: encoder)
        case .image(let image):
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode("image", forKey: .kind)
            try values.encode(image, forKey: .image)
        case .exercise(let exercise):
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode("exercise", forKey: .kind)
            try values.encode(exercise, forKey: .exercise)
        }
    }
}

struct TheoryBlock: Codable, Equatable {
    enum Kind: String, Codable { case text, code, note }

    let kind: Kind
    let title: String?
    let body: String
}

private struct LegacyCourse: Decodable {
    struct LegacyLesson: Decodable {
        let id: String
        let title: String
        let minutes: Int
        let theory: [TheoryBlock]
        let exercises: [Exercise]
    }

    let id: String
    let title: String
    let summary: String
    let category: String
    let lessons: [LegacyLesson]

    func converted() throws -> Course {
        for (index, lesson) in lessons.enumerated() where lesson.theory.isEmpty {
            let path = CourseIssue.item("Урок", at: index, title: lesson.title)
            throw CourseIssue("Добавьте хотя бы один блок в массив «theory».", location: path)
        }

        let convertedLessons = lessons.map { lesson in
            Lesson(id: lesson.id, title: lesson.title, minutes: lesson.minutes, parts: [
                LessonPart(
                    id: "main", title: lesson.title,
                    blocks: lesson.theory.map(LessonBlock.theory) + lesson.exercises.map(LessonBlock.exercise)
                )
            ])
        }
        return Course(version: 2, id: id, title: title, summary: summary, category: category, sections: [
            CourseSection(id: "main", title: "Основы курса", lessons: convertedLessons)
        ], runtime: nil, runtimeDefinitions: nil)
    }
}

struct Exercise: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        case choice, code

        var icon: String { self == .choice ? "checklist" : "chevron.left.forwardslash.chevron.right" }
    }

    let id: String
    let kind: Kind
    let title: String
    let prompt: String
    let options: [String]?
    let answer: Int?
    let explanation: String?
    let language: String?
    let runtime: String?
    let starterCode: String?
    let tests: [CodeTest]?
    let hint: String?
    fileprivate func validate(at location: String, runtimeIDs: Set<String>, version: Int) throws {
        try Course.validateText([("title", title), ("prompt", prompt)], at: location)
        switch kind {
        case .choice:
            guard let options, (2...8).contains(options.count) else {
                throw CourseIssue("Добавьте от 2 до 8 вариантов в массив «options».", location: location)
            }
            try Course.validateText(options.enumerated().map { ("options[\($0.offset)]", $0.element) }, at: location)
            guard let answer, options.indices.contains(answer) else {
                throw CourseIssue("Укажите индекс правильного ответа от 0 до \(options.count - 1) в поле «answer».",
                                  location: location)
            }
            try Course.validateText([("explanation", explanation ?? "")], at: location)
        case .code:
            if version >= 4 {
                guard let runtime, runtimeIDs.contains(runtime) else {
                    throw CourseIssue("В поле «runtime» задания укажите идентификатор из массива «runtimes» курса.", location: location)
                }
            } else {
                guard let courseRuntime = runtimeIDs.first else {
                    throw CourseIssue("Для проверки кода укажите среду в поле «runtime» на уровне курса.", location: location)
                }
                guard language == courseRuntime else {
                    throw CourseIssue("Укажите «\(courseRuntime)» в поле «language». Язык задания должен совпадать со средой курса.", location: location)
                }
            }
            guard let starterCode, starterCode.utf8.count <= 16_384 else {
                throw CourseIssue("Добавьте текст стартового кода до 16 КБ в поле «starterCode».", location: location)
            }
            guard let tests, (1...5).contains(tests.count) else {
                throw CourseIssue("Добавьте от 1 до 5 проверок в массив «tests».", location: location)
            }
            for (index, test) in tests.enumerated() {
                let path = location + " → " + CourseIssue.item("Тест", at: index, title: nil)
                if test.input.utf8.count > 4_096 {
                    throw CourseIssue("Сократите «input» до 4 КБ.", location: path)
                }
                if test.output.utf8.count > 4_096 {
                    throw CourseIssue("Сократите «output» до 4 КБ.", location: path)
                }
            }
        }
    }
}

