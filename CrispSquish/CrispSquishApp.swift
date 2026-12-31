import Combine
import PhotosUI
import StoreKit
import SwiftUI

#if !ISOLATED_LOGIC
@main
#endif
struct CrispSquishApp: App {
    @StateObject private var model = SquishModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }
    }
}

struct Popup: Identifiable {
    let id: Int
    var points: Int
    var big: Bool
    let at: CGPoint
}

@MainActor
final class SquishModel: ObservableObject {
    let store = ProStore()
    @Published var remaining = 0
    @Published var total = 0
    @Published var flavor = 0
    private var exportedFile: ShareDraft?
    @Published var sharing: ShareDraft?
    @Published private(set) var incoming: PendingGift?
    private var giftWork: Task<Void, Never>?
    @Published private(set) var manualFinishes = 0
    @Published var foldable = false
    @Published var filming = false
    @Published var toy: Int? = 0
    private enum WorkOrigin { case initial, shelf, handmade, gift }
    private var origin = WorkOrigin.initial
    private var colourChosen = false
    @Published var drawn = false
    @Published var muted = UserDefaults.standard.bool(forKey: "muted")
    @Published var haptics = !UserDefaults.standard.bool(forKey: "noHaptics")
    @Published private(set) var note = ""
    private var noteFromFriend = false
    @Published var combo = 0
    private let scoreDefaults: UserDefaults
    @Published private(set) var best: Int
    var milestone: Int { combo > 0 ? combo : best }
    @Published var look = Look.saved {
        didSet {
            scene.look = look
            UserDefaults.standard.set(look.rawValue, forKey: "look")
        }
    }
    @Published var popups: [Popup] = []
    private var popupCount = 0
    private var lastPopup = Date.distantPast
    let scene = SquishScene(size: CGSize(width: 390, height: 844))
    private var lastAngle: CGFloat?
    private var shared = Art.toy(0)

    enum Fold { case closed, half, open }

    nonisolated static func pinch(degrees: CGFloat) -> CGFloat { min(1, max(0, (170 - degrees) / 110)) }

    func hinge(_ fold: Fold?, degrees: CGFloat = 180, demo: Bool = false) {
        guard incoming == nil else { lastAngle = nil; return }
        foldable = fold == .half || fold == .open
        let closing = lastAngle.map { degrees < $0 } ?? false
        lastAngle = fold == .half || fold == .open ? degrees : nil
        scene.squeeze(to: fold == .half ? Self.pinch(degrees: degrees) : 0, breaking: closing, demo: demo)
    }

    var revealed: Bool { !note.isEmpty && total > 0 && scene.laidBare }
    var sealed: Bool { noteFromFriend && !note.isEmpty && !revealed }

    func hide(_ words: String) {
        if origin == .initial { origin = .shelf }
        note = String(words.trimmingCharacters(in: .whitespacesAndNewlines).prefix(SquishFile.noteLimit))
        noteFromFriend = false
        exportedFile = nil
    }

    private func clearNote() {
        exportedFile = nil
        note = ""
        noteFromFriend = false
    }

    func setHaptics(_ on: Bool) {
        haptics = on
        scene.haptics = on
        UserDefaults.standard.set(!on, forKey: "noHaptics")
    }

    enum ShelfChoice: Equatable { case locked, unchanged, switched }

    @discardableResult
    func choose(toy index: Int) -> Bool {
        chooseFromShelf(toy: index) != .locked
    }

    func chooseFromShelf(toy index: Int, recorder: Recorder? = nil) -> ShelfChoice {
        guard store.access.allows(index) else { return .locked }
        if toy == index, origin != .gift {
            guard origin == .initial, !colourChosen, exportedFile == nil,
                  recorder?.clip == nil, recorder?.notice == nil else { return .unchanged }
        }
        if !colourChosen {
            flavor = index % Flavor.all.count
            scene.recoat(flavor: Flavor.all[flavor])
        }
        select(toy: index)
        recorder?.clearResult()
        return .switched
    }

    func select(toy index: Int) {
        guard Art.toys.indices.contains(index) else { return }
        clearNote()
        origin = .shelf
        toy = index
        drawn = false
        shared = Art.toy(index)
        scene.load(subject: shared, coat: Wax.coat(toy: index), jelly: Art.jelly(index), skin: Art.skin(index),
                   lies: Art.lies(index))
    }

    func toggleSound() {
        muted.toggle()
        scene.muted = muted
        UserDefaults.standard.set(muted, forKey: "muted")
    }

    init(scoreDefaults: UserDefaults = .standard) {
        self.scoreDefaults = scoreDefaults
        best = scoreDefaults.integer(forKey: "bestManualCombo")
        scene.onProgress = { [weak self] remaining, total in
            guard let self else { return }
            if self.origin == .initial { self.origin = .shelf }
            self.remaining = remaining
            self.total = total
        }
        scene.onCombo = { [weak self] count in
            guard let self else { return }
            self.combo = count
            if count > self.best {
                self.best = count
                self.scoreDefaults.set(count, forKey: "bestManualCombo")
            }
        }
        scene.onManualFinish = { [weak self] in self?.manualFinishes += 1 }
        scene.onBreak = { [weak self] points, shards, point in self?.popUp(points, big: shards >= 5, at: point) }
        (remaining, total) = scene.progress
        scene.muted = muted
        scene.haptics = haptics
        scene.look = look
    }

