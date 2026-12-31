import SwiftUI

struct ProSheet: View {
    @ObservedObject var store: ProStore
    let featuredToy: Int
    let look: Look
    let ink: Color
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingRetry = false

    private var owned: Bool { store.access == .owned }
    private var tint: Color {
        switch look {
        case .shop: return Shop.cream
        case .crystal: return Crystal.lavender
        case .table: return Color(red: 1, green: 0.91, blue: 0.93)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("高级版", systemImage: "crown.fill")
                    .font(.title2.bold())
                    .foregroundStyle(accent)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .background(.white, in: Circle())
                }
                .accessibilityLabel(Text("关闭"))
                .accessibilityIdentifier("pro-close")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            ScrollView {
                VStack(spacing: 18) {
                    previews
                    if owned {
                        Text("全部 \(Art.toys.count) 款造型已解锁")
                            .font(.title2.bold())
                    } else {
                        Text("一次买断，解锁另外 \(ProCatalog.extraCount) 款造型，无需订阅")
                            .font(.title2.bold())
                    }
                    Text("\(ProCatalog.free.count) 款造型、全部口味和三个场景永久免费。自由捏、拍照、相册、手绘、导入和分享也都免费。")
                        .accessibilityIdentifier("pro-free-info")

                    if let status {
                        status
                            .font(.callout.bold())
                            .foregroundStyle(accent)
                            .accessibilityIdentifier("pro-status")
                    }
                    if !owned { purchase }
                    Button { Task { await store.restore() } } label: {
                        if store.checkout.pending {
                            Text("重新核查并恢复购买", tableName: "ProPurchase")
                        } else {
                            Text("恢复购买")
                        }
                    }
                    .font(.headline)
                    .foregroundStyle(accent)
                    .frame(minHeight: 44)
                    .disabled(!store.canRestore)
                    .accessibilityIdentifier("pro-restore")
                    if store.checkout.notice == .approvalUnknown {
                        retryRequest
                    }
                    Text("离线时可使用本机已验证的购买记录。若未解锁，请联网后恢复购买。")
                        .font(.footnote)
                }
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
            Button { dismiss() } label: {
                Group {
                    if owned { Text("继续捏") } else { Text("继续免费玩") }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(.white, in: Capsule())
                .overlay(Capsule().strokeBorder(accent.opacity(0.35), lineWidth: 1.5))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .accessibilityIdentifier("pro-continue")
        }
        .foregroundStyle(ink)
        .background(LinearGradient(colors: [tint, .white, tint.opacity(0.5)], startPoint: .top, endPoint: .bottom))
        .preferredColorScheme(.light)
        .task(id: owned) { if !owned { await store.loadProduct() } }
    }

    private var retryRequest: some View {
        Button { confirmingRetry = true } label: {
            Text("重新购买…", tableName: "ProPurchase")
                .frame(minHeight: 44)
        }
        .foregroundStyle(accent)
        .accessibilityIdentifier("pro-retry-request")
        .alert(Text("原申请已结束吗？", tableName: "ProPurchase"), isPresented: $confirmingRetry) {
            Button(role: .cancel) { } label: {
                Text("继续等待", tableName: "ProPurchase")
            }
            Button { store.confirmRequestEnded() } label: {
                Text("已确认结束", tableName: "ProPurchase")
            }
        } message: {
            Text("请先与家长确认，以免重复申请。确认后仍需点按买断按钮才会发起购买。", tableName: "ProPurchase")
        }
    }

    private var previews: some View {
        let others = [27, 12, 58].filter { $0 != featuredToy }
        return HStack(spacing: 4) {
            ForEach([others[0], featuredToy, others[1]], id: \.self) { index in
                Image(Art.thumbnail(index))
                    .resizable()
                    .scaledToFit()
                    .sticker(look == .shop)
                    .frame(maxWidth: index == featuredToy ? 120 : 84)
            }
        }
        .frame(height: 120)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var purchase: some View {
        if store.access == .checking || store.loadingPrice {
            ProgressView("正在查询商店…")
        } else if let price = store.displayPrice {
            Button { Task { await store.buy() } } label: {
                Text("买断 · \(price)")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
                    .background(accent, in: Capsule())
            }
            .disabled(!store.canBuy)
            .opacity(store.canBuy ? 1 : 0.55)
            .accessibilityIdentifier("pro-buy")
        } else {
            Text("暂时无法加载价格，请检查网络后重试。")
                .font(.callout)
            Button("重新加载价格") { Task { await store.loadProduct() } }
                .font(.headline)
                .foregroundStyle(accent)
                .frame(minHeight: 44)
                .accessibilityIdentifier("pro-retry")
        }
    }

    private var status: Text? {
        switch store.checkout.action {
        case .buy: return Text("正在购买…")
        case .restore: return Text("正在恢复购买…")
        case nil: break
        }
        switch store.checkout.notice {
        case .cancelled: return Text("已取消操作。")
        case .purchaseFailed: return Text("购买未完成，请检查网络或恢复购买。")
        case .restoreFailed: return Text("恢复失败，请检查网络和 App Store 账户后重试。")
        case .notFound: return Text("此账户下没有可恢复的高级版。")
        case .restored: return Text("已恢复购买。")
        case .approvalUnknown:
            return Text("暂未查到有效购买，无法判断申请是否已结束。若仍在等待批准，请勿重新购买。", tableName: "ProPurchase")
        case nil: break
        }
        switch store.access {
        case .unverified: return Text("无法验证购买，暂未解锁。请联网后恢复购买。")
        case _ where store.checkout.pending: return Text("等待批准，批准后会自动解锁。期间可以继续免费玩。")
        case .revoked: return Text("购买已撤销，高级造型已重新锁定。")
        default: return nil
        }
    }
}
