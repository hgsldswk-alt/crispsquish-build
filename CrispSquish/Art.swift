import UIKit

struct AlphaMask {
    let size: Int
    let alpha: [UInt8]

    static let empty = AlphaMask(size: 1, alpha: [0])

    init(size: Int, alpha: [UInt8]) {
        self.size = size
        self.alpha = alpha
    }

    init(image: UIImage, size: Int = 256) {
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        if let cg = image.cgImage {
            rgba.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
            }
        }
        self.init(size: size, alpha: (0..<size * size).map { rgba[$0 * 4 + 3] })
    }

    func covers(_ p: CGPoint) -> Bool {
        guard p.x >= 0, p.x < 1, p.y >= 0, p.y < 1 else { return false }
        return alpha[Int(p.y * CGFloat(size)) * size + Int(p.x * CGFloat(size))] > 60
    }
}

enum Art {
    static let side: CGFloat = 1024
    static let toys = ["小猫", "柴犬", "青蛙", "草莓团", "面包熊", "小章鱼", "垂耳兔", "熊猫", "企鹅", "小黄鸡", "小恐龙", "奶茶杯",
                       "水豚", "小海豹", "肉包", "水蜜桃", "牛油果", "小橘子", "小猪", "仓鼠", "西瓜", "布丁", "蘑菇", "小云朵",
                       "饭团", "蛋挞", "马卡龙", "草莓蛋糕", "冰淇淋", "考拉", "小狐狸", "小老虎", "小刺猬", "小鲸鱼", "小乌龟", "柠檬",
                       "爱心雪糕", "甜筒", "三色团子", "彩虹蛋糕", "棒棒糖", "纸杯蛋糕",
                       "独角兽", "小象", "长颈鹿", "小鸭子", "螃蟹", "水母", "小河豚", "猫头鹰", "小飞龙",
                       "羊驼", "小狮子", "树懒", "海马", "海星", "小鲨鱼", "小蜜蜂", "汉堡", "菠萝"]

    static func toy(_ index: Int) -> UIImage {
        UIImage(named: "toy\(index)") ?? UIImage()
    }

    static func lies(_ index: Int) -> Bool { [36, 38, 40].contains(index) }

    static func jelly(_ index: Int) -> Float { index == 36 ? 0 : 1 }

    static func skin(_ index: Int) -> UIImage? {
        UIImage(named: "skin\(index)")
    }

    static func thumbnail(_ index: Int) -> String {
        UIImage(named: "thumb\(index)") == nil ? "toy\(index)" : "thumb\(index)"
    }

