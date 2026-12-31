import QuartzCore
import UIKit
import simd

struct Flake {
    let id: Int
    let shard: Shard
    let coat: Flavor
    var position = SIMD3<Float>()
    var velocity = SIMD3<Float>()
    var angles = SIMD3<Float>()
    var spin = SIMD3<Float>()
    var settled = false
    var floor: Float
}

struct Bead {
    var position: SIMD3<Float>
    var velocity: SIMD3<Float>
    let colour: SIMD3<Float>
    let radius: Float
    var floor: Float
    var settled = false
}

final class SquishScene {
    var onProgress: ((Int, Int) -> Void)?
    var onCombo: ((Int) -> Void)?
    var onManualFinish: (() -> Void)?
    private var finishedUnderFinger = false
    private var automaticRound = false
    private(set) var hasDamage = false
    private(set) var interactionVersion = 0
    var handsOff: Bool { fingers.isEmpty && waitingForContact.isEmpty }
    var onBreak: ((Int, Int, CGPoint) -> Void)?
    private var combo = 0
    private var lastBreak: TimeInterval = 0
    private let sound = SoundBox()
    private let cells = 14
    private var dx: [CGFloat] = [], dy: [CGFloat] = [], vx: [CGFloat] = [], vy: [CGFloat] = []
    private struct Finger { var point: CGPoint; var drag: CGVector; var held: Float = 0 }
    private var waitingForContact: Set<ObjectIdentifier> = []
    private var fingers: [ObjectIdentifier: Finger] = [:]
    private struct Dent { let point: CGPoint; var age: Float; let depth: Float }
    private var released: [Dent] = []
    private var bumps: [Float] = []
    private var landing: Float = 0
    private(set) var flakes: [Flake] = []
    private var lastFlake = 0
    private(set) var beads: [Bead] = []
    private var fountains: [(at: CGPoint, left: Int)] = []
    private var overflowing = false
    private var spilledByFold = false
    private var flesh = AlphaMask.empty
    private static let chromeTop: CGFloat = 74
    private var chromeBottom: CGFloat { stand ? 272 : 242 }
    private(set) var size: CGSize
    private var insets = UIEdgeInsets.zero
    private(set) var subject = Art.toy(0)
    private(set) var coat = Wax.coat(toy: 0)
    private(set) var cover: Float = 0.76
    private(set) var jelly: Float = 1
    private(set) var skin: UIImage?
    private(set) var lies = false
    private var mask = AlphaMask.empty
    private var foot: CGFloat = 0.93
    private var coatFoot: CGFloat = 0.93
    private var crumbFoot: Float { Float(stand ? coatFoot : foot) }
    private var fingerGap: CGFloat?
    private var gripIDs: Set<ObjectIdentifier> = []
    private var pull: CGFloat = 1, pullSpeed: CGFloat = 0
    private var pullAxis = CGVector(dx: 1, dy: 0)
    private var grabGap: CGFloat?
    private var reel: TimeInterval?
    private var reelDone: (() -> Void)?
    private let hand = NSObject()
    var filming: Bool { reel != nil }
    private(set) var shards: [Shard] = []
    private(set) var flavor = Flavor.all[0]
    private(set) var under: Flavor?
    private(set) var inner: [Shard] = []
    private var seed: UInt64 = 7
    private var lastTime: TimeInterval = 0
    private var accumulator: TimeInterval = 0
    private(set) var subjectVersion = 0, shellVersion = 0, stateVersion = 0
    private(set) var pinch: CGFloat = 0
    var takePicture: ((CGFloat) -> UIImage?)?
    var pinchAcross: Bool { size.width > size.height }

    init(size: CGSize) {
        self.size = size
        load(subject: subject, coat: coat, jelly: Art.jelly(0), skin: Art.skin(0), lies: Art.lies(0))
    }

    func resize(_ newSize: CGSize, insets newInsets: UIEdgeInsets) {
        guard newSize.width > 0, newSize.height > 0 else { return }
        size = newSize
        insets = newInsets
    }

