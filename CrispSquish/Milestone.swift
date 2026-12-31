import CoreImage
import UIKit

enum Distribution {
    static var isStoreCopy: Bool {
        return false
    }
}

struct ReviewCadence {
    let defaults: UserDefaults
    let version: String
    static let cooldown: TimeInterval = 120 * 24 * 60 * 60

    private var finishes: Int { defaults.integer(forKey: "review.manualFinishes") }

    func finishedRound() {
        defaults.set(min(3, finishes + 1), forKey: "review.manualFinishes")
    }

    func eligible(at now: Date) -> Bool {
        guard finishes >= 3, !version.isEmpty, defaults.string(forKey: "review.version") != version else { return false }
        guard let last = defaults.object(forKey: "review.lastRequest") as? Date else { return true }
        return now.timeIntervalSince(last) >= Self.cooldown
    }

    func recordRequest(at now: Date) {
        defaults.set(now, forKey: "review.lastRequest")
        defaults.set(version, forKey: "review.version")
        defaults.set(0, forKey: "review.manualFinishes")
    }
}

enum MilestoneCard {
    static let destination = "https://example.invalid/"

    private static func code() -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(destination.utf8), forKey: "inputMessage")
        filter.setValue("Q", forKey: "inputCorrectionLevel")
        guard let grid = filter.outputImage else { return nil }
        return CIContext().createCGImage(grid, from: grid.extent)
    }

    static func render(combo: Int, storeCopy: Bool) -> UIImage? {
        guard combo > 0 else { return nil }
        let qr = storeCopy ? code() : nil
        guard !storeCopy || qr != nil else { return nil }
        let canvas = CGSize(width: 1080, height: 1350)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: canvas, format: format).image { renderer in
            let context = renderer.cgContext
            let berry = UIColor(red: 0.73, green: 0.12, blue: 0.32, alpha: 1)
            let cocoa = UIColor(red: 0.25, green: 0.13, blue: 0.14, alpha: 1)
            let pink = UIColor(red: 1, green: 0.72, blue: 0.77, alpha: 1)
            let cream = UIColor(red: 1, green: 0.96, blue: 0.88, alpha: 1)
            cream.setFill()
            renderer.fill(CGRect(origin: .zero, size: canvas))
            let center = CGPoint(x: 540, y: qr == nil ? 670 : 490)
            for i in 0..<24 {
                if qr != nil && (16...20).contains(i) { continue }
                let angle = CGFloat(i) * .pi / 12
                context.saveGState()
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: angle)
                let colors = [pink, UIColor(red: 1, green: 0.75, blue: 0.27, alpha: 1),
                              UIColor(red: 0.39, green: 0.76, blue: 0.71, alpha: 1)]
                colors[i % colors.count].setFill()
                UIBezierPath(roundedRect: CGRect(x: 378, y: -12, width: i.isMultiple(of: 2) ? 72 : 38, height: 24),
                             cornerRadius: 12).fill()
                context.restoreGState()
            }
            let disc = CGRect(x: 198, y: center.y - 342, width: 684, height: 684)
            pink.setFill()
            context.fillEllipse(in: disc.offsetBy(dx: 0, dy: 20))
            UIColor.white.setFill()
            context.fillEllipse(in: disc)
            func text(_ value: String, y: CGFloat, size: CGFloat, color: UIColor, width: CGFloat) {
                let font = UIFont.systemFont(ofSize: size, weight: .black)
                let line = value as NSString
                let measured = line.size(withAttributes: [.font: font])
                let fitted = font.withSize(size * min(1, width / max(1, measured.width)))
                let rect = line.size(withAttributes: [.font: fitted])
                line.draw(at: CGPoint(x: (canvas.width - rect.width) / 2, y: y - rect.height / 2),
                          withAttributes: [.font: fitted, .foregroundColor: color])
            }
            text(String(localized: "手动连击"), y: center.y - 135, size: 62, color: cocoa, width: 484)
            text("×\(combo)", y: center.y + 48, size: 210, color: berry, width: 588)
            text(String(localized: "#咔嚓捏捏"), y: qr == nil ? 1210 : 76, size: 62, color: berry, width: 900)
            if let qr {
                let pitch = 2 * (190 / (qr.width + 8))
                let side = CGFloat(qr.width * pitch)
                UIColor.white.setFill()
                context.fill(CGRect(x: 348, y: 944, width: 384, height: 384))
                context.interpolationQuality = .none
                UIImage(cgImage: qr).draw(in: CGRect(x: 540 - side / 2, y: 1136 - side / 2, width: side, height: side))
            }
        }
    }
}
