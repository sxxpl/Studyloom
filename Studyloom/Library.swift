import CryptoKit
import Darwin
import Foundation
import SwiftUI

@MainActor
final class Library: ObservableObject {
    private struct LearningState: Codable {
        var selectedCourseID = Course.defaultCourseID
        var courses: [String: CourseState] = [:]
    }

    private struct CourseState: Codable {
        var currentLessonID: String?
        var lessons: [String: LessonState] = [:]
    }

    private struct LessonState: Codable {
        var completed: Bool?
        var completedParts: Set<String>?
        var activePartID: String?
        var solved: Set<String> = []
        var drafts: [String: String] = [:]
    }

    struct ImportDraft {
        let course: Course
        let filename: String
        fileprivate let data: Data
        fileprivate let assets: [String: Data]
        fileprivate var previous: ImportSnapshot?

        var previousCourse: Course? { previous?.course }
        var isUpdate: Bool { previous != nil }

        fileprivate var snapshot: ImportSnapshot {
            ImportSnapshot(course: course, document: SHA256.hash(data: data), assets: assets.mapValues { SHA256.hash(data: $0) })
        }
    }

    fileprivate struct ImportSnapshot: Equatable {
        let course: Course
        let document: SHA256.Digest
        let assets: [String: SHA256.Digest]
    }

    @Published private(set) var courses: [Course] = []
    @Published private var state: LearningState
    @Published private(set) var startupIssue: String?

    private let folder: URL
    private let defaults: UserDefaults
    private let stateKey = "studyloom.learning.v1"
    private var storedCourses: [String: URL] = [:]
    private var contentRevisions: [String: UUID] = [:]

