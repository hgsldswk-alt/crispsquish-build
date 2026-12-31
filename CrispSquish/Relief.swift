import CoreGraphics
import Foundation

struct HeightField {
    let cells: Int
    var z: [Float]

    static let flat = HeightField(cells: 1, z: [0, 0, 0, 0])

    func at(_ i: Int, _ j: Int) -> Float {
        z[min(max(j, 0), cells) * (cells + 1) + min(max(i, 0), cells)]
    }

    func value(_ u: Float, _ v: Float) -> Float {
        let x = min(max(u, 0), 1) * Float(cells), y = min(max(v, 0), 1) * Float(cells)
        let i = min(Int(x), cells - 1), j = min(Int(y), cells - 1)
        let a = x - Float(i), b = y - Float(j)
        let top = at(i, j) * (1 - a) + at(i + 1, j) * a
        let bottom = at(i, j + 1) * (1 - a) + at(i + 1, j + 1) * a
        return top * (1 - b) + bottom * b
    }

    func slope(_ u: Float, _ v: Float) -> (Float, Float) {
        let e = 1 / Float(cells)
        return ((value(u + e, v) - value(u - e, v)) / (2 * e), (value(u, v + e) - value(u, v - e)) / (2 * e))
    }
}

enum Relief {
    static func inflate(cells: Int, inside: (Float, Float) -> Bool) -> HeightField {
        var solution = [Float]()
        var solved = 0
        for (level, sweeps) in [(cells / 4, 160), (cells / 2, 80), (cells, 60)] {
            let side = level + 1
            var mask = [Bool](repeating: false, count: side * side)
            var w = [Float](repeating: 0, count: side * side)
            let coarse = HeightField(cells: max(solved, 1), z: solution.isEmpty ? [0, 0, 0, 0] : solution)
            for j in 1..<level {
                for i in 1..<level {
                    let u = Float(i) / Float(level), v = Float(j) / Float(level)
                    guard inside(u, v) else { continue }
                    mask[j * side + i] = true
                    w[j * side + i] = coarse.value(u, v)
                }
            }
            let k = 4 / Float(level * level)
            let omega = 2 / (1 + Float.pi * 1.6 / Float(level))
            for _ in 0..<sweeps {
                for colour in 0...1 {
                    for j in 1..<level {
                        var i = 1 + (j + colour) % 2
                        while i < level {
                            let p = j * side + i
                            if mask[p] { w[p] += omega * ((w[p - 1] + w[p + 1] + w[p - side] + w[p + side] + k) / 4 - w[p]) }
                            i += 2
                        }
                    }
                }
            }
            solution = w
            solved = level
        }
        return HeightField(cells: cells, z: solution.map { max($0, 0).squareRoot() })
    }

    static func lumps(cells: Int, spacing: Float, seed: UInt64) -> [Float] {
        var random = SeededRandom(seed: seed)
        let m = Int(1 / spacing) + 2
        let values = (0..<m * m).map { _ in Float.random(in: -1...1, using: &random) }
        var out = [Float](repeating: 0, count: (cells + 1) * (cells + 1))
        for j in 0...cells {
            for i in 0...cells {
                let x = Float(i) / Float(cells) / spacing, y = Float(j) / Float(cells) / spacing
                let a = min(Int(x), m - 2), b = min(Int(y), m - 2)
                var s = x - Float(a), t = y - Float(b)
                s = s * s * (3 - 2 * s)
                t = t * t * (3 - 2 * t)
                let top = values[b * m + a] * (1 - s) + values[b * m + a + 1] * s
                let bottom = values[(b + 1) * m + a] * (1 - s) + values[(b + 1) * m + a + 1] * s
                out[j * (cells + 1) + i] = top * (1 - t) + bottom * t
            }
        }
        return out
    }