    private func popUp(_ points: Int, big: Bool, at point: CGPoint) {
        if let last = popups.indices.last, Date.now.timeIntervalSince(lastPopup) < 0.3 {
            popups[last].points += points
            popups[last].big = popups[last].big || big
            return
        }
        lastPopup = .now
        popupCount += 1
        let popup = Popup(id: popupCount, points: points, big: big, at: point)
        popups.append(popup)
        if popups.count > 8 { popups.removeFirst() }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.9))
            self?.popups.removeAll { $0.id == popup.id }
        }
    }

    var percent: Int {
        guard total > 0, remaining > 0 else { return 0 }
        return max(1, Int((Double(remaining) / Double(total) * 100).rounded()))
    }

    func pick(_ index: Int) {
        guard Flavor.all.indices.contains(index) else { return }
        colourChosen = true
        flavor = index
        scene.dip(Flavor.all[index])
        exportedFile = nil
    }

    func recoat() { scene.recoat() }

    func cancelFilm() { scene.endFilm() }

    func film(then done: @escaping () -> Void) {
        popups = []
        filming = true
        scene.film { [weak self] in
            self?.filming = false
            done()
        }
    }

    func use(_ made: Wax.Made, drawn: Bool = false) {
        clearNote()
        origin = .handmade
        toy = nil
        self.drawn = drawn
        shared = made.photo
        scene.load(subject: made.photo, coat: made.coat, cover: 0.66, jelly: drawn ? 1 : 0)
    }

    @discardableResult
    func open(_ url: URL) -> Bool {
        guard incoming == nil, sharing == nil, let gift = PreparedGift(SquishFile.bytes(at: url)) else { return false }
        apply(gift)
        return true
    }

    private var canReceive: Bool {
        sharing == nil && !filming && scene.handsOff && store.checkout.action == nil
    }

    func beginGift(blocked: Bool = false) -> UUID? {
        if incoming != nil {
            incoming?.rejectedAnother = true
            return nil
        }
        guard !blocked, canReceive else { return nil }
        let request = PendingGift()
        incoming = request
        return request.id
    }

    @discardableResult
    func receiveGift(blocked: Bool, read: () -> Data?, invalid: @escaping (Bool) -> Void) -> Task<Void, Never>? {
        guard let id = beginGift(blocked: blocked) else { return nil }
        let bytes = read()
        let work = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let gift = await GiftDecoder.shared.decode(bytes)
            guard !Task.isCancelled, let self, let request = self.incoming, request.id == id else { return }
            self.giftWork = nil
            self.finishGift(id, with: gift)
            if gift == nil { invalid(request.rejectedAnother) }
        }
        giftWork = work
        return work
    }

    func finishGift(_ id: UUID, with gift: PreparedGift?) {
        guard incoming?.id == id, incoming?.gift == nil else { return }
        guard let gift else { incoming = nil; return }
        incoming?.gift = gift
    }

    func cancelGift(_ id: UUID) {
        guard incoming?.id == id else { return }
        giftWork?.cancel()
        giftWork = nil
        incoming = nil
    }

    func acceptGift(_ id: UUID, recorder: Recorder) -> Bool {
        guard let request = incoming, request.id == id, let gift = request.gift,
              canReceive, !recorder.busy else { return false }
        apply(gift)
        recorder.clearResult()
        incoming = nil
        return true
    }

    private func apply(_ gift: PreparedGift) {
        colourChosen = true
        flavor = gift.summary.flavor
        scene.recoat(flavor: Flavor.all[flavor])
        switch gift.subject {
        case .toy(let index): select(toy: index)
        case .handmade(let made, let drawn): use(made, drawn: drawn)
        }
        origin = .gift
        if let under = gift.summary.under { scene.underlay(Flavor.all[under]) }
        note = gift.note
        noteFromFriend = true
    }

    var shareFile: URL? { shareDraft?.id }

    var shareDraft: ShareDraft? {
        let includesNote = !sealed && !note.isEmpty
        if let cached = exportedFile, cached.hasNote == includesNote {
            exportedFile = cached.validatedWork()
            return exportedFile
        }
        exportedFile = nil
        guard shared.size.width > 0, shared.size.height > 0,
              let png = Cutout.upright(shared, maxSide: 768).pngData() else { return nil }
        let file = SquishFile(flavor: flavor, png: png, note: includesNote ? note : nil,
                              toy: toy, drawn: drawn ? true : nil, under: scene.under?.id)
        exportedFile = ShareDraft.export(file)
        return exportedFile
    }
}

struct HingeSqueezer: ViewModifier {
    let model: SquishModel

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, new in
                guard let hinge = new.hinge else { return model.hinge(nil) }
                let fold: SquishModel.Fold = hinge.status == .partiallyOpen ? .half : hinge.status == .closed ? .closed : .open
                model.hinge(fold, degrees: CGFloat(hinge.angle.degrees))
            }
        } else {
            content
        }
    }
}

struct ContentView: View {
    private struct Offer: Identifiable {
        var toy = 12
        var introductory = false
        var id: Int { toy }
    }

