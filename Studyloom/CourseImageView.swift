import SwiftUI

struct CourseImageView: View {
    let image: CourseImage
    let assetFolder: URL?

    private enum State {
        case loading
        case loaded(CGImage)
        case failed
    }

    @SwiftUI.State private var state: State = .loading

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch state {
            case .loaded(let bitmap):
                Image(bitmap, scale: 1, label: Text(image.alt))
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 540)
                    .background(Theme.sidebar, in: .rect(cornerRadius: 11))
                    .clipShape(.rect(cornerRadius: 11))
            case .loading:
                Label("Загружаем изображение…", systemImage: "photo")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.subtle)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panel(radius: 11)
            case .failed:
                VStack(alignment: .leading, spacing: 5) {
                    Label("Изображение недоступно", systemImage: "photo")
                        .font(.system(size: 13, weight: .semibold))
                    Text(image.alt)
                        .font(.system(size: 12))
                }
                .foregroundStyle(Theme.subtle)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panel(radius: 11)
            }

            if let caption = image.caption, !caption.isEmpty {
                Text(caption)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: image.source) {
            state = .loading
            do {
                let bitmap = try await image.load(from: assetFolder)
                try Task.checkCancellation()
                state = .loaded(bitmap)
            } catch {
                if !Task.isCancelled { state = .failed }
            }
        }
    }
}
