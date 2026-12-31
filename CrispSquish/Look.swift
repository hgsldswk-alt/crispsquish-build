import SwiftUI

enum Look: String {
    case table
    case shop
    case crystal

    var next: Look {
        switch self {
        case .table: return .shop
        case .shop: return .crystal
        case .crystal: return .table
        }
    }

    var backdrop: String {
        switch self {
        case .table: return "bgTable"
        case .shop: return "bgShop"
        case .crystal: return "bgCrystal"
        }
    }

    var stand: Bool { self == .shop }

    var nextSymbol: String {
        switch next {
        case .table: return "table.furniture"
        case .shop: return "storefront"
        case .crystal: return "sparkles"
        }
    }

    static var saved: Look { Look(rawValue: UserDefaults.standard.string(forKey: "look") ?? "") ?? .table }
}

enum Shop {
    static let cream = Color(red: 1.0, green: 0.95, blue: 0.88)
    static let peach = Color(red: 0.98, green: 0.87, blue: 0.76)
    static let gold = Color(red: 0.86, green: 0.66, blue: 0.40)
    static let glass = Color(red: 0.87, green: 0.95, blue: 0.97)
    static let glassRim = Color(red: 0.60, green: 0.79, blue: 0.86)

    static var board: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30)
        return shape
            .fill(LinearGradient(colors: [cream, peach], startPoint: .top, endPoint: .bottom))
            .overlay(shape.stroke(Color.white, lineWidth: 3))
            .shadow(color: Color(red: 0.45, green: 0.28, blue: 0.18).opacity(0.22), radius: 10, y: -3)
    }

    static var cabinet: some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        return shape
            .fill(LinearGradient(colors: [Color.white, glass], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .topLeading) {
                Capsule().fill(Color.white.opacity(0.9))
                    .frame(width: 70, height: 7)
                    .rotationEffect(.degrees(-20))
                    .offset(x: 10, y: 16)
            }
            .overlay(shape.stroke(glassRim, lineWidth: 2.5))
            .overlay(alignment: .bottom) {
                Capsule().fill(glassRim.opacity(0.55)).frame(height: 6).padding(.horizontal, 8).offset(y: -2)
            }
    }
}

enum Crystal {
    static let ink = Color(red: 0.34, green: 0.24, blue: 0.52)
    static let violet = Color(red: 0.55, green: 0.40, blue: 0.86)
    static let lavender = Color(red: 0.86, green: 0.82, blue: 0.99)
    static let pink = Color(red: 0.98, green: 0.62, blue: 0.80)

    static let rim = AngularGradient(colors: [Color.white, Color(red: 0.99, green: 0.80, blue: 0.90),
                                              Color(red: 0.79, green: 0.86, blue: 1.0), Color(red: 0.83, green: 0.98, blue: 0.92),
                                              Color(red: 1.0, green: 0.93, blue: 0.78), Color.white], center: .center)

    static var jelly: some View {
        Capsule()
            .fill(LinearGradient(colors: [pink, violet], startPoint: .leading, endPoint: .trailing))
            .overlay(alignment: .top) { Capsule().fill(Color.white.opacity(0.55)).frame(height: 14).padding(.horizontal, 18).padding(.top, 5) }
            .overlay(Capsule().stroke(Color.white.opacity(0.95), lineWidth: 2))
            .shadow(color: violet.opacity(0.35), radius: 8, y: 4)
    }
}

extension View {
    func sticker(_ on: Bool) -> some View {
        let edge = on ? Color.white : Color.clear
        return self
            .shadow(color: edge, radius: 0, x: 1.6, y: 0)
            .shadow(color: edge, radius: 0, x: -1.6, y: 0)
            .shadow(color: edge, radius: 0, x: 0, y: 1.6)
            .shadow(color: edge, radius: 0, x: 0, y: -1.6)
            .shadow(color: on ? Color(red: 0.4, green: 0.25, blue: 0.2).opacity(0.3) : .clear, radius: 2, y: 2)
    }
}