    static func renderer(_ size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    static func fit(_ subject: UIImage) -> UIImage {
        renderer(CGSize(width: side, height: side)).image { _ in
            let k = min(side * 0.9 / subject.size.width, side * 0.84 / subject.size.height)
            let w = subject.size.width * k, h = subject.size.height * k
            subject.draw(in: CGRect(x: (side - w) / 2, y: side * 0.53 - h / 2, width: w, height: h))
        }
    }

    static let brush: CGFloat = 0.09

    static func drawingFits(_ strokes: [[CGPoint]]) -> Bool {
        let points = strokes.flatMap { $0 }
        guard let left = points.map(\.x).min(), let right = points.map(\.x).max(),
              let top = points.map(\.y).min(), let bottom = points.map(\.y).max() else { return false }
        return max(right - left, bottom - top) >= 0.2
    }

    static func drawing(_ strokes: [[CGPoint]], color: UIColor, face: Bool) -> UIImage? {
        guard drawingFits(strokes) else { return nil }
        let points = strokes.flatMap { $0 }
        let xs = points.map(\.x), ys = points.map(\.y)
        let box = CGRect(x: (xs.min() ?? 0) - brush / 2, y: (ys.min() ?? 0) - brush / 2,
                         width: (xs.max() ?? 0) - (xs.min() ?? 0) + brush, height: (ys.max() ?? 0) - (ys.min() ?? 0) + brush)
        let k = min(side * 0.9 / box.width, side * 0.84 / box.height)
        let origin = CGPoint(x: side / 2 - box.midX * k, y: side * 0.53 - box.midY * k)
        func place(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x * k, y: origin.y + p.y * k) }
        func shape(_ tint: UIColor) {
            tint.setFill()
            tint.setStroke()
            for stroke in strokes where !stroke.isEmpty {
                let path = UIBezierPath()
                path.move(to: place(stroke[0]))
                for point in stroke.dropFirst() { path.addLine(to: place(point)) }
                path.close()
                path.lineWidth = brush * k
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.fill()
                path.stroke()
            }
        }
        var spot = place(CGPoint(x: box.midX, y: box.midY))
        var room = min(box.width, box.height) * k
        let m = 96
        let small = renderer(CGSize(width: m, height: m)).image { context in
            context.cgContext.scaleBy(x: CGFloat(m) / side, y: CGFloat(m) / side)
            shape(.black)
        }
        if face, let alpha = Surface.planes(small, m)?.a {
            let depth = Surface.distance(alpha.map { $0 > 0.5 }, m)
            let middle = CGPoint(x: spot.x * CGFloat(m) / side, y: spot.y * CGFloat(m) / side)
            func worth(_ i: Int) -> CGFloat {
                CGFloat(depth[i]) - 0.2 * hypot(CGFloat(i % m) - middle.x, CGFloat(i / m) - middle.y)
            }
            if let best = depth.indices.filter({ depth[$0] > 0 }).max(by: { worth($0) < worth($1) }) {
                spot = CGPoint(x: (CGFloat(best % m) + 0.5) * side / CGFloat(m), y: (CGFloat(best / m) + 0.5) * side / CGFloat(m))
                room = min(room, CGFloat(depth[best]) * side / CGFloat(m) * 2.6)
            }
        }
        return renderer(CGSize(width: side, height: side)).image { context in
            shape(color)
            let cg = context.cgContext
            cg.setBlendMode(.sourceAtop)
            let space = CGColorSpaceCreateDeviceRGB()
            if let light = CGGradient(colorsSpace: space, colors: [UIColor(white: 1, alpha: 0.6).cgColor,
                                                                   UIColor(white: 1, alpha: 0).cgColor] as CFArray, locations: nil) {
                let at = CGPoint(x: side * 0.36, y: side * 0.32)
                cg.drawRadialGradient(light, startCenter: at, startRadius: 0, endCenter: at, endRadius: side * 0.42, options: [])
            }
            if let shade = CGGradient(colorsSpace: space, colors: [UIColor(white: 0, alpha: 0).cgColor,
                                                                   UIColor(white: 0, alpha: 0.2).cgColor] as CFArray, locations: nil) {
                cg.drawLinearGradient(shade, start: CGPoint(x: 0, y: side * 0.55), end: CGPoint(x: 0, y: side * 0.97), options: [])
            }
            guard face else { return }
            let center = spot
            let s = room
            func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ fill: UIColor) {
                fill.setFill()
                UIBezierPath(ovalIn: CGRect(x: center.x + (x - w / 2) * s, y: center.y + (y - h / 2) * s,
                                            width: w * s, height: h * s)).fill()
            }
            let dark = UIColor(red: 0.23, green: 0.14, blue: 0.12, alpha: 1)
            for x in [CGFloat(-0.17), 0.17] {
                oval(x, -0.02, 0.12, 0.14, dark)
                oval(x - 0.022, -0.05, 0.042, 0.042, .white)
                oval(x * 1.65, 0.09, 0.11, 0.065, UIColor(red: 1, green: 0.42, blue: 0.52, alpha: 0.55))
            }
            let mouth = UIBezierPath()
            mouth.move(to: CGPoint(x: center.x - 0.07 * s, y: center.y + 0.08 * s))
            mouth.addQuadCurve(to: CGPoint(x: center.x + 0.07 * s, y: center.y + 0.08 * s),
                               controlPoint: CGPoint(x: center.x, y: center.y + 0.17 * s))
            mouth.lineWidth = 0.026 * s
            mouth.lineCapStyle = .round
            dark.setStroke()
            mouth.stroke()
        }
    }

    static func blobCrop(_ photo: UIImage) -> UIImage {
        renderer(CGSize(width: side, height: side)).image { _ in
            UIBezierPath(ovalIn: CGRect(x: side * 0.05, y: side * 0.11, width: side * 0.9, height: side * 0.84)).addClip()
            let k = max(side * 0.94 / photo.size.width, side * 0.94 / photo.size.height)
            let w = photo.size.width * k, h = photo.size.height * k
            photo.draw(in: CGRect(x: (side - w) / 2, y: side * 0.53 - h / 2, width: w, height: h))
        }
    }
}