    var look = Look.table {
        didSet {
            let lift = Float(oldValue.stand ? coatFoot : foot) - crumbFoot
            let reach: Float = stand ? Self.plateReach : .greatestFiniteMagnitude
            for i in beads.indices {
                beads[i].floor += lift
                guard beads[i].settled else { continue }
                beads[i].position.y += lift
                beads[i].position.x = min(max(beads[i].position.x, -reach), reach)
            }
            for i in flakes.indices {
                flakes[i].floor += lift
                guard flakes[i].settled else { continue }
                let startX = Float(flakes[i].shard.center.x - 0.5)
                flakes[i].position.y += lift
                flakes[i].position.x = min(max(startX + flakes[i].position.x, -reach), reach) - startX
            }
        }
    }
    private static let plateReach: Float = 0.38
    var stand: Bool { look.stand }

    private var across: CGFloat { size.width - insets.left - insets.right }
    private var free: CGFloat { size.height - insets.top - insets.bottom - Self.chromeTop - chromeBottom }
    private var side: CGFloat { max(1, min(across * 0.98, max(free * 0.96, size.height * 0.36))) }

    var bodyFrame: CGRect {
        CGRect(x: insets.left + across / 2 - side / 2, y: insets.top + Self.chromeTop + free / 2 - side / 2,
               width: side, height: side)
    }

    func load(subject image: UIImage, coat outline: UIImage, cover hiding: Float = 0.76, jelly rich: Float = 1,
              skin glaze: UIImage? = nil, lies flat: Bool = false) {
        subject = image
        coat = outline
        cover = hiding
        skin = glaze
        lies = flat
        jelly = rich
        subjectVersion += 1
        mask = AlphaMask(image: outline)
        flesh = AlphaMask(image: image)
        let n = mask.size
        if let lowest = (0..<n).last(where: { y in (0..<n).contains { mask.alpha[y * n + $0] > 60 || flesh.alpha[y * n + $0] > 60 } }) {
            foot = CGFloat(lowest + 1) / CGFloat(n)
        }
        if let lowest = (0..<n).last(where: { y in (0..<n).contains { mask.alpha[y * n + $0] > 60 } }) {
            coatFoot = CGFloat(lowest + 1) / CGFloat(n)
        }
        under = nil
        recoat()
    }

    func startSound() { sound.start() }
    func setSoundActive(_ active: Bool) { sound.setActive(active) }

    var muted: Bool {
        get { sound.muted }
        set { sound.muted = newValue }
    }

    var haptics: Bool {
        get { sound.haptics }
        set { sound.haptics = newValue }
    }

    func recoat(flavor newFlavor: Flavor? = nil) {
        endFilm()
        automaticRound = false
        finishedUnderFinger = false
        hasDamage = false
        interactionVersion &+= 1
        if let newFlavor { (flavor, under) = (newFlavor, nil) }
        seed &+= 1
        shards = ShellGeometry.shards(seed: seed) { mask.covers($0) }
        inner = under == nil ? [] : shards
        shellVersion += 1
        stateVersion += 1
        let count = (cells + 1) * (cells + 1)
        dx = [CGFloat](repeating: 0, count: count)
        dy = dx; vx = dx; vy = dx
        fingers = [:]
        waitingForContact.removeAll()
        resetGrip()
        released = []
        bumps = []
        flakes = []
        beads = []
        fountains = []
        overflowing = false
        spilledByFold = false
        landing = 0
        pull = 1
        pullSpeed = 0
        endCombo()
        report()
    }

    func dip(_ next: Flavor) {
        under = !hasDamage && next.id != flavor.id ? flavor : nil
        flavor = next
        recoat()
    }

    func underlay(_ colour: Flavor) {
        under = colour
        recoat()
    }

    var toyHidden: Bool { (under == nil ? shards : inner).allSatisfy { !$0.gone } }

    var progress: (left: Int, total: Int) {
        var left = 0, total = 0
        for shard in shards + inner {
            total += shard.weight
            if !shard.gone { left += shard.weight }
        }
        return (left, total)
    }

#if DEBUG
    struct PilotFrame: Encodable, Equatable {
        let look: String
        let shell, revision, interaction, outer, under, left, total: Int
        let clean, exposed: Bool
        let settledFlakes, flyingFlakes, beads, settledBeads, queuedBeads: Int
    }

