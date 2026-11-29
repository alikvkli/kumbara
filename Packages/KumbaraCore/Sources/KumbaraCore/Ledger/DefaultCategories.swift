import Foundation

/// İlk açılışta oluşturulan kategori seti (REQ-L5). İki seviyeli; kullanıcı düzenleyebilir.
///
/// `key` kalıcıdır (seed tekrarında ve iCloud birleştirmede tekilleştirme için); değiştirilmez.
/// `symbol` SF Symbols adıdır; alt kategori `nil` ise üstünkünü kullanır.
public struct CategorySeed: Hashable, Sendable {
    public var key: String
    public var kind: CategoryKind
    public var nameTR: String
    public var nameEN: String
    public var symbol: String?
    public var color: CategoryColor
    public var children: [CategorySeed]

    public func name(for locale: Locale) -> String {
        locale.language.languageCode?.identifier == "tr" ? nameTR : nameEN
    }
}

public enum DefaultCategories {
    private static func c(_ key: String, _ kind: CategoryKind, _ tr: String, _ en: String,
                          _ symbol: String?, _ color: CategoryColor, _ children: [CategorySeed] = []) -> CategorySeed {
        CategorySeed(key: key, kind: kind, nameTR: tr, nameEN: en, symbol: symbol, color: color, children: children)
    }

    private static func sub(_ key: String, _ kind: CategoryKind, _ tr: String, _ en: String,
                            _ color: CategoryColor, symbol: String? = nil) -> CategorySeed {
        CategorySeed(key: key, kind: kind, nameTR: tr, nameEN: en, symbol: symbol, color: color, children: [])
    }

    public static let expense: [CategorySeed] = [
        c("market", .expense, "Market", "Groceries", "cart", .green, [
            sub("market.food", .expense, "Gıda", "Food", .green, symbol: "carrot"),
            sub("market.household", .expense, "Ev ve temizlik", "Household", .green, symbol: "bubbles.and.sparkles"),
        ]),
        c("dining", .expense, "Yeme-içme", "Dining", "fork.knife", .orange, [
            sub("dining.restaurant", .expense, "Restoran", "Restaurants", .orange, symbol: "fork.knife.circle"),
            sub("dining.cafe", .expense, "Kafe", "Cafés", .orange, symbol: "cup.and.saucer"),
            sub("dining.delivery", .expense, "Paket servis", "Delivery", .orange, symbol: "takeoutbag.and.cup.and.straw"),
        ]),
        c("transport", .expense, "Ulaşım", "Transport", "car", .indigo, [
            sub("transport.fuel", .expense, "Yakıt", "Fuel", .indigo, symbol: "fuelpump"),
            sub("transport.public", .expense, "Toplu taşıma", "Public transit", .indigo, symbol: "tram"),
            sub("transport.taxi", .expense, "Taksi", "Taxi", .indigo, symbol: "car.side"),
            sub("transport.tolls", .expense, "Otopark ve otoyol", "Parking & tolls", .indigo, symbol: "parkingsign"),
        ]),
        c("housing", .expense, "Konut", "Housing", "house", .brown, [
            sub("housing.rent", .expense, "Kira", "Rent", .brown, symbol: "key"),
            sub("housing.dues", .expense, "Aidat", "HOA dues", .brown, symbol: "building.2"),
            sub("housing.electricity", .expense, "Elektrik", "Electricity", .brown, symbol: "bolt"),
            sub("housing.gas", .expense, "Doğalgaz", "Natural gas", .brown, symbol: "flame"),
            sub("housing.water", .expense, "Su", "Water", .brown, symbol: "drop"),
            sub("housing.internet", .expense, "İnternet ve telefon", "Internet & phone", .brown, symbol: "wifi"),
        ]),
        c("health", .expense, "Sağlık", "Health", "cross.case", .teal, [
            sub("health.pharmacy", .expense, "Eczane", "Pharmacy", .teal, symbol: "pills"),
            sub("health.doctor", .expense, "Doktor", "Doctor", .teal, symbol: "stethoscope"),
        ]),
        c("subscriptions", .expense, "Abonelikler", "Subscriptions", "play.rectangle.on.rectangle", .purple),
        c("clothing", .expense, "Giyim", "Clothing", "tshirt", .mint),
        c("education", .expense, "Eğitim", "Education", "graduationcap", .teal),
        c("entertainment", .expense, "Eğlence", "Entertainment", "theatermasks", .purple),
        c("personal", .expense, "Kişisel bakım", "Personal care", "scissors", .mint),
        c("gifts", .expense, "Hediye", "Gifts", "gift", .orange),
        c("other.expense", .expense, "Diğer", "Other", "ellipsis.circle", .gray),
    ]

    public static let income: [CategorySeed] = [
        c("salary", .income, "Maaş", "Salary", "banknote", .green),
        c("freelance", .income, "Ek gelir", "Side income", "briefcase", .teal),
        c("rental", .income, "Kira geliri", "Rental income", "building", .brown),
        c("interest", .income, "Faiz ve getiri", "Interest & returns", "percent", .indigo),
        c("gifts.income", .income, "Hediye", "Gifts", "gift", .orange),
        c("other.income", .income, "Diğer", "Other", "ellipsis.circle", .gray),
    ]

    public static var all: [CategorySeed] { expense + income }

    /// Varsayılan ikonu değişen kategoriler: anahtar → (eski kayıtlı değer, yeni). Eski değer "" ise üst
    /// kategoriden miras alıyordu. Yalnız kullanıcı ikonu değiştirmediyse (kayıtlı değer hâlâ eskiyse) güncellenir.
    public static let symbolUpdates: [String: (from: String, to: String)] = [
        "market.food": ("", "carrot"),
        "market.household": ("", "bubbles.and.sparkles"),
        "dining.restaurant": ("", "fork.knife.circle"),
        "transport.taxi": ("", "car.side"),
        "housing.rent": ("", "key"),
        "housing.dues": ("", "building.2"),
        "subscriptions": ("repeat", "play.rectangle.on.rectangle"),
        "education": ("book", "graduationcap"),
        "rental": ("house", "building"),
    ]

    /// Tüm anahtarlar (alt kategoriler dahil).
    public static var allKeys: [String] {
        all.flatMap { [$0.key] + $0.children.map(\.key) }
    }
}