    @ObservedObject var model: SquishModel
    @ObservedObject private var store: ProStore
    @State private var offer: Offer? = UserDefaults.standard.bool(forKey: "didExplainPro") ? nil : Offer(introductory: true)
    @StateObject private var recorder = Recorder()
    @State private var picked: PhotosPickerItem?
    @State private var browsing = false
    @State private var shooting = false
    @State private var sketching = false
    @State private var working = false
    @State private var writing = false
    @State private var draft = ""
    @State private var confirmRecording = false
    @State private var automatic = false
    @State private var issue: Issue?
    @State private var reviewTask: Task<Void, Never>?
    @State private var loadedExamples = false
    @Environment(\.requestReview) private var requestReview
    @Environment(\.openURL) private var openURL

    enum Issue: String, Identifiable {
        case invalidFile, invalidAndAnother, busy, share, camera, photo, mail
        var id: String { rawValue }

        static func rejectingGift(after current: Self?) -> Self {
            if current == .invalidFile { return .invalidAndAnother }
            return current ?? .busy
        }
    }
    private let contact = ""

    init(model: SquishModel) {
        self.model = model
        store = model.store
    }

    private var cocoa: Color { crystal ? Crystal.ink : Color(red: 0.23, green: 0.16, blue: 0.14) }
    private var berry: Color { crystal ? Crystal.violet : Color(red: 0.94, green: 0.31, blue: 0.48) }
    private var berryDark: Color { crystal ? Crystal.ink : Color(red: 0.69, green: 0.14, blue: 0.31) }

    @Environment(\.scenePhase) private var scenePhase

    @Environment(\.displayScale) private var displayScale
    @State private var wallpaper: Wallpaper?

    private var shop: Bool { model.look == .shop }
    private var crystal: Bool { model.look == .crystal }

    private var backdrop: String { UserDefaults.standard.string(forKey: "theme") == "stage" ? "bgStage" : model.look.backdrop }