    var pilotFrame: PilotFrame {
        let p = progress
        let exposed = under != nil && inner.count == shards.count && shards.indices.contains { i in
            shards[i].weight > 0 && shards[i].gone && inner[i].weight > 0 && !inner[i].gone
        }
        return PilotFrame(look: look.rawValue, shell: shellVersion, revision: stateVersion,
                          interaction: interactionVersion, outer: flavor.id,
                          under: under?.id ?? -1, left: p.left, total: p.total,
                          clean: !hasDamage, exposed: exposed,
                          settledFlakes: flakes.filter { $0.settled && $0.shard.weight > 0 }.count,
                          flyingFlakes: flakes.filter { !$0.settled }.count,
                          beads: beads.count, settledBeads: beads.filter { $0.settled }.count,
                          queuedBeads: fountains.reduce(0) { $0 + $1.left })
    }

    var pilotAtRest: Bool {
        let epsilon: CGFloat = 0.00005
        guard handsOff, !filming, pinch == 0, landing >= 1.2, bumps.isEmpty, released.isEmpty,
              abs(pull - 1) < epsilon, abs(pullSpeed) < epsilon else { return false }
        return [dx, dy, vx, vy].allSatisfy { values in values.allSatisfy { abs($0) < epsilon } }
    }

    func pilotCoverage(ids: [UInt8], wax: [Bool]) -> Bool {
        guard ids.count == wax.count, under == nil || inner.count == shards.count else { return false }
        var opened = false, outerVisible = false, exposed = false
        var first: Int?, distinct = false
        for pixel in wax.indices where wax[pixel] {
            let i = Int(ids[pixel])
            guard i != 255, shards.indices.contains(i) else { return false }
            guard shards[i].weight > 0 else { continue }
            if let first { if i != first { distinct = true } } else { first = i }
            if !shards[i].gone { outerVisible = true; continue }
            opened = true
            if under != nil && inner[i].weight > 0 && !inner[i].gone { exposed = true }
        }
        let frame = pilotFrame
        return distinct && frame.total > 0 && opened == (frame.left < frame.total)
            && outerVisible == (frame.left > 0) && exposed == frame.exposed
    }

#endif
    var laidBare: Bool {
        for layer in [shards, inner] {
            let total = layer.reduce(0) { $0 + $1.weight }
            let left = layer.reduce(0) { $0 + ($1.gone ? 0 : $1.weight) }
            if left * 100 > total * 15 { return false }
        }
        return true
    }

    private func strain(_ i: Int, _ amount: CGFloat) {
        if !shards[i].gone {
            shards[i].stress += amount * shards[i].toughness
        } else if inner.indices.contains(i) && !inner[i].gone {
            inner[i].stress += amount * inner[i].toughness
        }
    }

    private func report() {
        onProgress?(progress.left, progress.total)
    }

    private func countBreak() {
        guard !automaticRound else { return }
        let now = CACurrentMediaTime()
        combo = now - lastBreak > 1.5 ? 1 : combo + 1
        lastBreak = now
        onCombo?(combo)
    }

    private func endCombo() {
        guard combo > 0 else { return }
        combo = 0
        onCombo?(0)
    }


    func film(then done: @escaping () -> Void) {
        recoat()
        automaticRound = true
        reel = 0
        reelDone = done
    }

    func endFilm() {
        guard reel != nil else { return }
        reel = nil
        let id = ObjectIdentifier(hand)
        waitingForContact.remove(id)
        fingers.removeValue(forKey: id)
        if gripIDs.contains(id) { resetGrip() }
        let done = reelDone
        reelDone = nil
        done?()
    }

    private static let sweeps: [CGFloat] = [0.32, 0.47, 0.62, 0.77]

