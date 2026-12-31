import SwiftUI

struct GiftSummary: Equatable {
    let flavor: Int
    let under: Int?
    let hasNote: Bool
}

struct PreparedGift {
    enum Subject {
        case toy(Int)
        case handmade(Wax.Made, drawn: Bool)
    }

    let summary: GiftSummary
    let subject: Subject
    let note: String

    init?(_ bytes: Data?) {
        guard !Task.isCancelled, let bytes, let (file, image) = SquishFile.checked(data: bytes),
              !Task.isCancelled else { return nil }
        if let index = file.toy {
            subject = .toy(index)
        } else {
            let made = Wax.make(image)
            guard !Task.isCancelled, AlphaMask(image: made.coat).alpha.contains(where: { $0 > 60 }) else { return nil }
            subject = .handmade(made, drawn: file.drawn == true)
        }
        note = file.note ?? ""
        summary = GiftSummary(flavor: file.flavor, under: file.under, hasNote: !note.isEmpty)
    }
}

actor GiftDecoder {
    static let shared = GiftDecoder()

    func decode(_ bytes: Data?) -> PreparedGift? {
        PreparedGift(bytes)
    }
}

struct PendingGift: Identifiable {
    let id = UUID()
    var gift: PreparedGift?
    var rejectedAnother = false
}

struct GiftPrompt: View {
    let summary: GiftSummary?
    let hasClip: Bool
    let rejectedAnother: Bool
    let ink: Color
    let accent: Color
    let cancel: () -> Void
    let accept: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black.opacity(0.48).ignoresSafeArea()
            ViewThatFits(in: .vertical) {
                card
                ScrollView { card }
            }
            .frame(maxWidth: 410)
            .background(Color(red: 1, green: 0.98, blue: 0.95), in: RoundedRectangle(cornerRadius: 28))
            .shadow(color: .black.opacity(0.18), radius: 22, y: 8)
            .padding(18)
        }
        .foregroundStyle(ink)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, cancel)
    }

    private var card: some View {
        VStack(spacing: 15) {
            Image(systemName: "gift.fill")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 68, height: 68)
                .background(accent.opacity(0.1), in: Circle())
                .symbolEffect(.bounce, options: .nonRepeating, value: !reduceMotion && summary != nil)
                .accessibilityHidden(true)
            if let summary {
                Text("收到一个捏捏").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                VStack(spacing: 6) {
                    Text(LocalizedStringKey(Flavor.all[summary.flavor].name))
                    if let under = summary.under {
                        Label(LocalizedStringKey(Flavor.all[under].name), systemImage: "square.2.layers.3d.bottom.filled")
                    }
                    if summary.hasNote {
                        Label("里面藏着一句话", systemImage: "envelope.fill")
                            .accessibilityIdentifier("gift-sealed")
                    }
                }
                .font(.headline).foregroundStyle(accent)
                Text("打开后会替换当前作品，捏碎进度也会重置。")
                if hasClip {
                    Text("刚录的视频入口也会消失。想保留视频，请先取消并保存。")
                        .font(.callout.bold()).foregroundStyle(accent)
                        .accessibilityIdentifier("gift-clip-warning")
                }
            } else {
                ProgressView("正在检查捏捏…").tint(accent)
            }
            if rejectedAnother {
                Text("另一份文件没有打开，请稍后重新打开它。")
                    .font(.callout.bold()).foregroundStyle(accent)
                    .accessibilityIdentifier("gift-deferred")
            }
            if summary != nil {
                Button(role: .destructive, action: accept) {
                    Text("打开并替换").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.white)
                .accessibilityIdentifier("gift-accept")
            }
            Button(role: .cancel, action: cancel) {
                Text("取消").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("gift-cancel")
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
    }
}