    private var playArea: some View {
        let visibleClip = recorder.busy || model.filming || working ? nil : recorder.clip
        return ZStack {
            Color.clear
                .overlay { Image(backdrop).resizable().scaledToFill() }
                .clipped()
                .ignoresSafeArea()
            SquishView(scene: model.scene)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                topBar.opacity(model.filming ? 0 : 1)
                    .disabled(recorder.busy)
                HStack {
                    lookButton
                    Spacer()
                    if !model.revealed {
                        proButton
                        Spacer()
                    }
                    wallpaperButton
                }
                .padding(.horizontal, 12)
                .opacity(model.filming ? 0 : 1)
                .disabled(recorder.busy)
                Spacer(minLength: 0)
                if let visibleClip {
                    if let notice = recorder.notice { recordingNotice(notice) }
                    clipCard(visibleClip)
                }
                VStack(spacing: 10) {
                    flavors
                    tray
                }
                .background {
                    if shop { Shop.board.padding(.top, -10).ignoresSafeArea(edges: [.bottom, .horizontal]) }
                }
                .opacity(model.filming ? 0 : 1)
            }
            .allowsHitTesting(!model.filming)
            Color.clear
                .overlay { ForEach(model.popups) { PopupView(popup: $0).position($0.at) } }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if model.revealed {
                noteCard
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 84)
                    .transition(.scale(scale: 0.6, anchor: .top).combined(with: .opacity))
            }
            if model.filming && model.remaining * 2 > model.total { hook }
            if let notice = recorder.notice, visibleClip == nil {
                VStack {
                    Spacer()
                    recordingNotice(notice)
                }
                .padding(.bottom, model.filming ? 24 : 258)
                .allowsHitTesting(false)
            }
            if working { ProgressView().controlSize(.large) }
        }
        .animation(.spring(duration: 0.45, bounce: 0.4), value: model.revealed)
        .sensoryFeedback(.success, trigger: model.revealed) { _, now in now && model.haptics }
        .foregroundStyle(cocoa)
        .preferredColorScheme(.light)
        .statusBarHidden(model.filming)
    }

    var body: some View {
        playArea
        .disabled(model.incoming != nil)
        .allowsHitTesting(model.incoming == nil)
        .accessibilityHidden(model.incoming != nil)
        .overlay { giftOverlay }
        .alert("藏一句话", isPresented: $writing) {
            TextField("捏开才看得到", text: $draft)
            Button("藏进去") { recorder.clearResult(); model.hide(draft) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("捏开后显示。短句会以明文写入文件，可在分享预览里选择不带短句。")
        }
        .alert("录制前请确认", isPresented: $confirmRecording) {
            Button("开始录制") { beginRecording(automatic: automatic) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将录制应用画面，包括作品图片、揭晓的短句和已开启的音效。不录麦克风。")
        }
        .alert(item: Binding<Issue?>(get: { occupied || offer != nil ? nil : issue }, set: { issue = $0 }), content: issueAlert)
        .fullScreenCover(item: $model.sharing) { item in ShareSheet(draft: item, accent: berryDark).id(item.id) }
        .onChange(of: model.manualFinishes) { _, _ in considerReview() }
        .onChange(of: occupied || offer != nil || issue != nil) { _, busy in if busy { reviewTask?.cancel() } }
        .onChange(of: model.look) { _, _ in reviewTask?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIScreen.didConnectNotification))) { _ in
            reviewTask?.cancel()
            recorder.captureChanged(.current, filming: model.filming)
        }
        .onChange(of: recorder.notice) { _, notice in
            if notice == .blocked || notice == .failed { model.cancelFilm() }
        }
        .onDisappear {
            model.scene.setSoundActive(false)
            reviewTask?.cancel()
        }
        .onChange(of: scenePhase) { _, phase in
            model.scene.setSoundActive(phase == .active)
            if phase != .active { reviewTask?.cancel() }
            if phase == .background {
                model.cancelFilm()
                recorder.stop()
            }
            if phase == .active { Task { await store.refresh() } }
        }
        .onOpenURL { url in
            receive { SquishFile.bytes(at: url) }
        }
        .sheet(item: $offer, onDismiss: {
            UserDefaults.standard.set(true, forKey: "didExplainPro")
        }) { choice in
            ProSheet(store: store, featuredToy: choice.toy, look: model.look, ink: cocoa, accent: berryDark)
        }
        .modifier(HingeSqueezer(model: model))
        .onChange(of: picked) { _, item in load(item) }
        .fullScreenCover(item: $wallpaper) { picture in
            WallpaperPreview(picture: picture, haptics: model.haptics) { wallpaper = nil }
        }
        .fullScreenCover(isPresented: $sketching) {
            DrawPad { drawing in
                sketching = false
                if let drawing { dip(drawing) }
            }
        }
        .photosPicker(isPresented: $browsing, selection: $picked, matching: .images)
        .fullScreenCover(isPresented: $shooting) {
            Camera { image in
                shooting = false
                if let image { use(image) }
            }
            .ignoresSafeArea()
        }
        .onAppear {
            model.scene.setSoundActive(scenePhase == .active)
            store.start()
            guard !loadedExamples else { return }
            loadedExamples = true
            let arguments = CommandLine.arguments
            if let i = arguments.firstIndex(of: "-note-demo"), i + 1 < arguments.count { model.hide(arguments[i + 1]) }
            if let i = arguments.firstIndex(of: "-hinge-demo"), i + 1 < arguments.count, let degrees = Double(arguments[i + 1]) {
                model.hinge(.open)
                model.hinge(.half, degrees: CGFloat(degrees), demo: true)
            }
#if DEBUG
            if arguments.contains("-UITesting"), arguments.contains("-incoming-demo"),
               let png = Cutout.upright(Art.toy(1), maxSide: 256).pngData(),
               let bytes = try? JSONEncoder().encode(SquishFile(flavor: 3, png: png, note: "Sealed surprise", toy: 1, under: 2)) {
                receive { arguments.contains("-incoming-invalid") ? nil : bytes }
                if arguments.contains("-incoming-pair") { receive { nil } }
            }
            if let i = arguments.firstIndex(of: "-photo-demo"), i + 2 < arguments.count,
               let image = UIImage(contentsOfFile: arguments[i + 1]), let mask = UIImage(contentsOfFile: arguments[i + 2]),
               let subject = Cutout.lift(image, mask: mask) {
                model.use(Wax.make(subject))
            }
#endif
        }
    }


    private var occupied: Bool {
        model.incoming != nil || otherOperation
    }

    private var otherOperation: Bool {
        working || shooting || browsing || picked != nil || sketching || writing || wallpaper != nil ||
            model.sharing != nil || confirmRecording || model.filming || recorder.busy || store.checkout.action != nil
    }

    private func receive(_ read: () -> Data?) {
        let blocked = otherOperation || offer?.introductory == false || issue != nil
        let work = model.receiveGift(blocked: blocked, read: read) { another in
            issue = another ? .invalidAndAnother : .invalidFile
        }
        if work != nil { reviewTask?.cancel() }
        else if model.incoming == nil { issue = Issue.rejectingGift(after: issue) }
    }

    @ViewBuilder private var giftOverlay: some View {
        if let request = model.incoming, offer == nil, !otherOperation, scenePhase == .active {
            let id = request.id
            GiftPrompt(summary: request.gift?.summary, hasClip: recorder.clip != nil,
                       rejectedAnother: request.rejectedAnother, ink: cocoa, accent: berryDark,
                       cancel: { model.cancelGift(id) }, accept: {
                guard scenePhase == .active, offer == nil, !otherOperation,
                      model.acceptGift(id, recorder: recorder) else { return }
                draft = ""
            })
            .id(id)
        }
    }

    private func issueAlert(_ issue: Issue) -> Alert {
        switch issue {
        case .invalidFile:
            return Alert(title: Text("无法打开这个捏捏，原作品已保留。"))
        case .invalidAndAnother:
            return Alert(title: Text("无法打开这个捏捏，原作品已保留。"),
                         message: Text("另一份文件没有打开，请稍后重新打开它。"))
        case .busy:
            return Alert(title: Text("当前操作尚未结束，请稍后重新打开文件。"))
        case .share:
            return Alert(title: Text("无法生成分享文件，请重试。"))
        case .photo:
            return Alert(title: Text("无法读取这张照片，原作品已保留。"))
        case .camera:
            return Alert(title: Text("无法使用相机，可在设置中允许拍照。"),
                         primaryButton: .default(Text("从相册选")) { browsing = true },
                         secondaryButton: .cancel(Text("取消")))
        case .mail:
            return Alert(title: Text("意见反馈"), message: Text(verbatim: contact))
        }
    }

    private func preview(_ makeDraft: @autoclosure () -> ShareDraft?) {
        guard !occupied else { return }
        guard let item = makeDraft() else { issue = .share; return }
        model.sharing = item
    }

    private func askToRecord(automatic: Bool) {
        guard !occupied else { return }
        self.automatic = automatic
        if automatic && Recorder.previewRun {
            beginRecording(automatic: true)
        } else {
            confirmRecording = true
        }
    }

    private func beginRecording(automatic: Bool) {
        guard !working, !model.filming, !recorder.busy, scenePhase == .active else { return }
        if automatic {
            recorder.start { stop in model.film(then: stop) }
        } else {
            recorder.start()
        }
    }

    private var canReview: Bool {
        !occupied && offer == nil && issue == nil && recorder.clip == nil && recorder.notice == nil &&
            scenePhase == .active && model.remaining == 0 && model.total > 0 && model.scene.handsOff &&
            !UIScreen.main.isCaptured
    }

    private func considerReview() {
        reviewTask?.cancel()
        guard Distribution.isStoreCopy, canReview else { return }
        let cadence = ReviewCadence(defaults: .standard,
                                    version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        cadence.finishedRound()
        guard cadence.eligible(at: .now) else { return }
        let interaction = model.scene.interactionVersion
        reviewTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard !Task.isCancelled, interaction == model.scene.interactionVersion, canReview,
                  UIApplication.shared.applicationState == .active,
                  let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                      .first(where: { $0.activationState == .foregroundActive })?.keyWindow,
                  window.rootViewController?.presentedViewController == nil,
                  cadence.eligible(at: .now) else { return }
            cadence.recordRequest(at: .now)
            requestReview()
        }
    }


    private var wallpaperButton: some View {
        Button {
            guard let back = UIImage(named: backdrop), let toy = model.scene.takePicture?(displayScale) else { return }
            wallpaper = Wallpaper(image: Wallpaper.compose(backdrop: back, toy: toy, screen: model.scene.size, scale: displayScale))
        } label: {
            VStack(spacing: 1) {
                Image(systemName: "photo.on.rectangle.angled")
                Text("壁纸").font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 6)
            }
            .frame(width: 52, height: 52)
            .background { candy(Circle(), fill: .white) }
        }
        .accessibilityIdentifier("wallpaper")
    }

    private var lookButton: some View {
        Button { model.look = model.look.next } label: {
            VStack(spacing: 1) {
                Image(systemName: model.look.nextSymbol)
                Text("换景").font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 6)
            }
            .frame(width: 52, height: 52)
            .background { candy(Circle(), fill: .white) }
        }
        .accessibilityLabel(Text("换个场景"))
        .accessibilityIdentifier("look")