    private func play(_ t: TimeInterval) {
        let id = ObjectIdentifier(hand)
        let row = t < 1 ? -1 : Int((t - 1) / 0.8)
        let along = (t - 1 - Double(row) * 0.8) / 0.7
        if Self.sweeps.indices.contains(row) && along <= 1 {
            let frame = bodyFrame
            let u = CGFloat(row % 2 == 0 ? 0.12 + 0.76 * along : 0.88 - 0.76 * along)
            let point = CGPoint(x: frame.minX + u * frame.width, y: frame.minY + Self.sweeps[row] * frame.height)
            if fingers[id] == nil && !waitingForContact.contains(id) { touchBegan(id, at: point) } else { touchMoved(id, to: point) }
        } else if fingers[id] != nil || waitingForContact.contains(id) {
            touchEnded(id)
        }
        if t >= 4.4 {
            let left = shards.indices.filter { !shards[$0].gone || (inner.indices.contains($0) && !inner[$0].gone) }
            if !left.isEmpty {
                let pieces = (shards + inner).reduce(0) { $0 + ($1.gone ? 0 : 1) }
                for i in left.prefix(max(3, pieces / max(1, Int((6.8 - t) * 20)))) { strain(i, 2) }
                settleShell()
            }
        }
        if t >= 7 { endFilm() }
    }


    func squeeze(to amount: CGFloat, breaking: Bool = true, demo: Bool = false) {
        let next = min(1, max(0, amount))
        let harder = next - pinch
        pinch = next
        if next < 0.1 { spilledByFold = false }
        guard breaking, harder > 0 else { return }
        sound.userInput(simulated: demo)
        if demo { automaticRound = true }
        interactionVersion &+= 1
        if Int(next * 5) > Int((next - harder) * 5) { sound.squish() }
        if overflowing && !spilledByFold && next >= 0.3 && fountains.count < 8 {
            spilledByFold = true
            fountains.append((at: heart, left: 8))
        }
        for i in shards.indices {
            let c = shards[i].center
            let near = max(0, 1 - abs((pinchAcross ? c.x : c.y) - 0.5) * 2)
            strain(i, harder * (0.45 + 1.8 * near * near))
        }
        settleShell(fromTouch: false)
    }

    func tear(_ a: CGPoint, _ b: CGPoint, by growth: CGFloat) {
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let length = max(hypot(b.x - a.x, b.y - a.y), 0.001)
        let ux = (b.x - a.x) / length, uy = (b.y - a.y) / length
        for i in shards.indices {
            let ox = shards[i].center.x - mid.x, oy = shards[i].center.y - mid.y
            if abs(ox * ux + oy * uy) < 0.09 && abs(oy * ux - ox * uy) < 0.45 {
                strain(i, growth * 9)
            }
        }
        settleShell()
    }


    private func bodyPoint(_ p: CGPoint) -> CGPoint {
        let frame = bodyFrame
        return CGPoint(x: (p.x - frame.minX) / frame.width, y: (p.y - frame.minY) / frame.height)
    }

    private func resetGrip() {
        fingerGap = nil
        grabGap = nil
        gripIDs.removeAll()
    }

    private func engage(_ id: ObjectIdentifier, at p: CGPoint) {
        guard mask.covers(p) else { return }
        waitingForContact.remove(id)
        fingers[id] = Finger(point: p, drag: .zero)
        bumps.append(0)
        sound.squish()
        if overflowing && fountains.count < 8 { fountains.append((at: p, left: 8)) }
        press(at: p)
    }

    func touchBegan(_ id: ObjectIdentifier, at location: CGPoint) {
        guard fingers[id] == nil, waitingForContact.insert(id).inserted else { return }
        sound.userInput(simulated: id == ObjectIdentifier(hand))
        interactionVersion &+= 1
        engage(id, at: bodyPoint(location))
    }

    func touchMoved(_ id: ObjectIdentifier, to location: CGPoint) {
        let p = bodyPoint(location)
        guard var finger = fingers[id] else {
            if waitingForContact.contains(id) { engage(id, at: p) }
            return
        }
        finger.drag.dx += p.x - finger.point.x
        finger.drag.dy += p.y - finger.point.y
        finger.point = p
        fingers[id] = finger
    }

    func touchEnded(_ id: ObjectIdentifier, cancelled: Bool = false) {
        let finger = fingers.removeValue(forKey: id)
        if finger == nil && waitingForContact.remove(id) == nil { return }
        if gripIDs.contains(id) { resetGrip() }
        if cancelled { finishedUnderFinger = false }
        if finishedUnderFinger && handsOff {
            finishedUnderFinger = false
            onManualFinish?()
        }
        guard let finger, mask.covers(finger.point) else { return }
        released.append(Dent(point: finger.point, age: 0, depth: Self.depth(held: finger.held)))
    }

