import UIKit

enum Wax {
    static let made = 768

    struct Made {
        let photo: UIImage
        let coat: UIImage
    }

    static func make(_ photo: UIImage) -> Made {
        let n = made
        guard let planes = Surface.planes(photo, n) else { return Made(photo: photo, coat: photo) }
        let outline = shellOutline(toyOutline(planes.a, n), n)
        return Made(photo: photo, coat: picture(outline, n) ?? photo)
    }

    static func coat(toy index: Int) -> UIImage {
        UIImage(named: "coat\(index)") ?? make(Art.toy(index)).coat
    }

    static func toyOutline(_ alpha: [Float], _ n: Int) -> [Bool] {
        let solid = alpha.map { $0 > 0.43 }
        let grown = Surface.distance(solid.map { !$0 }, n).map { $0 <= 9 }
        let closed = zip(Surface.filled(Surface.distance(grown, n).map { $0 > 9 }, n), Surface.filled(solid, n)).map { $0 || $1 }
        return Surface.blur(closed.map { $0 ? Float(1) : 0 }, n, radius: 5).map { $0 > 0.5 }
    }

    static func shellOutline(_ body: [Bool], _ n: Int) -> [Bool] {
        let grown = Surface.distance(body.map { !$0 }, n).map { $0 <= 12 ? Float(1) : 0 }
        return Surface.blur(grown, n, radius: 10).map { $0 > 0.5 }
    }

    private static func picture(_ inside: [Bool], _ n: Int) -> UIImage? {
        let white = [Float](repeating: 255, count: n * n)
        let alpha = Surface.blur(inside.map { $0 ? Float(1) : 0 }, n, radius: 1, passes: 1)
        return Surface.image(white, white, white, alpha, n)
    }
}
