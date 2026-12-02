import Foundation
import ImageIO
import UniformTypeIdentifiers

struct CourseImage: Codable, Equatable {
    static let maximumBytes = 8 * 1024 * 1024
    static let maximumPackageBytes = 32 * 1024 * 1024

    let source: String
    let alt: String
    let caption: String?

    private static let imageSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    enum Reference {
        case online(URL)
        case embedded(Data)
        case local(String)
    }

    func reference() throws -> Reference {
        if source.hasPrefix("data:") {
            guard let comma = source.firstIndex(of: ","),
                  ["data:image/png;base64", "data:image/jpeg;base64", "data:image/webp;base64"]
                    .contains(String(source[..<comma])),
                  let data = Data(base64Encoded: String(source[source.index(after: comma)...])),
                  Self.isImage(data) else {
                throw CourseIssue("В поле «source» ожидается изображение PNG, JPEG или WebP в Base64.")
            }
            return .embedded(data)
        }
        if let components = URLComponents(string: source), components.scheme != nil {
            guard components.scheme?.lowercased() == "https",
                  let host = components.host, !host.isEmpty,
                  components.user == nil, components.password == nil,
                  let url = components.url else {
                throw CourseIssue("В поле «source» укажите HTTPS-ссылку на изображение.")
            }
            return .online(url)
        }

        let segments = source.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.count > 1, segments.first == "assets",
              segments.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !source.contains("\\"), source.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw CourseIssue("В поле «source» укажите путь внутри папки «assets», например assets/photo.png.")
        }
        return .local(source)
    }

    func load(from assetFolder: URL?) async throws -> CGImage {
        let data = try await imageData(from: assetFolder)
        try Task.checkCancellation()
        guard let bitmap = Self.thumbnail(data) else {
            throw CourseIssue("Изображение не удалось прочитать.")
        }
        return bitmap
    }

    private func imageData(from assetFolder: URL?) async throws -> Data {
        switch try reference() {
        case .embedded(let data):
            return data
        case .local(let path):
            guard let assetFolder else { throw CourseIssue("Не найдена папка изображения.") }
            return try CourseImage.readImage(at: assetFolder.appending(path: path))
        case .online(let url):
            let (bytes, response) = try await Self.imageSession.bytes(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  http.url?.scheme?.lowercased() == "https",
                  http.expectedContentLength <= CourseImage.maximumBytes else {
                throw CourseIssue("Изображение недоступно.")
            }

            var data = Data()
            if http.expectedContentLength > 0 {
                data.reserveCapacity(Int(http.expectedContentLength))
            }
            for try await byte in bytes {
                guard data.count < CourseImage.maximumBytes else {
                    throw CourseIssue("Сократите изображение до 8 МБ.")
                }
                data.append(byte)
            }
            return data
        }
    }

    static func readImage(at url: URL) throws -> Data {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CourseIssue("Файл изображения недоступен.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }

        var data = Data()
        while data.count <= maximumBytes {
            let remaining = maximumBytes + 1 - data.count
            guard let chunk = try file.read(upToCount: remaining), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard data.count <= maximumBytes else {
            throw CourseIssue("Сократите изображение до 8 МБ.")
        }
        guard isImage(data) else {
            throw CourseIssue("Файл изображения повреждён или имеет неподдерживаемый формат.")
        }
        return data
    }

    static func thumbnail(_ data: Data) -> CGImage? {
        guard let source = imageSource(data) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ] as CFDictionary)
    }

    private static func isImage(_ data: Data) -> Bool { imageSource(data) != nil }

    private static func imageSource(_ data: Data) -> CGImageSource? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              UTType(identifier as String)?.conforms(to: .image) == true,
              CGImageSourceGetCount(source) > 0 else { return nil }
        return source
    }
}
