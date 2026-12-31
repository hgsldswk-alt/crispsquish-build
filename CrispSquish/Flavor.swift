import UIKit

struct Flavor: Identifiable {
    enum Style: Int { case plain, fade, swirl, glitter, sprinkles }

    let id: Int
    let name: String
    let wax: SIMD3<Float>
    var style = Style.plain
    var second = SIMD3<Float>(1, 1, 1)

    static let all = [
        Flavor(id: 0, name: "草莓", wax: SIMD3(0.98, 0.45, 0.62)),
        Flavor(id: 1, name: "抹茶", wax: SIMD3(0.55, 0.83, 0.45)),
        Flavor(id: 2, name: "苏打", wax: SIMD3(0.45, 0.68, 0.98)),
        Flavor(id: 3, name: "焦糖", wax: SIMD3(0.98, 0.72, 0.36)),
        Flavor(id: 4, name: "芋泥", wax: SIMD3(0.74, 0.60, 0.93)),
        Flavor(id: 5, name: "奶白", wax: SIMD3(0.97, 0.94, 0.88)),
        Flavor(id: 6, name: "黑巧", wax: SIMD3(0.47, 0.29, 0.21)),
        Flavor(id: 7, name: "晚霞", wax: SIMD3(1.00, 0.64, 0.45), style: .fade, second: SIMD3(0.70, 0.50, 0.96)),
        Flavor(id: 8, name: "云朵", wax: SIMD3(0.45, 0.68, 0.99), style: .swirl, second: SIMD3(0.98, 0.98, 0.97)),
        Flavor(id: 9, name: "星空", wax: SIMD3(0.22, 0.20, 0.52), style: .glitter, second: SIMD3(0.52, 0.30, 0.72)),
        Flavor(id: 10, name: "金砂", wax: SIMD3(0.95, 0.66, 0.22), style: .glitter, second: SIMD3(0.99, 0.80, 0.40)),
        Flavor(id: 11, name: "彩针", wax: SIMD3(0.99, 0.93, 0.87), style: .sprinkles),
    ]
}
