import UIKit

enum Surface {
    static func pixels(_ image: UIImage, _ n: Int) -> [UInt8]? {
        let square = Art.renderer(CGSize(width: n, height: n)).image { _ in image.draw(in: CGRect(x: 0, y: 0, width: n, height: n)) }
        guard let source = square.cgImage else { return nil }
        var out = [UInt8](repeating: 0, count: n * n * 4)
        let drawn = out.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        return drawn ? out : nil
    }

    static func planes(_ image: UIImage, _ n: Int) -> (r: [Float], g: [Float], b: [Float], a: [Float])? {
        let square = Art.renderer(CGSize(width: n, height: n)).image { _ in image.draw(in: CGRect(x: 0, y: 0, width: n, height: n)) }
        guard let source = square.cgImage,
              let context = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data
        else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: n, height: n))
        let p = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        var r = [Float](repeating: 0, count: n * n), g = r, b = r, a = r
        for i in 0..<n * n {
            let alpha = Float(p[i * 4 + 3])
            guard alpha > 0 else { continue }
            r[i] = Float(p[i * 4]) * 255 / alpha
            g[i] = Float(p[i * 4 + 1]) * 255 / alpha
            b[i] = Float(p[i * 4 + 2]) * 255 / alpha
            a[i] = alpha / 255
        }
        return (r, g, b, a)
    }

    static func image(_ r: [Float], _ g: [Float], _ b: [Float], _ a: [Float], _ n: Int) -> UIImage? {
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<n * n {
            let alpha = min(max(a[i], 0), 1)
            pixels[i * 4] = UInt8(min(max(r[i], 0), 255) * alpha)
            pixels[i * 4 + 1] = UInt8(min(max(g[i], 0), 255) * alpha)
            pixels[i * 4 + 2] = UInt8(min(max(b[i], 0), 255) * alpha)
            pixels[i * 4 + 3] = UInt8(alpha * 255)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let result = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: result)
    }

    static func blur(_ values: [Float], _ n: Int, radius r: Int, passes: Int = 3) -> [Float] {
        var source = values, target = values
        let scale = 1 / Float(2 * r + 1)
        for _ in 0..<passes {
            for step in [1, n] {
                source.withUnsafeBufferPointer { s in
                    target.withUnsafeMutableBufferPointer { d in
                        for i in 0..<n {
                            let start = step == 1 ? i * n : i
                            var sum = s[start] * Float(r + 1)
                            for j in 1...r { sum += s[start + min(j, n - 1) * step] }
                            for j in 0..<n {
                                d[start + j * step] = sum * scale
                                sum += s[start + min(j + r + 1, n - 1) * step] - s[start + max(j - r, 0) * step]
                            }
                        }
                    }
                }
                swap(&source, &target)
            }
        }
        return source
    }

    static func distance(_ inside: [Bool], _ n: Int) -> [Float] {
        let far = Float(n * n * 4)
        var field = inside.map { $0 ? far : 0 }
        var line = [Float](repeating: 0, count: n)
        var hull = [Int](repeating: 0, count: n)
        var bounds = [Float](repeating: 0, count: n + 1)
        for (step, gap) in [(n, 1), (1, n)] {
            for i in 0..<n {
                for q in 0..<n { line[q] = field[i * gap + q * step] }
                var k = 0
                hull[0] = 0
                bounds[0] = -.infinity
                bounds[1] = .infinity
                for q in 1..<n {
                    var cross: Float = 0
                    while true {
                        let v = hull[k]
                        cross = (line[q] + Float(q * q) - line[v] - Float(v * v)) / Float(2 * (q - v))
                        if cross > bounds[k] { break }
                        k -= 1
                    }
                    k += 1
                    hull[k] = q
                    bounds[k] = cross
                    bounds[k + 1] = .infinity
                }
                k = 0
                for q in 0..<n {
                    while bounds[k + 1] < Float(q) { k += 1 }
                    let v = hull[k]
                    field[i * gap + q * step] = Float((q - v) * (q - v)) + line[v]
                }
            }
        }
        return field.map { $0.squareRoot() }
    }

    static func filled(_ mask: [Bool], _ n: Int) -> [Bool] {
        var outside = [Bool](repeating: false, count: n * n)
        var stack: [Int] = []
        func visit(_ k: Int) {
            guard !mask[k], !outside[k] else { return }
            outside[k] = true
            stack.append(k)
        }
        for i in 0..<n {
            visit(i)
            visit((n - 1) * n + i)
            visit(i * n)
            visit(i * n + n - 1)
        }
        while let k = stack.popLast() {
            if k % n > 0 { visit(k - 1) }
            if k % n < n - 1 { visit(k + 1) }
            if k >= n { visit(k - n) }
            if k < n * (n - 1) { visit(k + n) }
        }
        return outside.map { !$0 }
    }

    static func despill(_ r: inout [Float], _ g: inout [Float], _ b: inout [Float], subject: [Float], cover: [Float], _ n: Int) {
        let count = n * n
        let depth = distance(subject.map { $0 > 0.5 }, n)
        var inside = [Float](repeating: 0, count: count), outside = inside
        for i in 0..<count {
            if depth[i] > 22 { inside[i] = 1 }
            if subject[i] < 0.05 && cover[i] > 0.99 { outside[i] = 1 }
        }
        let planes = [r, g, b]
        func spread(_ weight: [Float]) -> (colour: [[Float]], reach: [Float]) {
            let near = blur(weight, n, radius: 8), far = blur(weight, n, radius: 32)
            let colour = planes.map { channel -> [Float] in
                var out = channel
                for i in 0..<count { out[i] *= weight[i] }
                let close = blur(out, n, radius: 8), wide = blur(out, n, radius: 32)
                for i in 0..<count {
                    let share = min(near[i] * 12, 1)
                    out[i] = close[i] / max(near[i], 0.0001) * share + wide[i] / max(far[i], 0.0001) * (1 - share)
                }
                return out
            }
            return (colour, far)
        }
        let own = spread(inside), wall = spread(outside)
        let luma: (Float, Float, Float) = (0.299, 0.587, 0.114)
        for i in 0..<count where subject[i] > 0.02 && depth[i] < 22 {
            guard own.reach[i] > 0.02, wall.reach[i] > 0.02 else { continue }
            let ownR = own.colour[0][i], ownG = own.colour[1][i], ownB = own.colour[2][i]
            let wallR = wall.colour[0][i], wallG = wall.colour[1][i], wallB = wall.colour[2][i]
            let ownLight: Float = luma.0 * ownR + luma.1 * ownG + luma.2 * ownB
            let wallLight: Float = luma.0 * wallR + luma.1 * wallG + luma.2 * wallB
            let light: Float = luma.0 * r[i] + luma.1 * g[i] + luma.2 * b[i]
            let leanLight: Float = wallLight - ownLight
            var hueR: Float = wallR - ownR - leanLight, hueG: Float = wallG - ownG - leanLight, hueB: Float = wallB - ownB - leanLight
            let size: Float = (hueR * hueR + hueG * hueG + hueB * hueB + 100).squareRoot()
            hueR /= size
            hueG /= size
            hueB /= size
            let mine: Float = (r[i] - light) * hueR + (g[i] - light) * hueG + (b[i] - light) * hueB
            let theirs: Float = (ownR - ownLight) * hueR + (ownG - ownLight) * hueG + (ownB - ownLight) * hueB
            let excess: Float = min(max(mine - max(theirs, 0), 0), size) * min(max((22 - depth[i]) / 10, 0), 1)
            var halo: Float = 0
            if leanLight > 60 { halo = min(max(light - ownLight, 0), leanLight) * min(max((8 - depth[i]) / 4, 0), 1) }
            r[i] = min(max(r[i] - excess * hueR - halo, 0), 255)
            g[i] = min(max(g[i] - excess * hueG - halo, 0), 255)
            b[i] = min(max(b[i] - excess * hueB - halo, 0), 255)
        }
    }
}
