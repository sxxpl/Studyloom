import SwiftUI
import UniformTypeIdentifiers

private enum Workspace: String, CaseIterable {
    case courses, importing

    var label: String {
        switch self {
        case .courses: "Мои курсы"
        case .importing: "Импорт курса"
        }
    }

    var icon: String {
        switch self {
        case .courses: "books.vertical"
        case .importing: "tray.and.arrow.down"
        }
    }
}

struct StudyloomWindow: View {
    @ObservedObject var library: Library
    @EnvironmentObject private var toolchains: ToolchainSettings
    @Environment(\.openSettings) private var openSettings
    @State private var workspace = Workspace.courses
    @State private var location: LessonLocation?
    @State private var showingImporter = false
    @State private var importDraft: Library.ImportDraft?
    @State private var importFailure: ImportFailure?

    private var course: Course? { library.selected }
    private var lesson: Lesson? {
        guard let course, let location, course.id == location.courseID else { return nil }
        return course.lessons.first { $0.id == location.lessonID }
    }
    private var part: LessonPart? {
        lesson?.parts.first { $0.id == location?.partID }
    }
    private var section: Workspace { part == nil ? workspace : .courses }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Theme.line).frame(width: 1)
            VStack(spacing: 0) {
                toolbar
                Rectangle().fill(Theme.line).frame(height: 1)
                main
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.paper)
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.sidebar)
        .ignoresSafeArea(.container, edges: .top)
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json, .folder]) { result in
            switch result {
            case .success(let url):
                previewCourse(from: url)
            case .failure(let error):
                guard (error as? CocoaError)?.code != .userCancelled else { return }
                importFailure = ImportFailure(issue: CourseIssue(error.localizedDescription))
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                LoomMark(size: 34)
                Text("Studyloom")
                    .font(.system(size: 22, weight: .bold))
                    .tracking(-0.9)
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 10)
            .padding(.top, 48)
            .padding(.bottom, 35)

            VStack(spacing: 5) {
                ForEach(Workspace.allCases, id: \.self) { item in
                    SidebarButton(
                        label: item.label, icon: item.icon,
                        highlighted: section == item
                    ) { open(item) }
                }
                SidebarButton(label: "Настройки", icon: "gearshape", highlighted: false) {
                    openSettings()
                }
            }

            Rectangle().fill(Theme.line)
                .frame(height: 1)
                .padding(.horizontal, 10)
                .padding(.vertical, 24)

            Text("БИБЛИОТЕКА")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(1.5)
                .foregroundStyle(Theme.subtle)
                .padding(.horizontal, 10)
                .padding(.bottom, 12)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(library.courses) { item in
                        let missingRuntimes = toolchains.unavailableRuntimes(for: item)
                        let warning = missingRuntimes.isEmpty ? nil : RuntimeWarning.message(for: missingRuntimes)
                        let completed = library.isComplete(item)
                        let selected = item.id == course?.id
                        Button {
                            library.select(item)
                            open(.courses)
                        } label: {
                            HStack(spacing: 9) {
                                if item.id == Course.javascriptID {
                                    Text("JS")
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Theme.redInk)
                                        .frame(width: 23, height: 23)
                                        .background(Theme.peach, in: .rect(cornerRadius: 6))
                                } else {
                                    Image(systemName: item.id == Course.iosID ? "iphone" : "book.closed")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Theme.violet)
                                        .frame(width: 23, height: 23)
                                        .background(Theme.lilac, in: .rect(cornerRadius: 6))
                                }

                                Text(item.title)
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Theme.violet : Theme.ink)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)

                                Spacer(minLength: 0)
                                if let warning {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.redInk)
                                        .help(warning)
                                        .accessibilityHidden(true)
                                } else if completed {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.greenInk)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(selected ? Theme.lilac.opacity(0.65) : .clear, in: .rect(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .modifier(PressFeedback())
                        .accessibilityLabel(item.title)
                        .accessibilityValue(warning ?? (completed ? "Курс пройден" : ""))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)

        }
        .padding(.horizontal, 17)
        .padding(.bottom, 14)
        .frame(width: 218)
        .background(Theme.sidebar)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            if part != nil, let lesson, let course {
                Button {
                    open(.courses)
                } label: {
                    Label(course.title, systemImage: "arrow.left")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .modifier(PressFeedback())

                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Theme.subtle)
                    .accessibilityHidden(true)
                Text(lesson.title).lineLimit(1)
                    .foregroundStyle(Theme.subtle)
            } else {
                Image(systemName: section.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.violet)
                    .accessibilityHidden(true)
                Text(section.label).fontWeight(.semibold)
            }

            Spacer()

            if section != .importing, part == nil {
                LoomButton(title: "Импорт курса", icon: "plus", style: .outline) { open(.importing) }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 32)
        .frame(height: 67)
        .background(Theme.paper)
    }

    @ViewBuilder private var main: some View {
        if let lesson, let course, let part, let location {
            LessonWorkspace(
                library: library,
                course: course,
                lesson: lesson,
                part: part,
                openPart: { open(lesson, in: course, partID: $0.id) },
                openLesson: { open($0, in: course, partID: $1) },
                openProgram: { open(.courses) }
            )
            .id(location)
            .id(library.contentRevision(for: course))
        } else {
            switch workspace {
            case .courses:
                if let course {
                    CourseDashboard(
                        library: library,
                        course: course,
                        openLesson: { lesson, partID in open(lesson, in: course, partID: partID) }
                    )
                    .id(course.id)
                } else {
                    importContent
                }
            case .importing:
                importContent
            }
        }
    }

    private var importContent: some View {
        ImportWorkspace(
            draft: importDraft,
            failure: importFailure,
            chooseFile: { showingImporter = true },
            openExample: openImportExample,
            confirmImport: confirmImport,
            cancelPreview: {
                importDraft = nil
                importFailure = nil
            }
        )
    }

    private func openImportExample() {
        importFailure = nil
        do {
            importDraft = try library.prepareExampleImport()
        } catch {
            importDraft = nil
            importFailure = ImportFailure(error, filename: "\(Course.importExampleResource).json")
        }
    }

    private func previewCourse(from url: URL) {
        importFailure = nil
        do {
            importDraft = try library.prepareImport(from: url)
        } catch {
            importDraft = nil
            importFailure = ImportFailure(error, filename: url.lastPathComponent)
        }
    }

    private func confirmImport() {
        guard let draft = importDraft else { return }
        do {
            try library.saveImport(draft)
            open(.courses)
        } catch {
            importFailure = ImportFailure(error, filename: draft.filename)
        }
    }

    private func open(_ section: Workspace) {
        workspace = section
        location = nil
        if section != .importing {
            importDraft = nil
            importFailure = nil
        }
    }

    private func open(_ lesson: Lesson, in course: Course, partID: String? = nil) {
        let explicitPart = lesson.parts.first { $0.id == partID }
        guard let part = explicitPart ?? lesson.parts.first else { return }
        library.enter(lesson, in: course, at: part.id)
        location = LessonLocation(courseID: course.id, lessonID: lesson.id, partID: part.id)
    }

    private struct LessonLocation: Hashable {
        let courseID: String
        let lessonID: String
        let partID: String
    }
}

private struct SidebarButton: View {
    let label: String
    let icon: String
    let highlighted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(highlighted ? Theme.violet : Theme.subtle)
                    .accessibilityHidden(true)
                Text(label)
                    .font(.system(size: 13, weight: highlighted ? .semibold : .medium))
                Spacer()
            }
            .padding(.horizontal, 11)
            .frame(height: 39)
            .background(highlighted ? Theme.lilac : .clear, in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(PressFeedback())
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }
}