    func press(at p: CGPoint) {
        for i in shards.indices {
            let d = hypot(shards[i].center.x - p.x, shards[i].center.y - p.y)
            if d < 0.13 { strain(i, 0.95 * (1 - d / 0.13)) }
        }
        settleShell()
    }

    private func settleShell(fromTouch: Bool = true) {
        let wasDamaged = hasDamage
        let before = stateVersion
        var outer = shards, deeper = inner
        var broken = settle(&outer, flavor)
        if let under { broken += settle(&deeper, under) }
        shards = outer
        inner = deeper
        guard !broken.isEmpty else {
            if stateVersion != before { sound.tick() }
            if !wasDamaged && hasDamage { report() }
            return
        }
        sound.crunch()
        stateVersion += 1
        if !automaticRound { celebrate(broken) }
        report()
        let shell = progress
        if !overflowing && shell.total > 0 && shell.left == 0 {
            overflowing = true
            finishedUnderFinger = fromTouch && !automaticRound && !fingers.isEmpty
            fountains.append((at: heart, left: 48))
        }
    }

    private static let candy: [SIMD3<Float>] = [SIMD3(1.0, 0.82, 0.30), SIMD3(0.50, 0.76, 1.0), SIMD3(0.55, 0.90, 0.66),
                                                SIMD3(0.78, 0.66, 1.0), SIMD3(1.0, 0.96, 0.93), SIMD3(1.0, 0.50, 0.62)]

    private var heart: CGPoint {
        let middle = CGPoint(x: 0.5, y: 0.55)
        if flesh.covers(middle) { return middle }
        var best = middle
        var nearest = CGFloat.infinity
        for x in stride(from: CGFloat(0.05), through: 0.95, by: 0.05) {
            for y in stride(from: CGFloat(0.05), through: 0.95, by: 0.05) {
                let away = hypot(x - middle.x, y - middle.y)
                if away < nearest && flesh.covers(CGPoint(x: x, y: y)) { (best, nearest) = (CGPoint(x: x, y: y), away) }
            }
        }
        return best
    }

    private func spill() {
        guard let waiting = fountains.first else { return }
        let now = min(waiting.left, 5)
        if waiting.left > now { fountains[0].left -= now } else { fountains.removeFirst() }
        let x = Float(waiting.at.x - 0.5), y = Float(0.5 - waiting.at.y), ground = 0.5 - crumbFoot
        for _ in 0..<now {
            var at = CGPoint(x: waiting.at.x + CGFloat.random(in: -0.04...0.04), y: waiting.at.y + CGFloat.random(in: -0.04...0.04))
            if !flesh.covers(at) { at = flesh.covers(waiting.at) ? waiting.at : heart }
            let place = SIMD3<Float>(Float(at.x - 0.5), Float(0.5 - at.y), 0.3)
            let speed = SIMD3<Float>(x * 0.8 + Float.random(in: -0.6...0.6), Float.random(in: 0.45...1.5),
                                     Float.random(in: -0.02...(stand ? 0.1 : 0.2)))
            let colour = Bool.random() ? flavor.wax : Self.candy[Int.random(in: 0..<Self.candy.count)]
            beads.append(Bead(position: place, velocity: speed, colour: colour, radius: Float.random(in: 0.015...0.027),
                              floor: ground + Float.random(in: (stand ? -0.01 : -0.04)...0.02)))
        }
        if beads.count > 96 { beads.removeFirst(beads.count - 96) }
        sound.pop()
    }