#if DEBUG
        .accessibilityValue(Text(verbatim: SquishMetalView.pilot ? "\(model.look.rawValue)/\(backdrop)" : ""))
#endif
    }


    private var proButton: some View {
        Button { offer = Offer() } label: {
            Label("高级版", systemImage: store.access == .owned ? "checkmark.seal.fill" : "crown.fill")
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(berryDark)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background { candy(Capsule(), fill: .white) }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityHint(Text("查看高级版和恢复购买"))
        .accessibilityIdentifier("pro")
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            comboBadge
            VStack(spacing: 6) {
                status
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                shellBar
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background { candy(Capsule(), fill: .white) }
            soundMenu
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private var comboBadge: some View {
        Button { preview(.milestone(model.milestone)) } label: {
            comboFace
        }
        .buttonStyle(.plain)
        .disabled(model.milestone == 0 || working)
        .accessibilityHint(Text("预览并分享手动连击图"))
        .accessibilityIdentifier("combo")
    }

    private var comboFace: some View {
        VStack(spacing: 0) {
            if model.combo == 0 && model.best == 0 {
                Image(systemName: "hand.tap.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(berry)
            } else {
                Text(LocalizedStringKey(model.combo > 0 ? "连击" : "最高"))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(berryDark)
                Text(verbatim: "×\(model.milestone)")
                    .font(.title3.weight(.heavy))
                    .monospacedDigit()
                    .foregroundStyle(berry)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(width: 60, height: 60)
        .background { candy(Circle(), fill: .white) }
        .overlay(alignment: .bottomTrailing) {
            if model.milestone > 0 {
                Image(systemName: "square.and.arrow.up")
                    .font(.caption2.bold()).foregroundStyle(.white)
                    .frame(width: 20, height: 20).background(berryDark, in: Circle())
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var shellBar: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(cocoa.opacity(0.10))
                Capsule().fill(berry.opacity(0.85))
                    .frame(width: model.total > 0 ? space.size.width * CGFloat(model.remaining) / CGFloat(model.total) : 0)
            }
        }
        .frame(height: 9)
        .accessibilityHidden(true)
    }

    private var soundMenu: some View {
        Menu {
            Toggle("声音", isOn: Binding(get: { !model.muted }, set: { _ in reviewTask?.cancel(); model.toggleSound() }))
            Toggle("震动", isOn: Binding(get: { model.haptics }, set: { reviewTask?.cancel(); model.setHaptics($0) }))
            Button {
                reviewTask?.cancel()
                guard let url = URL(string: "mailto:\(contact)") else { issue = .mail; return }
                openURL(url) { accepted in if !accepted { issue = .mail } }
            } label: {
                Label("意见反馈", systemImage: "envelope")
            }
            .accessibilityIdentifier("feedback")
        } label: {
            Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .frame(width: 52, height: 52)
                .background { candy(Circle(), fill: .white) }
        }
        .accessibilityLabel(Text("声音和震动"))
        .accessibilityIdentifier("sound")
    }

    private var status: some View {
        Group {
            if model.remaining == model.total {
                if model.scene.hasDamage {
                    Text("换口味会重新裹一层")
                } else if model.scene.under != nil {
                    Text("裹了两层，捏开还有一层")
                } else if model.foldable {
                    Text("合上手机夹一下，也能用手指捏")
                } else {
                    Text("按住、划动，把脆皮捏碎")
                }
            } else if model.remaining == 0 {
                Text("全捏碎啦！再裹一次？")
            } else {
                Text("还剩 \(model.percent)% · 换味会重裹")
            }
        }
        .accessibilityIdentifier("status")
    }

    private var noteCard: some View {
        VStack(spacing: 8) {
            Text("藏在里面的话")
                .font(.footnote)
                .opacity(0.6)
            Text(model.note)
                .font(.title.weight(.heavy))
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("note-text")
        }
        .padding(24)
        .frame(maxWidth: 248)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
        .padding(.horizontal, 64)
        .allowsHitTesting(false)
    }


    private var flavors: some View {
        HStack(spacing: 8) {
            filmButton
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) { ForEach(Flavor.all) { swatch($0).id($0.id) } }
                        .padding(.horizontal, 10)
                }
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                                           .init(color: .black, location: 0.95), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                }
                .accessibilityIdentifier("flavors")
                .onChange(of: model.flavor) { _, id in withAnimation { proxy.scrollTo(id) } }
            }
            recoatButton
        }
        .padding(.horizontal, 14)
        .frame(height: 64)
        .disabled(recorder.busy)
    }

    private func swatch(_ flavor: Flavor) -> some View {
        Button { recorder.clearResult(); model.pick(flavor.id) } label: {
            Image("shell\(flavor.id)")
                .resizable()
                .scaledToFill()
                .frame(width: 44, height: 44)
                .clipShape(Circle())
                .overlay(alignment: .topLeading) {
                    Capsule().fill(.white.opacity(0.7)).frame(width: 15, height: 8).rotationEffect(.degrees(-32)).offset(x: 7, y: 8)
                }
                .padding(4)
                .background(Circle().fill(.white.opacity(shop || model.flavor == flavor.id ? 1 : 0.4)))
                .overlay(Circle().strokeBorder(berryDark.opacity(0.85), lineWidth: shop && model.flavor == flavor.id ? 2.5 : 0))
                .overlay(Circle().strokeBorder(Crystal.rim, lineWidth: crystal && model.flavor == flavor.id ? 3 : 0))
                .shadow(color: .black.opacity(0.25), radius: 4, y: 3)
        }
        .accessibilityLabel(Text(LocalizedStringKey(flavor.name)))
        .accessibilityHint(model.scene.hasDamage ? Text("换口味会重新裹一层") : Text(verbatim: ""))
        .accessibilityIdentifier("flavor-\(flavor.id)")
#if DEBUG
        .accessibilityAddTraits(SquishMetalView.pilot && model.flavor == flavor.id ? .isSelected : [])
#endif
    }

    private var recoatButton: some View {
        Button { recorder.clearResult(); model.recoat() } label: {
            VStack(spacing: 1) {
                Image(systemName: "arrow.clockwise").font(.headline)
                Text("再裹").font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(berryDark)
            .frame(width: 52, height: 52)
            .background { candy(Circle(), fill: .white) }
        }
        .accessibilityLabel(Text("重新裹好，恢复原来的层数"))
        .accessibilityIdentifier("recoat")
    }

    private var filmButton: some View {
        Button { askToRecord(automatic: true) } label: {
            VStack(spacing: 1) {
                Image(systemName: "film").font(.headline)
                Text("出片").font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(berryDark)
            .frame(width: 52, height: 52)
            .background { candy(Circle(), fill: .white) }
        }
        .accessibilityLabel(Text("自动捏一遍并录成视频"))
        .accessibilityIdentifier("film")
        .disabled(working)
    }

    private var hook: some View {
        VStack {
            Text(LocalizedStringKey(model.toy == nil && !model.drawn ? "猜猜里面是谁？" : "猜猜里面是什么？"))
                .font(.title.weight(.heavy))
                .foregroundStyle(berryDark)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(Color.white, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .allowsHitTesting(false)
    }

    private var tray: some View {
        VStack(spacing: 10) {
            shelf
            actions
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background {
            if !shop {
                LinearGradient(colors: [.white.opacity(0), crystal ? Crystal.lavender.opacity(0.75) : .white.opacity(0.5)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: [.bottom, .horizontal])
            }
        }
    }

    private var shelf: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                Button { browsing = true } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "photo.on.rectangle").font(.title2)
                        Text("我的照片").font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .foregroundStyle(berryDark)
                    .padding(4)
                    .frame(width: 74, height: 74)
                    .background { candy(RoundedRectangle(cornerRadius: 20), fill: .white) }
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(berry, style: StrokeStyle(lineWidth: 2.5, dash: model.toy == nil && !model.drawn ? [] : [6, 5])))
                }
                .accessibilityAddTraits(model.toy == nil && !model.drawn ? .isSelected : [])
                .accessibilityIdentifier("photo")
                if Camera.available {
                    Button {
                        working = true
                        Task { @MainActor in
                            let allowed = await Camera.requestAccess()
                            working = false
                            if allowed { shooting = true } else { issue = .camera }
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "camera.fill").font(.title2)
                            Text("拍一张").font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .foregroundStyle(berryDark)
                        .frame(width: 74, height: 74)
                        .background { candy(RoundedRectangle(cornerRadius: 20), fill: .white) }
                    }
                    .accessibilityIdentifier("camera")
                }
                Button { sketching = true } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "scribble.variable").font(.title2)
                        Text("画一个").font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .foregroundStyle(berryDark)
                    .padding(4)
                    .frame(width: 74, height: 74)
                    .background { candy(RoundedRectangle(cornerRadius: 20), fill: .white) }
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(berry, style: StrokeStyle(lineWidth: 2.5, dash: model.drawn ? [] : [6, 5])))
                }
                .accessibilityIdentifier("draw")
                ForEach(Array(Art.toys.enumerated()), id: \.offset) { index, name in
                    let locked = !store.access.allows(index)
                    Button {
                        switch model.chooseFromShelf(toy: index, recorder: recorder) {
                        case .locked: offer = Offer(toy: index)
                        case .unchanged: break
                        case .switched: draft = ""
                        }
                    } label: {
                        Image(Art.thumbnail(index))
                            .resizable()
                            .scaledToFit()
                            .sticker(shop)
                            .padding(shop ? 6 : 0)
                            .frame(width: 74, height: 74)
                            .background {
                                if !shop {
                                    candy(RoundedRectangle(cornerRadius: 20), fill: .white)
                                } else if model.toy == index {
                                    Circle().fill(Shop.cream)
                                }
                            }
                            .overlay {
                                if model.toy == index {
                                    RoundedRectangle(cornerRadius: shop ? 37 : 20).strokeBorder(berry, lineWidth: 3)
                                }
                            }
                            .overlay(alignment: .bottomTrailing) {
                                if locked {
                                    Image(systemName: "lock.fill")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                        .frame(width: 24, height: 24)
                                        .background(berryDark, in: Circle())
                                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                                        .accessibilityHidden(true)
                                }
                            }
                    }
                    .accessibilityLabel(Text(LocalizedStringKey(name)))
                    .accessibilityValue(locked ? Text("已锁定，需高级版") : Text(verbatim: ""))
                    .accessibilityAddTraits(model.toy == index ? .isSelected : [])
                    .accessibilityIdentifier("toy-\(index)")
                }
            }
            .padding(.horizontal, shop ? 6 : 14)
            .padding(.vertical, 2)
        }
        .frame(height: 78)
        .padding(.vertical, shop ? 4 : 0)
        .clipShape(RoundedRectangle(cornerRadius: shop ? 18 : 0))
        .background { if shop { Shop.cabinet } }
        .accessibilityIdentifier("toys")
        .padding(.horizontal, shop ? 10 : 0)
        .disabled(working || recorder.busy)
    }

    private var actions: some View {
        HStack(spacing: shop ? 8 : 12) {
            Button { draft = model.note; writing = true } label: {
                let symbol = model.sealed ? "lock.fill" : "square.and.pencil"
                let title: LocalizedStringKey = model.sealed ? "捏开看" : model.note.isEmpty ? "藏句话" : "已藏好"
                if shop { candyKey("btnCandy", symbol, title, width: 100) } else { sideKey(symbol, title) }
            }
            .disabled(model.sealed || recorder.busy || working)
            .accessibilityIdentifier("note")
            Button {
                if recorder.recording { recorder.stop() } else { askToRecord(automatic: false) }
            } label: {
                let title = LocalizedStringKey(recorder.recording ? "停止录制" : "录一段")
                let symbol = recorder.recording ? "stop.fill" : "video.fill"
                let wide: Font = shop ? .title3 : .title2
                let ink: Color = shop || crystal ? .white : recorder.recording ? .red : berryDark
                ViewThatFits(in: .horizontal) {
                    Label(title, systemImage: symbol)
                        .font(wide.weight(.bold))
                    VStack(spacing: 1) {
                        Image(systemName: symbol)
                        Text(title)
                    }
                    .font(.subheadline.weight(.bold))
                }
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(ink)
                    .shadow(color: shop || crystal ? cocoa.opacity(0.5) : .clear, radius: 1, y: 1)
                    .padding(.horizontal, shop ? 16 : 0)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background {
                        if shop {
                            Image("btnRecord").resizable()
                        } else if crystal {
                            Crystal.jelly
                        } else {
                            candy(Capsule(), fill: .white)
                        }
                    }
            }
            .disabled(working || (recorder.busy && !recorder.recording))
            .accessibilityIdentifier("record")
            Button { preview(model.shareDraft) } label: {
                if shop { candyKey("btnCaramel", "paperplane.fill", "发给朋友", width: 88, inset: 10) } else { sideKey("paperplane.fill", "发给朋友") }
            }
            .disabled(working || recorder.busy)
            .accessibilityIdentifier("send")
        }
        .padding(.horizontal, 14)
    }


    @ViewBuilder
    private func candy(_ shape: some Shape, fill: Color) -> some View {
        if shop {
            shape.fill(LinearGradient(colors: [fill, Shop.cream], startPoint: .top, endPoint: .bottom))
                .overlay { shape.stroke(Shop.gold, lineWidth: 2.5) }
                .shadow(color: cocoa.opacity(0.22), radius: 4, y: 3)
        } else if crystal {
            shape.fill(.ultraThinMaterial)
                .overlay { shape.fill(LinearGradient(colors: [fill.opacity(0.65), Crystal.lavender.opacity(0.55)],
                                                     startPoint: .top, endPoint: .bottom)) }
                .overlay { shape.stroke(Crystal.rim, lineWidth: 2) }
                .shadow(color: Crystal.violet.opacity(0.28), radius: 8, y: 4)
        } else {
            shape.fill(.ultraThinMaterial)
                .overlay { shape.fill(fill.opacity(0.5)) }
                .overlay { shape.stroke(Color.white.opacity(0.9), lineWidth: 1.5) }
                .shadow(color: cocoa.opacity(0.12), radius: 8, y: 4)
        }
    }

    private func candyKey(_ picture: String, _ symbol: String, _ title: LocalizedStringKey, width: CGFloat,
                          inset: CGFloat = 18) -> some View {
        VStack(spacing: 1) {
            Image(systemName: symbol).font(.subheadline.weight(.heavy))
            Text(title).font(.caption.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.5)
        }
        .foregroundStyle(.white)
        .shadow(color: cocoa.opacity(0.6), radius: 1, y: 1)
        .padding(.horizontal, inset)
        .frame(width: width, height: 58)
        .background { Image(picture).resizable() }
    }

    private func sideKey(_ symbol: String, _ title: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.title3)
            Text(title).font(.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 4)
        .foregroundStyle(cocoa)
        .frame(width: 84, height: 58)
        .background { candy(Capsule(), fill: .white) }
    }

    private func pill(_ title: LocalizedStringKey, hot: Bool = false) -> some View {
        Text(title)
            .font(.subheadline.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .foregroundStyle(hot ? Color.white : cocoa)
            .background(hot ? berry : Color.white, in: Capsule())
            .shadow(color: .black.opacity(0.14), radius: 6, y: 3)
    }

    private func recordingNotice(_ notice: Recorder.Notice) -> some View {
        Group {
            switch notice {
            case .rehearsal:
                Text("仅预演，未生成视频").accessibilityIdentifier("preview-only")
            case .blocked:
                Text("请先停止其他录屏或投屏，再试一次。").accessibilityIdentifier("capture-blocked")
            case .failed:
                Text("录制未完成，未生成视频。").accessibilityIdentifier("recording-failed")
            }
        }
        .font(.subheadline.bold())
        .multilineTextAlignment(.center)
        .padding(.vertical, 9).padding(.horizontal, 16)
        .background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .allowsHitTesting(false)
    }

    private func clipCard(_ clip: URL) -> some View {
        HStack(spacing: 12) {
            Button {
                guard recorder.clip == clip, !recorder.busy, !working, !model.filming else { return }
                preview(.video(clip))
            } label: { pill(recorder.notice == nil ? "分享视频" : "分享上一段", hot: true) }
                .id(clip)
                .accessibilityIdentifier("share-clip")
            Button {
                guard recorder.clip == clip, !recorder.busy, !working, !model.filming else { return }
                recorder.clearResult()
            } label: { pill("关闭") }
        }
    }

    private func load(_ item: PhotosPickerItem?) {
        guard let item else { return }
        working = true
        Task { @MainActor in
            defer { picked = nil }
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                working = false
                issue = .photo
                return
            }
            use(image)
        }
    }

    private func dip(_ drawing: UIImage) {
        working = true
        Task { @MainActor in
            let made = await Task.detached(priority: .userInitiated) { Wax.make(drawing) }.value
            recorder.clearResult()
            draft = ""
            model.use(made, drawn: true)
            working = false
        }
    }

    private func use(_ image: UIImage) {
        working = true
        Task { @MainActor in
            let made = await Task.detached(priority: .userInitiated) { Wax.make(Cutout.prepare(image)) }.value
            recorder.clearResult()
            draft = ""
            model.use(made)
            working = false
        }
    }
}

struct PopupView: View {
    let popup: Popup
    @State private var rising = false
    @State private var gone = false

    var body: some View {
        let ink = popup.big ? Color(red: 0.62, green: 0.2, blue: 0.02) : Color(red: 0.69, green: 0.14, blue: 0.31)
        return VStack(spacing: -4) {
            if popup.big { Text("暴击！").font(.system(size: 34, weight: .black, design: .rounded)) }
            Text(verbatim: "+\(popup.points)")
                .font(.system(size: popup.big ? 30 : 22, weight: .heavy, design: .rounded))
                .monospacedDigit()
        }
        .foregroundStyle(popup.big ? Color(red: 1, green: 0.82, blue: 0.18) : .white)
        .shadow(color: ink, radius: 0, x: 1.5, y: 1.5)
        .shadow(color: ink, radius: 0, x: -1.5, y: -1.5)
        .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
        .fixedSize()
        .scaleEffect(rising ? 1 : 0.4)
        .offset(y: rising ? -70 : 0)
        .opacity(gone ? 0 : 1)
        .onAppear {
            withAnimation(.spring(duration: 0.45, bounce: 0.55)) { rising = true }
            withAnimation(.easeIn(duration: 0.3).delay(0.55)) { gone = true }
        }
    }
}
