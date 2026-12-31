import CoreGraphics
import Foundation

struct Shard {
    var points: [CGPoint]
    var center: CGPoint
    var toughness: CGFloat
    var weight = 0
    var stress: CGFloat = 0
    var cracked = false
    var gone = false
}

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = (seed &+ 1) &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

enum ShellGeometry {
    static func clip(_ polygon: [CGPoint], mid: CGPoint, normal: CGVector) -> [CGPoint] {
        var out: [CGPoint] = []
        for i in polygon.indices {
            let p = polygon[i], q = polygon[(i + 1) % polygon.count]
            let dp = (p.x - mid.x) * normal.dx + (p.y - mid.y) * normal.dy
            let dq = (q.x - mid.x) * normal.dx + (q.y - mid.y) * normal.dy
            if dp <= 0 { out.append(p) }
            if (dp < 0 && dq > 0) || (dp > 0 && dq < 0) {
                let t = dp / (dp - dq)
                out.append(CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t))
            }
        }
        return out
    }

    static func jitter(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let v = sin((x * 1000).rounded() * 12.9898 + (y * 1000).rounded() * 78.233) * 43758.5453
        return (v - v.rounded(.down)) * 2 - 1
    }

    static func torn(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
        let forward = a.x < b.x || (a.x == b.x && a.y <= b.y)
        let p = forward ? a : b, q = forward ? b : a
        let length = max(hypot(q.x - p.x, q.y - p.y), 0.0001)
        let nx = -(q.y - p.y) / length, ny = (q.x - p.x) / length
        let run = (1...3).map { step -> CGPoint in
            let t = CGFloat(step) / 4
            let x = p.x + (q.x - p.x) * t, y = p.y + (q.y - p.y) * t
            let bend = jitter(x, y) * min(0.01, length * 0.16)
            return CGPoint(x: x + nx * bend, y: y + ny * bend)
        }
        return forward ? run : run.reversed()
    }

    static func tornOutline(_ polygon: [CGPoint]) -> [CGPoint] {
        polygon.indices.flatMap { i -> [CGPoint] in
            [polygon[i]] + torn(polygon[i], polygon[(i + 1) % polygon.count])
        }
    }

    static func area(_ polygon: [CGPoint]) -> CGFloat {
        var sum: CGFloat = 0
        for i in polygon.indices {
            let p = polygon[i], q = polygon[(i + 1) % polygon.count]
            sum += p.x * q.y - q.x * p.y
        }
        return abs(sum) / 2
    }

    static func shards(seed: UInt64, spacing: CGFloat = 0.075, covered: (CGPoint) -> Bool) -> [Shard] {
        var random = SeededRandom(seed: seed)
        var seeds: [CGPoint] = []
        var reach: [CGFloat] = []
        for _ in 0..<9000 where seeds.count < 200 {
            let p = CGPoint(x: CGFloat.random(in: 0...1, using: &random), y: CGFloat.random(in: 0...1, using: &random))
            let own = spacing * CGFloat.random(in: 0.55...1.45, using: &random)
            guard zip(seeds, reach).allSatisfy({ hypot($0.x - p.x, $0.y - p.y) > (own + $1) / 2 }) else { continue }
            seeds.append(p)
            reach.append(own)
        }
        var weight = [Int](repeating: 0, count: seeds.count)
        let grid = 96
        for row in 0..<grid {
            for column in 0..<grid {
                let x = (CGFloat(column) + 0.5) / CGFloat(grid), y = (CGFloat(row) + 0.5) / CGFloat(grid)
                guard covered(CGPoint(x: x, y: y)) else { continue }
                var best = 0, bestDistance = CGFloat.greatestFiniteMagnitude
                for i in 0..<seeds.count {
                    let dx = seeds[i].x - x, dy = seeds[i].y - y
                    let d = dx * dx + dy * dy
                    if d < bestDistance { bestDistance = d; best = i }
                }
                weight[best] += 1
            }
        }
        let square = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        var result: [Shard] = []
        for (index, s) in seeds.enumerated() {
            var cell = square
            for o in seeds where o != s && hypot(o.x - s.x, o.y - s.y) < 0.4 {
                cell = clip(cell, mid: CGPoint(x: (s.x + o.x) / 2, y: (s.y + o.y) / 2), normal: CGVector(dx: o.x - s.x, dy: o.y - s.y))
                if cell.count < 3 { break }
            }
            guard cell.count >= 3 else { continue }
            let n = CGFloat(cell.count)
            let center = CGPoint(x: cell.reduce(0) { $0 + $1.x } / n, y: cell.reduce(0) { $0 + $1.y } / n)
            let corners = cell.map { (q: CGPoint) -> CGPoint in
                CGPoint(x: center.x + (q.x - center.x) * 0.98, y: center.y + (q.y - center.y) * 0.98)
            }
            guard weight[index] > 0 || corners.contains(where: covered) else { continue }
            let toughness = CGFloat.random(in: 0.8...1.3, using: &random)
            result.append(Shard(points: cell, center: center, toughness: toughness, weight: weight[index]))
        }
        return result
    }
}