    private func settle(_ layer: inout [Shard], _ coat: Flavor) -> [Shard] {
        var broken: [Shard] = []
        for i in layer.indices where !layer[i].gone {
            if !layer[i].cracked && layer[i].stress > 0.34 {
                layer[i].cracked = true
                hasDamage = true
                stateVersion += 1
            }
            if layer[i].stress > 1 {
                layer[i].gone = true
                broken.append(layer[i])
                drop(layer[i], coat)
                if layer[i].weight > 0 { countBreak() }
            }
        }
        let left = layer.reduce(0) { $0 + ($1.gone ? 0 : $1.weight) }
        if !broken.isEmpty && left * 25 < layer.reduce(0, { $0 + $1.weight }) {
            for i in layer.indices where !layer[i].gone {
                layer[i].gone = true
                broken.append(layer[i])
                drop(layer[i], coat)
            }
        }
        return broken
    }

    private func celebrate(_ broken: [Shard]) {
        let seen = broken.filter { $0.weight > 0 }
        guard !seen.isEmpty else { return }
        var points = 0
        var x: CGFloat = 0, y: CGFloat = 0
        for shard in seen {
            points += shard.weight * 10
            x += shard.center.x / CGFloat(seen.count)
            y += shard.center.y / CGFloat(seen.count)
        }
        let frame = bodyFrame
        onBreak?(points, seen.count, CGPoint(x: frame.minX + x * frame.width, y: frame.minY + y * frame.height))
    }

    private func drop(_ shard: Shard, _ coat: Flavor) {
        guard shard.weight > 0 else { return }
        lastFlake += 1
        var flake = Flake(id: lastFlake, shard: shard, coat: coat, floor: 0.5 - crumbFoot + Float.random(in: -0.035...0.015))
        let offset = displacement(at: shard.center)
        flake.position = SIMD3(Float(offset.x), -Float(offset.y), 0)
        let outX = Float(shard.center.x - 0.5), outY = Float(0.53 - shard.center.y)
        flake.velocity = SIMD3(outX * 0.55 + Float.random(in: -0.08...0.08), outY * 0.5 + Float.random(in: 0.2...0.65),
                               Float.random(in: 0.1...0.35))
        flake.spin = SIMD3(Float.random(in: -6...6), Float.random(in: -6...6), Float.random(in: -4...4))
        flakes.append(flake)
        if flakes.count > 36, let old = flakes.firstIndex(where: { $0.settled }) { flakes.remove(at: old) }
    }


    var warp: [SIMD2<Float>] {
        (0..<dx.count).map { SIMD2(Float(dx[$0]), Float(dy[$0])) }
    }

    private static func depth(held: Float) -> Float { 0.055 * min(1, 0.4 + held / 0.1) }

    var dents: [SIMD4<Float>] {
        var list: [SIMD4<Float>] = []
        for finger in fingers.values where list.count < 4 && mask.covers(finger.point) {
            list.append(SIMD4(Float(finger.point.x), Float(finger.point.y), 0.085, Self.depth(held: finger.held)))
        }
        for dent in released.reversed() where list.count < 4 {
            let now = dent.depth * exp(-7 * dent.age) * cos(22 * dent.age)
            list.append(SIMD4(Float(dent.point.x), Float(dent.point.y), 0.085, now))
        }
        return list
    }

    var squash: SIMD2<Float> {
        var s: Float = 0
        for age in bumps { s += 0.04 * exp(-7 * age) * cos(22 * age) }
        if landing >= 0.3 && landing < 1.2 {
            let t = landing - 0.3
            s += 0.11 * exp(-12 * t) * sin(24 * t)
        }
        s = min(max(s, -0.14), 0.14)
        return SIMD2(1 + s, 1 - s)
    }

    var lift: Float {
        guard landing < 0.3 else { return 0 }
        let t = landing / 0.3
        return 0.2 * (1 - t * t)
    }


    private func displacement(at p: CGPoint) -> CGPoint {
        let n = CGFloat(cells)
        let fx = min(max(p.x * n, 0), n - 0.0001), fy = min(max(p.y * n, 0), n - 0.0001)
        let i = Int(fx), j = Int(fy)
        let a = fx - CGFloat(i), b = fy - CGFloat(j)
        let k = j * (cells + 1) + i, k2 = k + cells + 1
        func mix(_ v: [CGFloat]) -> CGFloat { (v[k] * (1 - a) + v[k + 1] * a) * (1 - b) + (v[k2] * (1 - a) + v[k2 + 1] * a) * b }
        return CGPoint(x: mix(dx), y: mix(dy))
    }

