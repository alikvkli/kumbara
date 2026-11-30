/// Kategori düzenleyicide seçilebilen SF Symbol'ler, gruplu. Uygulama ve UI test hedefi birlikte
/// derler; `SymbolNameTests` her adın cihazda var olduğunu doğrular (geçersiz ad boş görünür).
enum CategorySymbols {
    struct Group: Hashable {
        let title: String
        let symbols: [String]
    }

    static let groups: [Group] = [
        Group(title: "Alışveriş", symbols: [
            "cart", "bag", "basket", "carrot", "tshirt", "shoe", "handbag", "gift",
            "tag", "creditcard", "giftcard", "shippingbox",
        ]),
        Group(title: "Yeme içme", symbols: [
            "fork.knife", "fork.knife.circle", "cup.and.saucer", "takeoutbag.and.cup.and.straw",
            "wineglass", "birthday.cake", "mug", "frying.pan",
        ]),
        Group(title: "Ulaşım", symbols: [
            "car", "car.side", "fuelpump", "tram", "bus", "bicycle", "airplane", "parkingsign",
            "scooter", "ferry", "wrench.and.screwdriver", "steeringwheel",
        ]),
        Group(title: "Ev ve faturalar", symbols: [
            "house", "key", "building.2", "bolt", "flame", "drop", "wifi", "phone",
            "lightbulb", "sofa", "bed.double", "washer", "hammer", "paintbrush",
        ]),
        Group(title: "Sağlık ve bakım", symbols: [
            "cross.case", "pills", "stethoscope", "heart", "bubbles.and.sparkles", "scissors",
            "figure.run", "dumbbell", "eyeglasses", "mouth",
        ]),
        Group(title: "Eğlence ve eğitim", symbols: [
            "play.rectangle.on.rectangle", "theatermasks", "gamecontroller", "music.note", "film",
            "book", "graduationcap", "ticket", "camera", "sportscourt", "beach.umbrella", "tent",
        ]),
        Group(title: "Aile ve yaşam", symbols: [
            "person", "person.2", "figure.and.child.holdinghands", "stroller", "pawprint",
            "leaf", "gift", "hands.and.sparkles",
        ]),
        Group(title: "Para ve iş", symbols: [
            "banknote", "briefcase", "building", "building.columns", "percent", "chart.line.uptrend.xyaxis",
            "dollarsign.circle", "turkishlirasign.circle", "doc.text", "laptopcomputer", "iphone",
            "arrow.triangle.2.circlepath",
        ]),
        Group(title: "Diğer", symbols: [
            "circle", "star", "flag", "bookmark", "globe", "sparkles", "ellipsis.circle",
            "questionmark.circle",
        ]),
    ]

    static var all: [String] {
        var seen = Set<String>()
        return groups.flatMap(\.symbols).filter { seen.insert($0).inserted }
    }
}
