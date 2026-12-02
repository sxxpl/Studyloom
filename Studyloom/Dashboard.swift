import SwiftUI

struct CourseDashboard: View {
    @ObservedObject var library: Library
    @EnvironmentObject private var toolchains: ToolchainSettings
    let course: Course
    let openLesson: (Lesson, String?) -> Void

    @State private var sectionExpansion: [String: Bool] = [:]
    @State private var lessonExpansion: [String: Bool] = [:]

    private var current: Lesson { library.currentLesson(in: course) }
    private var complete: Int { library.completedCount(in: course) }
    private var allComplete: Bool { library.isComplete(course) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Мои курсы")
                        .font(.system(size: 38, weight: .bold))
                        .tracking(-1.8)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Label("\(library.courses.count) в библиотеке", systemImage: "square.stack")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.subtle)
                }

                hero

                let missingRuntimes = toolchains.unavailableRuntimes(for: course)
                if !missingRuntimes.isEmpty {
                    RuntimeWarning(runtimes: missingRuntimes)
                }

                HStack(alignment: .top, spacing: 22) {
                    program
                        .frame(maxWidth: .infinity, alignment: .leading)

                    progress.frame(width: 222)
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 23)
            .padding(.bottom, 32)
            .frame(maxWidth: 1190)
            .frame(maxWidth: .infinity)
        }
    }

    private var hero: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: coverIcon)
                        .font(.system(size: 11, weight: .medium))
                        .accessibilityHidden(true)
                    Text(course.category.uppercased())
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(1.35)
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.lilac)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(.white.opacity(0.09), in: .capsule)
                .overlay { Capsule().strokeBorder(.white.opacity(0.12)) }

                Group {
                    if course.id == Course.javascriptID {
                        VStack(alignment: .leading, spacing: -3) {
                            Text("JavaScript")
                                .foregroundStyle(.white)
                            Text("с нуля")
                                .foregroundStyle(Color(rgb: 0xD9C5FA))
                        }
                        .accessibilityElement(children: .combine)
                    } else if course.id == Course.iosID {
                        VStack(alignment: .leading, spacing: -3) {
                            Text("Разработка").foregroundStyle(.white)
                            Text("под iOS").foregroundStyle(Theme.lilac)
                        }
                        .accessibilityElement(children: .combine)
                    } else {
                        Text(course.title)
                            .lineLimit(2)
                            .foregroundStyle(.white)
                    }
                }
                .font(.system(size: 48, weight: .bold))
                .tracking(-2.2)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 13)

                Text(course.summary)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(rgb: 0xE2D9EA))
                    .lineSpacing(4)
                    .lineLimit(2)
                    .padding(.top, 10)
                    .padding(.bottom, 20)

                LoomButton(
                    title: allComplete ? "Открыть уроки" : library.hasStarted(course) ? "Продолжить курс" : "Начать курс",
                    icon: "arrow.right", style: .light
                ) {
                    openLesson(current, library.resumePart(in: current, of: course)?.id)
                }
            }
            .padding(.vertical, 26)
            .padding(.leading, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            OrbitArtwork()
                .frame(minWidth: 218, idealWidth: 422, maxWidth: 500, minHeight: 250, idealHeight: 294, maxHeight: 294)
        }
        .frame(minHeight: 294)
        .background {
            ZStack {
                LinearGradient(
                    colors: [Color(rgb: 0x251C36), Color(rgb: 0x21192D)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(rgb: 0x503361), .clear],
                    center: .init(x: 0.78, y: 0.42), startRadius: 6, endRadius: 330
                )
            }
        }
        .clipShape(.rect(cornerRadius: 23))
        .overlay { RoundedRectangle(cornerRadius: 23).strokeBorder(.white.opacity(0.08)) }
    }

    private var coverIcon: String {
        switch course.id {
        case Course.javascriptID: "terminal"
        case Course.iosID: "iphone"
        default: "book.closed"
        }
    }

    private var program: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Программа")
                    .font(.system(size: 24, weight: .bold))
                    .tracking(-0.65)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(course.lessons.count) \(lessonWord(course.lessons.count)) · \(course.duration) мин")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.subtle)
            }

            ForEach(course.sections) { section in
                sectionPanel(section)
            }

            if let issue = library.startupIssue {
                Label(issue, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.redInk)
            }
        }
    }

    private func sectionPanel(_ section: CourseSection) -> some View {
        let done = library.isComplete(section, in: course)
        let finished = section.lessons.filter { library.isComplete($0, in: course) }.count
        let expanded = sectionExpansion[section.id] ?? section.lessons.contains(where: { $0.id == current.id })

        return VStack(spacing: 0) {
            Button {
                sectionExpansion[section.id] = !expanded
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: done ? "checkmark.circle.fill" : "folder")
                        .foregroundStyle(done ? Theme.greenInk : Theme.violet)
                        .accessibilityHidden(true)
                    Text(section.title)
                        .font(.system(size: 14, weight: .semibold))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 5)
                    Text(done ? "Раздел пройден" : "Уроки: \(finished) из \(section.lessons.count)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(done ? Theme.greenInk : Theme.subtle)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.subtle)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(PressFeedback())
            .accessibilityValue(expanded ? "Развёрнут" : "Свёрнут")

            if expanded {
                ForEach(section.lessons) { lesson in
                    Rectangle().fill(Theme.line).frame(height: 1)
                    lessonOutline(lesson)
                }
            }
        }
        .panel(radius: 14)
    }

    private func lessonOutline(_ lesson: Lesson) -> some View {
        let done = library.isComplete(lesson, in: course)
        let active = !done && lesson.id == current.id
        let finished = lesson.parts.filter { library.isComplete($0, in: lesson, of: course) }.count
        let expanded = lessonExpansion[lesson.id] ?? (lesson.id == current.id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    openLesson(lesson, nil)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: done ? "checkmark" : "doc.text")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(done ? Theme.greenInk : Theme.violet)
                            .frame(width: 29, height: 29)
                            .background(done ? Theme.green : active ? Theme.lilac : Theme.sidebar, in: .rect(cornerRadius: 7))
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(lesson.title)
                                .font(.system(size: 13, weight: .semibold))
                                .multilineTextAlignment(.leading)
                            Text("Части: \(finished) из \(lesson.parts.count) · \(lesson.minutes) мин")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.subtle)
                        }
                        Spacer(minLength: 5)

                        if done {
                            Text("Урок пройден")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.greenInk)
                        }
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 6)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .modifier(PressFeedback())

                Button {
                    lessonExpansion[lesson.id] = !expanded
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.subtle)
                        .frame(width: 34, height: 35)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .modifier(PressFeedback())
                .accessibilityLabel(expanded ? "Свернуть части урока" : "Показать части урока")
                .accessibilityHint(lesson.title)
                .padding(.trailing, 4)
            }

            if expanded {
                VStack(spacing: 0) {
                    ForEach(lesson.parts) { part in
                        partLink(part, in: lesson)
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }

    private func partLink(_ part: LessonPart, in lesson: Lesson) -> some View {
        let done = library.isComplete(part, in: lesson, of: course)
        return Button {
            openLesson(lesson, part.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(done ? Theme.greenInk : Theme.subtle)
                    .accessibilityHidden(true)
                Text(part.title)
                    .font(.system(size: 12))
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.subtle)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 53)
            .padding(.trailing, 14)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(PressFeedback())
        .accessibilityValue(done ? "Часть пройдена" : "Часть не пройдена")
    }

    private var progress: some View {
        let parts = course.lessons.reduce(0) { $0 + $1.parts.count }
        let finishedParts = course.lessons.reduce(0) { count, lesson in
            count + lesson.parts.filter { library.isComplete($0, in: lesson, of: course) }.count
        }
        let sections = course.sections.filter { library.isComplete($0, in: course) }.count
        let fraction = Double(finishedParts) / Double(parts)
        return VStack(alignment: .leading, spacing: 12) {
            Text(allComplete ? "Курс пройден" : "Прогресс курса")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(allComplete ? Theme.greenInk : Theme.ink)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 11) {
                ZStack {
                    Circle().stroke(Theme.lilac, lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(allComplete ? Theme.greenInk : Theme.violet,
                                style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                }
                .frame(width: 47, height: 47)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Разделы: \(sections) из \(course.sections.count)")
                    Text("Уроки: \(complete) из \(course.lessons.count)")
                    Text("Части: \(finishedParts) из \(parts)")
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.subtle)
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .panel()
    }

    private func lessonWord(_ count: Int) -> String {
        if (11...14).contains(count % 100) { return "уроков" }
        switch count % 10 {
        case 1: return "урок"
        case 2...4: return "урока"
        default: return "уроков"
        }
    }
}