    private func step(_ dt: CGFloat) {
        let stiffness: CGFloat = 170, damping: CGFloat = 9, spread: CGFloat = 520, push: CGFloat = 26, radius: CGFloat = 0.19
        let row = cells + 1
        var lx = [CGFloat](repeating: 0, count: dx.count), ly = lx
        for j in 1..<cells {
            for i in 1..<cells {
                let k = j * row + i
                lx[k] = (dx[k - 1] + dx[k + 1] + dx[k - row] + dx[k + row]) / 4 - dx[k]
                ly[k] = (dy[k - 1] + dy[k + 1] + dy[k - row] + dy[k + row]) / 4 - dy[k]
            }
        }
        stretch(dt)
        let axis = pullAxis, thin = 1 / max(pull, 0.1).squareRoot()
        let stretchedX = pull * axis.dx * axis.dx + thin * axis.dy * axis.dy
        let stretchedY = pull * axis.dy * axis.dy + thin * axis.dx * axis.dx
        let widest = (pinchAcross ? 1 - 0.42 * pinch : 1 + 0.30 * pinch) * max(stretchedX, 1)
        let fit = min(1, across * 0.98 / max(side * 0.92 * widest, 1), max(free, side) / max(side * 0.92 * stretchedY, 1))
        func folded(_ u: CGFloat, _ v: CGFloat) -> (CGFloat, CGFloat) {
            let d = min(max(((pinchAcross ? u : v) - 0.5) / 0.42, -1), 1)
            let bulge = 1 + pinch * (0.36 * (1 - d * d) - 0.06), close = 1 - 0.42 * pinch
            let wide = pinchAcross ? close : bulge, tall = pinchAcross ? bulge : close
            let x = u - 0.5, y = v - 0.5, along = x * axis.dx + y * axis.dy
            let sx = thin * x + (pull - thin) * along * axis.dx, sy = thin * y + (pull - thin) * along * axis.dy
            return (sx * wide * fit - x, sy * tall * fit - y)
        }
        for j in 0...cells {
            for i in 0...cells {
                let k = j * row + i
                let u = CGFloat(i) / CGFloat(cells), v = CGFloat(j) / CGFloat(cells)
                let (tx, ty) = folded(u, v)
                if i == 0 || j == 0 || i == cells || j == cells {
                    dx[k] = tx
                    dy[k] = ty
                    continue
                }
                var fx = -stiffness * (dx[k] - tx) - damping * vx[k] + spread * lx[k]
                var fy = -stiffness * (dy[k] - ty) - damping * vy[k] + spread * ly[k]
                for finger in fingers.values {
                    let qx = CGFloat(i) / CGFloat(cells) + dx[k] - finger.point.x
                    let qy = CGFloat(j) / CGFloat(cells) + dy[k] - finger.point.y
                    let d = hypot(qx, qy)
                    if d >= radius { continue }
                    let near = 1 - d / radius
                    let w = near * near
                    fx += qx / (d + 0.02) * w * push
                    fy += qy / (d + 0.02) * w * push
                    vx[k] += finger.drag.dx * w * 5
                    vy[k] += finger.drag.dy * w * 5
                }
                vx[k] += fx * dt
                vy[k] += fy * dt
                dx[k] += vx[k] * dt
                dy[k] += vy[k] * dt
            }
        }
    }

    private func stretch(_ dt: CGFloat) {
        var target: CGFloat = 1
        if fingers.count == 2 {
            let p = fingers.values.map(\.point)
            let gap = max(hypot(p[1].x - p[0].x, p[1].y - p[0].y), 0.001)
            let start = grabGap ?? gap
            grabGap = start
            target = min(max(1 + (gap - start) / max(start, 0.25), 0.75), 1.45)
            pullAxis = CGVector(dx: (p[1].x - p[0].x) / gap, dy: (p[1].y - p[0].y) / gap)
        } else {
            grabGap = nil
        }
        pullSpeed += (-170 * (pull - target) - 9 * pullSpeed) * dt
        pull += pullSpeed * dt
    }

