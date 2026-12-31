import SwiftUI

struct DrawPad: View {
    let done: (UIImage?) -> Void

    init(done: @escaping (UIImage?) -> Void) {
        self.done = done
    }

    static let colors: [UIColor] = [
        UIColor(red: 1.00, green: 0.66, blue: 0.75, alpha: 1), UIColor(red: 1.00, green: 0.83, blue: 0.42, alpha: 1),
        UIColor(red: 0.69, green: 0.88, blue: 0.62, alpha: 1), UIColor(red: 0.64, green: 0.83, blue: 1.00, alpha: 1),
        UIColor(red: 0.80, green: 0.72, blue: 0.98, alpha: 1), UIColor(red: 0.98, green: 0.90, blue: 0.80, alpha: 1),
        UIColor(red: 0.72, green: 0.50, blue: 0.36, alpha: 1),
    ]

    @State private var strokes: [[CGPoint]] = []
    @State private var start: CGPoint?
    @State private var color = 0
    @State private var face = true

    private let cocoa = Color(red: 0.23, green: 0.16, blue: 0.14)
    private let berry = Color(red: 0.94, green: 0.31, blue: 0.48)
    private let cream = Color(red: 1, green: 0.96, blue: 0.93)

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Button("取消") { done(nil) }.accessibilityIdentifier("draw-cancel")
                Spacer()
                Text("画一个捏捏").font(.headline)
                Spacer()
                Button("清掉") { strokes = [] }.disabled(strokes.isEmpty)
            }
            .font(.body.weight(.semibold))
            pad
            HStack(spacing: 10) {
                ForEach(Self.colors.indices, id: \.self) { index in
                    Button { color = index } label: {
                        Circle()
                            .fill(Color(uiColor: Self.colors[index]))
                            .frame(width: 34, height: 34)
                            .overlay(Circle().strokeBorder(.white, lineWidth: color == index ? 4 : 0))
                            .shadow(color: .black.opacity(color == index ? 0.35 : 0.15), radius: 4, y: 2)
                    }
                    .accessibilityIdentifier("color-\(index)")
                }
            }
            Toggle("加个表情", isOn: $face)
                .font(.body.weight(.bold))
                .fixedSize()
                .tint(berry)
            Spacer(minLength: 0)
            Button {
                if let image = Art.drawing(strokes, color: Self.colors[color], face: face) { done(image) }
            } label: {
                Text("做成捏捏")
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(berry, in: Capsule())
            }
            .disabled(!Art.drawingFits(strokes))
            .opacity(Art.drawingFits(strokes) ? 1 : 0.4)
            .accessibilityIdentifier("draw-done")
        }
        .frame(maxWidth: 520)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cream.ignoresSafeArea())
        .foregroundStyle(cocoa)
        .preferredColorScheme(.light)
    }

    private var pad: some View {
        GeometryReader { geometry in
            let side = geometry.size.width
            ZStack {
                RoundedRectangle(cornerRadius: 28).fill(.white)
                RoundedRectangle(cornerRadius: 28)
                    .strokeBorder(berry.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                if strokes.isEmpty {
                    Text("用手指画个形状，圈起来就行")
                        .font(.body.weight(.bold))
                        .foregroundStyle(cocoa.opacity(0.45))
                        .multilineTextAlignment(.center)
                        .padding(24)
                }
                Canvas { context, size in
                    let tint = GraphicsContext.Shading.color(Color(uiColor: Self.colors[color]))
                    let brush = StrokeStyle(lineWidth: Art.brush * size.width, lineCap: .round, lineJoin: .round)
                    for stroke in strokes {
                        var path = Path()
                        path.addLines(stroke.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
                        path.closeSubpath()
                        context.fill(path, with: tint)
                        context.stroke(path, with: tint, style: brush)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 28))
                if !strokes.isEmpty && !Art.drawingFits(strokes) {
                    Text("再画大一点，宽或高至少达到画板的五分之一")
                        .font(.subheadline.bold())
                        .multilineTextAlignment(.center)
                        .padding(10)
                        .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 12))
                        .padding(12)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    func unit(_ p: CGPoint) -> CGPoint {
                        CGPoint(x: min(max(p.x / side, 0), 1), y: min(max(p.y / side, 0), 1))
                    }
                    if value.startLocation != start {
                        start = value.startLocation
                        let first = unit(value.startLocation)
                        strokes.append([first, CGPoint(x: first.x + 0.001, y: first.y)])
                    }
                    let point = unit(value.location)
                    if let last = strokes.last?.last, hypot(point.x - last.x, point.y - last.y) > 0.005 {
                        strokes[strokes.count - 1].append(point)
                    }
                }
                .onEnded { _ in start = nil })
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("用手指画个形状，圈起来就行"))
        .accessibilityValue(!strokes.isEmpty && !Art.drawingFits(strokes) ?
            Text("再画大一点，宽或高至少达到画板的五分之一") : Text(verbatim: ""))
        .accessibilityIdentifier("pad")
    }
}
