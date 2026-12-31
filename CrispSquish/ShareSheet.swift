import AVKit
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

struct SquishSnapshot: Transferable {
    let bytes: Data

    func deliveryCopy() throws -> URL { try SquishFile.writeBytes(bytes) }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: UTType(exportedAs: "org.example.probe.squish", conformingTo: .data)) { (item: SquishSnapshot) in
            SentTransferredFile(try item.deliveryCopy())
        }
    }
}

struct ShareDraft: Identifiable {
    enum Content {
        case milestone(combo: Int, storeCopy: Bool)
        case work(SquishFile)
        case video
    }

    let id: URL
    let image: UIImage?
    let content: Content
    let snapshot: SquishSnapshot?

    init(id: URL, image: UIImage?, content: Content, snapshot: SquishSnapshot? = nil) {
        self.id = id
        self.image = image
        self.content = content
        self.snapshot = snapshot
    }

    static func milestone(_ combo: Int, storeCopy: Bool = Distribution.isStoreCopy) -> Self? {
        let url = SquishFile.temporaryURL(extension: "png")
        guard let image = MilestoneCard.render(combo: combo, storeCopy: storeCopy),
              let png = image.pngData(), (try? png.write(to: url, options: .atomic)) != nil else { return nil }
        return Self(id: url, image: image, content: .milestone(combo: combo, storeCopy: storeCopy))
    }

    static func work(_ url: URL) -> Self? {
        guard let bytes = SquishFile.bytes(at: url) else { return nil }
        return work(bytes, url: url)
    }

    static func export(_ file: SquishFile, write: (Data) throws -> URL = SquishFile.writeBytes) -> Self? {
        guard let bytes = try? JSONEncoder().encode(file) else { return nil }
        return work(bytes, url: nil, write: write)
    }

    private static func work(_ bytes: Data, url: URL?, write: (Data) throws -> URL = SquishFile.writeBytes) -> Self? {
        guard let (file, image) = SquishFile.checked(data: bytes),
              let target = url ?? (try? write(bytes)) else { return nil }
        return Self(id: target, image: image, content: .work(file), snapshot: SquishSnapshot(bytes: bytes))
    }

    func validatedWork(write: (Data) throws -> URL = SquishFile.writeBytes) -> Self? {
        guard case .work = content, let snapshot else { return nil }
        if SquishFile.bytes(at: id) == snapshot.bytes { return self }
        guard let url = try? write(snapshot.bytes) else { return nil }
        return Self(id: url, image: image, content: content, snapshot: snapshot)
    }

    var hasNote: Bool {
        guard case .work(let file) = content else { return false }
        return file.note?.isEmpty == false
    }

    func omittingNote(write: (Data) throws -> URL = SquishFile.writeBytes) -> Self? {
        guard case .work(var file) = content, hasNote else { return nil }
        file.note = nil
        return Self.export(file, write: write)
    }

    static func video(_ clip: URL) -> Self? {
        guard clip.isFileURL, clip.pathExtension.lowercased() == "mp4",
              let info = try? clip.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, (info.fileSize ?? 0) > 0 else { return nil }
        let url = SquishFile.temporaryURL(extension: "mp4")
        do { try FileManager.default.copyItem(at: clip, to: url) } catch { return nil }
        return Self(id: url, image: nil, content: .video)
    }
}

struct ShareSelection {
    private var original: ShareDraft
    private var stripped: ShareDraft?
    private(set) var omitNote = false
    private(set) var attachment: ShareDraft?

    init(_ draft: ShareDraft) {
        original = draft
        attachment = draft
    }

    mutating func select(_ omit: Bool, write: (Data) throws -> URL = SquishFile.writeBytes) {
        guard case .work = original.content else { return }
        omitNote = omit && original.hasNote
        if omitNote {
            if let stripped { attachment = stripped.validatedWork(write: write) }
            else { attachment = original.omittingNote(write: write) }
            if let attachment { stripped = attachment }
        } else {
            attachment = original.validatedWork(write: write)
            if let attachment { original = attachment }
        }
    }
}

