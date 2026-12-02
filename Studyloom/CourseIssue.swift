import Foundation

struct CourseIssue: LocalizedError {
    let message: String
    let location: String?

    init(_ message: String, location: String? = nil) {
        self.message = message
        self.location = location
    }

    var errorDescription: String? {
        [location, message].compactMap { $0 }.joined(separator: "\n")
    }

    static func item(_ label: String, at index: Int? = nil, title: String?) -> String {
        let number = index.map { " \($0 + 1)" } ?? ""
        guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return label + number
        }
        return label + number + " «\(title)»"
    }

    static func decoding(_ error: DecodingError, in data: Data) -> Self {
        let context: DecodingError.Context
        let message: String
        let missingKey: (any CodingKey)?

        switch error {
        case let .keyNotFound(key, details):
            context = details
            missingKey = key
            message = "Добавьте обязательное поле «\(key.stringValue)»."
        case let .valueNotFound(type, details), let .typeMismatch(type, details):
            context = details
            missingKey = nil
            let label = details.codingPath.last?.intValue == nil
                ? details.codingPath.last.map { " в поле «\($0.stringValue)»" } ?? "" : ""
            message = "Ожидается \(expected(type))\(label)."
        case let .dataCorrupted(details):
            context = details
            missingKey = nil
            if details.codingPath.last?.stringValue == "kind" {
                message = "Проверьте значение поля «kind». Блоки используют text, code, note, image или exercise. В задании допустимы choice и code."
            } else {
                message = "Проверьте значение по формату Studyloom."
            }
        @unknown default:
            return Self("Файл не удалось прочитать. Проверьте формат Studyloom.")
        }

        let path = context.codingPath + [missingKey].compactMap { $0 }
        let root = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        guard !path.isEmpty else {
            return Self(root == nil
                ? "Исправьте синтаксис JSON. Проверьте кавычки, запятые и закрывающие скобки."
                : "Ожидается один JSON-объект с данными курса.")
        }

        var node = root
        var rawPath = ""
        var labels = [String]()
        var lastField: String?
        for key in path {
            if let index = key.intValue {
                rawPath += "[\(index)]"
                let items = node as? [Any] ?? []
                node = items.indices.contains(index) ? items[index] : nil
                if let label = lastField.flatMap({ arrayLabels[$0] }) {
                    let title = (node as? [String: Any])?["title"] as? String
                    labels.append(item(label, at: index, title: title))
                }
            } else {
                rawPath += rawPath.isEmpty ? key.stringValue : ".\(key.stringValue)"
                node = (node as? [String: Any])?[key.stringValue]
                lastField = key.stringValue
                if lastField == "exercise" {
                    let title = (node as? [String: Any])?["title"] as? String
                    labels.append(item("Задание", title: title))
                }
            }
        }

        let location = labels.isEmpty
            ? rawPath : labels.joined(separator: " → ") + "\n" + rawPath
        return Self(message, location: location)
    }

    private static let arrayLabels = [
        "runtimes": "Среда", "sections": "Раздел", "lessons": "Урок", "parts": "Часть",
        "blocks": "Блок", "theory": "Блок теории", "exercises": "Задание",
        "tests": "Тест", "options": "Вариант ответа"
    ]

    private static func expected(_ type: Any.Type) -> String {
        switch type {
        case is String.Type: "строка"
        case is Int.Type: "целое число"
        case is Bool.Type: "логическое значение"
        case is [Any].Type: "массив"
        case is [String: Any].Type: "объект"
        default:
            String(reflecting: type).hasPrefix("Swift.Array<") ? "массив" : "значение указанного в формате типа"
        }
    }
}