    private func rub() {
        let points = fingers.values.map(\.point)
        if points.count == 2 {
            let gap = hypot(points[0].x - points[1].x, points[0].y - points[1].y)
            if let last = fingerGap, gap > last { tear(points[0], points[1], by: gap - last) }
            fingerGap = gap
        } else {
            fingerGap = nil
        }
        guard !fingers.isEmpty else { return }
        for (key, finger) in fingers {
            let speed = hypot(finger.drag.dx, finger.drag.dy)
            for i in shards.indices {
                let d = hypot(shards[i].center.x - finger.point.x, shards[i].center.y - finger.point.y)
                if d < 0.14 { strain(i, (1 - d / 0.14) * (0.045 + speed * 16)) }
            }
            fingers[key]?.drag = .zero
        }
        settleShell()
    }

    private func age(_ dt: Float) {
        landing += dt
        bumps = bumps.map { $0 + dt }.filter { $0 < 0.8 }
        released = released.map { Dent(point: $0.point, age: $0.age + dt, depth: $0.depth) }.filter { $0.age < 0.8 }
        for key in fingers.keys { fingers[key]?.held += dt }
    }

    private func fall(_ dt: Float) {
        let room = max(0.2, Float(size.width / side) / 2 - 0.1)
        let edge = stand ? min(Self.plateReach, room) : room
        for i in beads.indices where !beads[i].settled {
            beads[i].velocity.y -= 2.8 * dt
            beads[i].position += beads[i].velocity * dt
            if abs(beads[i].position.x) > edge {
                if beads[i].position.x * beads[i].velocity.x > 0 { beads[i].velocity.x *= -0.7 }
                beads[i].position.x = beads[i].position.x > 0 ? edge : -edge
            }
            let rest = beads[i].floor + beads[i].radius
            guard beads[i].velocity.y < 0, beads[i].position.y <= rest else { continue }
            let speed = beads[i].velocity
            beads[i].position.y = rest
            beads[i].velocity = SIMD3(speed.x * 0.7, -speed.y * 0.42, speed.z * 0.5)
            if beads[i].velocity.y < 0.2 {
                beads[i].settled = true
                beads[i].velocity = SIMD3<Float>(0, 0, 0)
            }
        }
        for i in flakes.indices where !flakes[i].settled {
            flakes[i].velocity.y -= 2.8 * dt
            flakes[i].position += flakes[i].velocity * dt
            flakes[i].angles += flakes[i].spin * dt
            let startX = Float(flakes[i].shard.center.x - 0.5), startY = Float(0.5 - flakes[i].shard.center.y)
            let x = startX + flakes[i].position.x
            if abs(x) > edge && x * flakes[i].velocity.x > 0 { flakes[i].velocity.x *= -Float.random(in: 0.3...1.1) }
            guard flakes[i].velocity.y < 0, startY + flakes[i].position.y <= flakes[i].floor else { continue }
            flakes[i].settled = true
            flakes[i].position.y = flakes[i].floor - startY
            let landed = startX + flakes[i].position.x
            let inside = abs(landed) > edge ? (landed < 0 ? -1 : 1) * (edge - Float.random(in: 0...0.07)) : landed
            flakes[i].position.x = inside - startX
            let tip = Float.random(in: 0.85...1.1) * (Bool.random() ? 1 : -1)
            flakes[i].angles = SIMD3(tip, Float.random(in: -3.1...3.1), Float.random(in: -0.2...0.2))
        }
    }

    func advance(to time: TimeInterval) {
        let elapsed = min(max(time - lastTime, 0), 0.05)
        lastTime = time
        if let t = reel {
            reel = t + elapsed
            play(t + elapsed)
        }
        if fingers.count == 2 {
            if gripIDs.isEmpty { gripIDs = Set(fingers.keys) }
        } else if !gripIDs.isEmpty {
            resetGrip()
        }
        accumulator += elapsed
        while accumulator >= 1.0 / 120 {
            step(1.0 / 120)
            accumulator -= 1.0 / 120
        }
        rub()
        if combo > 0 && CACurrentMediaTime() - lastBreak > 1.5 { endCombo() }
        age(Float(elapsed))
        spill()
        fall(Float(elapsed))
    }
}