struct ShareSheet: View {
    let draft: ShareDraft
    let accent: Color
    @State private var player: AVPlayer?
    @State private var selection: ShareSelection
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss

    init(draft: ShareDraft, accent: Color) {
        self.draft = draft
        self.accent = accent
        _selection = State(initialValue: ShareSelection(draft))
    }

    private var attachment: ShareDraft? { selection.attachment }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("分享预览").font(.title2.bold())
                Spacer()
                Button("关闭") { dismiss() }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("share-close")
            }
            ScrollView {
                VStack(spacing: 16) {
                    if draft.hasNote {
                        Toggle("本次不带短句", isOn: Binding(get: { selection.omitNote }, set: { enabled in
                            selection.select(enabled)
                        }))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("share-omit-note")
                    }
                    switch attachment?.content {
                    case nil:
                        Text("无法生成分享文件，请重试。")
                            .accessibilityIdentifier("share-copy-error")
                    case .milestone(let combo, let storeCopy):
                        HStack {
                            Text("手动连击")
                            Text(verbatim: "×\(combo)")
                        }
                        .font(.headline)
                        .accessibilityElement(children: .combine)
                        Text("只分享连击图，不含作品图片或短句。")
                        if !storeCopy {
                            Text("此版本不显示下载二维码。").font(.footnote)
                                .accessibilityIdentifier("share-no-code")
                        }
                    case .work(let file):
                        workDetails(file)
                    case .video:
                        Text("视频可能包含作品图片、已揭晓的短句和音效，请先播放检查。")
                            .accessibilityIdentifier("share-video-warning")
                        VideoPlayer(player: player)
                            .frame(height: 360)
                            .onAppear { player = AVPlayer(url: draft.id) }
                            .onDisappear { player?.pause(); player = nil }
                    }
                    if let image = attachment?.image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 380, maxHeight: 440)
                            .accessibilityIdentifier("share-image")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            if let attachment {
                Group {
                    if let snapshot = attachment.snapshot {
                        ShareLink(item: snapshot, preview: SharePreview(Text(verbatim: "CrunchSquish.squish"))) {
                            shareLabel
                        }
                    } else if case .work = attachment.content {
                        Text("无法生成分享文件，请重试。")
                    } else {
                        ShareLink(item: attachment.id) { shareLabel }
                    }
                }
                .id(attachment.id)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("share-confirm")
            } else {
                Button("重试") { selection.select(selection.omitNote) }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("share-retry")
            }
        }
        .padding(20)
        .frame(maxWidth: 560)
        .preferredColorScheme(.light)
        .tint(accent)
        .onChange(of: phase) { _, next in
            if next == .active { selection.select(selection.omitNote) }
        }
    }

    private var shareLabel: some View {
        Label("继续分享", systemImage: "square.and.arrow.up")
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 32)
    }

    @ViewBuilder
    private func workDetails(_ file: SquishFile) -> some View {
        HStack {
            if let index = file.toy {
                Text(LocalizedStringKey(Art.toys[index]))
            } else {
                Text(LocalizedStringKey(file.drawn == true ? "手绘作品" : "我的照片"))
            }
            Image(systemName: "circle.fill").font(.system(size: 4)).accessibilityHidden(true)
            Text(LocalizedStringKey(Flavor.all[file.flavor].name))
            if let under = file.under {
                Image(systemName: "square.2.layers.3d.bottom.filled")
                Text(LocalizedStringKey(Flavor.all[under].name))
            }
        }
        .font(.headline)
        Text(".squish 文件包含作品图片（PNG）、造型和口味。图片可能保留照片背景，请先检查。")
            .accessibilityIdentifier("share-file-warning")
        if file.note?.isEmpty == false {
            Text("包含明文短句。打开文件就能读到，无需捏开。")
                .font(.body.bold()).foregroundStyle(accent)
                .accessibilityIdentifier("share-plaintext")
        } else {
            Text("文件不含短句。").accessibilityIdentifier("share-no-note")
        }
    }
}
