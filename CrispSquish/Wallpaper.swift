import Photos
import SwiftUI

struct Wallpaper: Identifiable {
    let id = UUID()
    let image: UIImage

    static func compose(backdrop: UIImage, toy: UIImage, screen: CGSize, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: screen, format: format).image { _ in
            let fill = max(screen.width / backdrop.size.width, screen.height / backdrop.size.height)
            let back = CGSize(width: backdrop.size.width * fill, height: backdrop.size.height * fill)
            backdrop.draw(in: CGRect(x: (screen.width - back.width) / 2, y: (screen.height - back.height) / 2,
                                     width: back.width, height: back.height))
            let height = toy.size.height * screen.width / toy.size.width
            toy.draw(in: CGRect(x: 0, y: (screen.height - height) / 2, width: screen.width, height: height))
        }
    }
}

struct WallpaperPreview: View {
    let picture: Wallpaper
    let haptics: Bool
    let close: () -> Void
    @State private var saved = false
    @State private var refused = false

    var body: some View {
        VStack(spacing: 14) {
            Image(uiImage: picture.image)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .padding(.horizontal, 24)
            if refused {
                Text("没存上，请到设置里允许添加照片").font(.footnote).foregroundStyle(.white)
            }
            Button {
                Task { await save() }
            } label: {
                Text(saved ? "已存好" : "存到相册").font(.headline).frame(maxWidth: 260)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Color(red: 0.94, green: 0.31, blue: 0.48))
            .disabled(saved)
            .accessibilityIdentifier("wallpaper-save")
            Button("关闭", action: close)
                .foregroundStyle(.white)
                .accessibilityIdentifier("wallpaper-close")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .sensoryFeedback(.success, trigger: saved) { _, now in now && haptics }
    }

    @MainActor private func save() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            refused = true
            return
        }
        do {
            let image = picture.image
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            saved = true
            refused = false
        } catch {
            refused = true
        }
    }
}