    init(
        defaults: UserDefaults = .standard,
        folder: URL = URL.applicationSupportDirectory
            .appending(path: "Studyloom", directoryHint: .isDirectory)
            .appending(path: "Courses", directoryHint: .isDirectory)
    ) {
        self.defaults = defaults
        state = defaults.data(forKey: stateKey)
            .flatMap { try? JSONDecoder().decode(LearningState.self, from: $0) } ?? LearningState()
        self.folder = folder

        for id in [Course.iosID, Course.javascriptID] {
            do {
                guard let sample = Bundle.main.url(forResource: id, withExtension: "json") else {
                    throw CourseIssue("Встроенный курс не найден.")
                }
                courses.append(try Course.read(Self.readFile(sample)))
            } catch {
                startupIssue = "Не удалось открыть один из встроенных курсов."
            }
        }

        if let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        ) {
            for entry in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                do {
                    let isDirectory = try entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                    guard isDirectory || entry.pathExtension.lowercased() == "json" else { continue }
                    let file = isDirectory ? entry.appending(path: "course.json") : entry
                    let course = try Course.read(Self.readFile(file))
                    if !courses.contains(where: { $0.id == course.id }) {
                        storedCourses[course.id] = storageURL(for: entry)
                        courses.append(course)
                    }
                } catch {
                    startupIssue = "Некоторые сохранённые курсы не удалось прочитать."
                }
            }
        }

        migrateLegacyProgress()
    }

    var selected: Course? {
        courses.first(where: { $0.id == state.selectedCourseID }) ?? courses.first
    }

    func select(_ course: Course) {
        state.selectedCourseID = course.id
        save()
    }

    func currentLesson(in course: Course) -> Lesson {
        let lessons = course.lessons
        if let id = state.courses[course.id]?.currentLessonID,
           let index = lessons.firstIndex(where: { $0.id == id }),
           let next = lessons.dropFirst(index).first(where: { !isComplete($0, in: course) }) {
            return next
        }
        return lessons.first { !isComplete($0, in: course) } ?? lessons[0]
    }

    func resumePart(in lesson: Lesson, of course: Course) -> LessonPart? {
        let remaining = lesson.parts.filter { !isComplete($0, in: lesson, of: course) }
        if let active = state.courses[course.id]?.lessons[lesson.id]?.activePartID,
           let part = remaining.first(where: { $0.id == active }) {
            return part
        }
        return remaining.first?.id == lesson.parts.first?.id ? nil : remaining.first
    }

    func hasStarted(_ course: Course) -> Bool {
        state.courses[course.id]?.currentLessonID != nil
    }

    func enter(_ lesson: Lesson, in course: Course, at partID: String? = nil) {
        guard !isComplete(lesson, in: course) else { return }
        if state.courses[course.id]?.currentLessonID != lesson.id {
            state.courses[course.id, default: CourseState()].currentLessonID = lesson.id
            save()
        }
        if let part = lesson.parts.first(where: { $0.id == partID }) {
            visit(part, in: lesson, of: course)
        }
    }

    func visit(_ part: LessonPart, in lesson: Lesson, of course: Course) {
        guard state.courses[course.id]?.currentLessonID == lesson.id,
              !isComplete(part, in: lesson, of: course),
              state.courses[course.id]?.lessons[lesson.id]?.activePartID != part.id else { return }
        update(lesson, in: course) { $0.activePartID = part.id }
    }

    func isComplete(_ lesson: Lesson, in course: Course) -> Bool {
        lesson.parts.allSatisfy { isComplete($0, in: lesson, of: course) }
    }

    func isComplete(_ part: LessonPart, in lesson: Lesson, of course: Course) -> Bool {
        state.courses[course.id]?.lessons[lesson.id]?.completedParts?.contains(part.id) == true
            && canFinish(part, in: lesson, of: course)
    }

    func isComplete(_ section: CourseSection, in course: Course) -> Bool {
        section.lessons.allSatisfy { isComplete($0, in: course) }
    }

    func isComplete(_ course: Course) -> Bool {
        course.sections.allSatisfy { isComplete($0, in: course) }
    }

    func completedCount(in course: Course) -> Int {
        course.lessons.filter { isComplete($0, in: course) }.count
    }

    func isSolved(_ exercise: Exercise, in lesson: Lesson, of course: Course) -> Bool {
        state.courses[course.id]?.lessons[lesson.id]?.solved.contains(exercise.id) == true
    }

    func solve(_ exercise: Exercise, in lesson: Lesson, of course: Course) {
        update(lesson, in: course) { $0.solved.insert(exercise.id) }
    }

    func canFinish(_ part: LessonPart, in lesson: Lesson, of course: Course) -> Bool {
        part.exercises.allSatisfy { isSolved($0, in: lesson, of: course) }
    }

    func finish(_ part: LessonPart, in lesson: Lesson, of course: Course) {
        guard let index = lesson.parts.firstIndex(where: { $0.id == part.id }),
              canFinish(part, in: lesson, of: course),
              !isComplete(part, in: lesson, of: course) else { return }
        let remaining = lesson.parts.enumerated().filter {
            $0.element.id != part.id && !isComplete($0.element, in: lesson, of: course)
        }
        let next = remaining.first { $0.offset > index } ?? remaining.first
        update(lesson, in: course) {
            var finished = $0.completedParts ?? []
            finished.insert(part.id)
            $0.completedParts = finished
            $0.activePartID = next?.element.id
        }
    }

    func draft(for exercise: Exercise, in lesson: Lesson, of course: Course) -> String {
        state.courses[course.id]?.lessons[lesson.id]?.drafts[exercise.id] ?? exercise.starterCode ?? ""
    }

    func saveDraft(_ draft: String, for exercise: Exercise, in lesson: Lesson, of course: Course) {
        update(lesson, in: course) { $0.drafts[exercise.id] = draft }
    }

    func prepareImport(from url: URL) throws -> ImportDraft {
        var draft = try readImport(from: url)
        let course = draft.course
        if let existing = courses.first(where: { $0.id == course.id }) {
            guard let storedURL = storedCourses[course.id] else {
                throw CourseIssue("Это встроенный курс. Для своей копии измените поле «id».",
                                  location: "Курс «\(existing.title)»")
            }
            guard let old = try? readImport(from: storageURL(for: storedURL)), old.course == existing else {
                throw CourseIssue("Не удалось прочитать сохранённый курс. Откройте библиотеку заново.")
            }
            let previous = old.snapshot
            guard existing != course || previous.assets != draft.snapshot.assets else {
                throw CourseIssue("Эта версия курса уже есть в библиотеке.", location: "Курс «\(existing.title)»")
            }
            draft.previous = previous
        } else {
            try checkImportAvailability(course)
        }
        return draft
    }

    func prepareExampleImport() throws -> ImportDraft {
        guard let url = Bundle.main.url(forResource: Course.importExampleResource, withExtension: "json") else {
            throw CourseIssue("Файл с примером курса недоступен.")
        }
        return try prepareImport(from: url)
    }

    private func readImport(from url: URL) throws -> ImportDraft {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let root = isDirectory ? url.resolvingSymlinksInPath().standardizedFileURL : nil
        let data: Data
        do {
            let file = try root.map { try Self.file("course.json", in: $0) } ?? url
            data = try Self.readFile(file)
        } catch {
            if isDirectory {
                throw CourseIssue("В выбранной папке нужен доступный файл «course.json».")
            }
            throw CourseIssue("Не удалось прочитать файл. Выберите доступный JSON-файл.")
        }
        let course = try Course.read(data)
        let assets = try Self.readAssets(for: course, in: root)
        return ImportDraft(course: course, filename: url.lastPathComponent, data: data, assets: assets)
    }

    func saveImport(_ draft: ImportDraft) throws {
        let course = draft.course
        let existingIndex: Int?
        let destination: URL
        if let previous = draft.previous {
            guard let index = courses.firstIndex(of: previous.course),
                  let storedURL = storedCourses[course.id],
                  let existing = try? readImport(from: storageURL(for: storedURL)),
                  existing.snapshot == previous else {
                throw CourseIssue("Курс изменился после предпросмотра. Выберите файл обновления ещё раз.")
            }
            existingIndex = index
            // Keep the stored path even if the course changes from a JSON file to a directory.
            destination = storedURL
        } else {
            try checkImportAvailability(course)
            existingIndex = nil
            destination = draft.assets.isEmpty ? courseURL(course) : packageURL(course)
        }

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try writeImport(draft, to: destination, replacing: existingIndex != nil)
        } catch {
            throw CourseIssue("Не удалось сохранить курс в библиотеке. Проверьте доступное место и повторите попытку.")
        }
        storedCourses[course.id] = destination
        contentRevisions[course.id] = UUID()
        if let existingIndex {
            courses[existingIndex] = course
        } else {
            courses.append(course)
        }
        select(course)
    }

    func assetsFolder(for course: Course) -> URL? {
        storedCourses[course.id]
    }

    func contentRevision(for course: Course) -> UUID? {
        contentRevisions[course.id]
    }

    private func writeImport(_ draft: ImportDraft, to destination: URL, replacing: Bool) throws {
        let manager = FileManager.default
        let staging = folder.appending(path: ".import-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: staging) }
        if draft.assets.isEmpty, destination.pathExtension == "json" {
            try draft.data.write(to: staging)
        } else {
            try manager.createDirectory(at: staging, withIntermediateDirectories: false)
            try draft.data.write(to: staging.appending(path: "course.json"))
            for (path, data) in draft.assets {
                let file = staging.appending(path: path)
                try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file)
            }
        }

        if replacing {
            // Both the document and its images become visible together. The old item remains at staging.
            let status = staging.withUnsafeFileSystemRepresentation { source in
                destination.withUnsafeFileSystemRepresentation { target in
                    guard let source, let target else { return EINVAL }
                    return renamex_np(source, target, UInt32(RENAME_SWAP)) == 0 ? 0 : errno
                }
            }
            guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EIO) }
        } else {
            try manager.moveItem(at: staging, to: destination)
        }
    }

    private static func readAssets(for course: Course, in root: URL?) throws -> [String: Data] {
        var assets: [String: Data] = [:]
        var totalBytes = 0
        for image in course.images {
            guard case .local(let path) = try image.reference(), assets[path] == nil else { continue }
            guard let root else {
                throw CourseIssue("Для локального изображения выберите папку с «course.json» и «assets».",
                                  location: path)
            }
            let data: Data
            do {
                data = try CourseImage.readImage(at: file(path, in: root))
            } catch {
                throw CourseIssue((error as? CourseIssue)?.message ?? "Изображение не найдено или недоступно.",
                                  location: path)
            }
            totalBytes += data.count
            guard totalBytes <= CourseImage.maximumPackageBytes else {
                throw CourseIssue("Общий размер локальных изображений не должен превышать 32 МБ.", location: path)
            }
            assets[path] = data
        }
        return assets
    }

    private static func file(_ path: String, in root: URL) throws -> URL {
        let file = root.appending(path: path).resolvingSymlinksInPath().standardizedFileURL
        let rootComponents = root.pathComponents
        guard file.pathComponents.count > rootComponents.count,
              file.pathComponents.starts(with: rootComponents) else {
            throw CourseIssue("Укажите файл внутри папки курса.")
        }
        return file
    }

    private func checkImportAvailability(_ course: Course) throws {
        guard !courses.contains(where: { $0.id == course.id }) else {
            throw CourseIssue("Курс с идентификатором «\(course.id)» уже есть в библиотеке. Для отдельной копии измените поле «id».",
                              location: "Курс «\(course.title)»")
        }
        guard !FileManager.default.fileExists(atPath: courseURL(course).path),
              !FileManager.default.fileExists(atPath: packageURL(course).path) else {
            throw CourseIssue("Файл с этим идентификатором уже сохранён. Для отдельной копии измените поле «id».",
                              location: "Курс «\(course.title)»")
        }
    }

    private func courseURL(_ course: Course) -> URL {
        folder.appending(path: "\(course.id).json", directoryHint: .notDirectory)
    }

    private func packageURL(_ course: Course) -> URL {
        folder.appending(path: course.id, directoryHint: .notDirectory)
    }

    private func storageURL(for item: URL) -> URL {
        URL(filePath: item.path, directoryHint: .notDirectory)
    }
    private func update(_ lesson: Lesson, in course: Course, _ change: (inout LessonState) -> Void) {
        change(&state.courses[course.id, default: CourseState()].lessons[lesson.id, default: LessonState()])
        save()
    }

    private func migrateLegacyProgress() {
        var migrated = state
        var changed = false

        for course in courses {
            guard var courseState = migrated.courses[course.id] else { continue }
            for lesson in course.lessons {
                guard var progress = courseState.lessons[lesson.id],
                      let wasComplete = progress.completed else { continue }
                if progress.completedParts == nil, wasComplete {
                    progress.completedParts = Set(lesson.parts.map(\.id))
                }
                progress.completed = nil
                courseState.lessons[lesson.id] = progress
                changed = true
            }
            migrated.courses[course.id] = courseState
        }

        if changed {
            state = migrated
            save()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: stateKey)
        }
    }

    private static func readFile(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }

        var result = Data()
        while result.count <= Course.maximumFileSize {
            let remaining = Course.maximumFileSize + 1 - result.count
            guard let chunk = try file.read(upToCount: remaining), !chunk.isEmpty else { break }
            result.append(chunk)
        }
        return result
    }

}