    static func drips(cells: Int, inside: (Float, Float) -> Bool, seed: UInt64, count: Int = 5) -> [Float] {
        var random = SeededRandom(seed: seed)
        var out = [Float](repeating: 0, count: (cells + 1) * (cells + 1))
        let n = 256
        func at(_ i: Int) -> Float { (Float(i) + 0.5) / Float(n) }
        let columns = (0..<n).filter { x in (0..<n).contains { inside(at(x), at($0)) } }
        guard let first = columns.first, let last = columns.last else { return out }
        for k in 0..<count {
            let share = (Float(k) + 0.5 + Float.random(in: -0.3...0.3, using: &random)) / Float(count)
            let x = at(first) + (at(last) - at(first)) * share
            let width = Float.random(in: 0.022...0.034, using: &random)
            let length = Float.random(in: 0.07...0.24, using: &random)
            guard let low = (0..<n).last(where: { inside(x, at($0)) }) else { continue }
            let end = at(low) - width * 1.6
            for j in 0...cells {
                for i in 0...cells {
                    let u = Float(i) / Float(cells), v = Float(j) / Float(cells)
                    let dx: Float = u - x - 0.006 * sin(v * 26 + Float(k))
                    var rise: Float = 0
                    if v <= end {
                        let across: Float = dx / width
                        let fade: Float = min(max((v - (end - length)) / 0.10, 0), 1)
                        rise = exp(-across * across) * fade * 0.011
                    }
                    let ex: Float = dx / (width * 1.45), ey: Float = (v - end) / (width * 1.7)
                    rise = max(rise, exp(-(ex * ex + ey * ey)) * 0.022)
                    let p = j * (cells + 1) + i
                    out[p] = max(out[p], rise)
                }
            }
        }
        return Surface.blur(out, cells + 1, radius: 1, passes: 2).map { max($0, 0) }
    }

    static func emboss(cells: Int, rgba: [UInt8], side n: Int) -> [Float] {
        let row = cells + 1, step = n / cells
        var light = [Float](repeating: 0, count: row * row), solid = light
        for j in 0...cells {
            for i in 0...cells {
                var sum: Float = 0, count: Float = 0
                for y in max(j * step - 2, 0)..<min(j * step + 2, n) {
                    for x in max(i * step - 2, 0)..<min(i * step + 2, n) {
                        let p = (y * n + x) * 4
                        let alpha = Float(rgba[p + 3])
                        guard alpha > 153 else { continue }
                        let red: Float = 0.299 * Float(rgba[p]), green: Float = 0.587 * Float(rgba[p + 1])
                        sum += (red + green + 0.114 * Float(rgba[p + 2])) / alpha
                        count += 1
                    }
                }
                light[j * row + i] = sum / 16
                solid[j * row + i] = count / 16
            }
        }
        func average(radius: Int, passes: Int) -> [Float] {
            let top = Surface.blur(light, row, radius: radius, passes: passes)
            let weight = Surface.blur(solid, row, radius: radius, passes: passes)
            return zip(top, weight).map { $0 / max($1, 0.0001) }
        }
        let near = average(radius: 1, passes: 2), far = average(radius: 5, passes: 3)
        let depth = Surface.distance(solid.map { $0 > 0.5 }, row)
        let core = Surface.blur(depth.map { $0 > 4 ? Float(1) : 0 }, row, radius: 1, passes: 3)
        return (0..<row * row).map { min(max((near[$0] - far[$0]) * 2, -1), 1) * core[$0] }
    }

    static func shardMap(_ shards: [Shard], side n: Int) -> [UInt8] {
        var ids = [UInt8](repeating: 255, count: n * n)
        ids.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return }
            context.setShouldAntialias(false)
            context.translateBy(x: 0, y: CGFloat(n))
            context.scaleBy(x: CGFloat(n), y: -CGFloat(n))
            for (index, shard) in shards.prefix(255).enumerated() {
                context.setFillColor(gray: CGFloat(index) / 255, alpha: 1)
                context.beginPath()
                context.addLines(between: ShellGeometry.tornOutline(shard.points))
                context.closePath()
                context.fillPath()
            }
        }
        for i in 0..<n * n where ids[i] == 255 {
            if i % n > 0, ids[i - 1] != 255 { ids[i] = ids[i - 1] } else if i >= n { ids[i] = ids[i - n] }
        }
        for i in stride(from: n * n - 1, through: 0, by: -1) where ids[i] == 255 {
            if i % n < n - 1, ids[i + 1] != 255 { ids[i] = ids[i + 1] } else if i < n * (n - 1) { ids[i] = ids[i + n] }
        }
        return ids
    }
}
