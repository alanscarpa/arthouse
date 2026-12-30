import SwiftUI

/// What the server sells, and what this person has ordered.
@MainActor
final class Shop: ObservableObject {
    struct Catalog: Decodable {
        struct Kind: Decodable { let id: String; let about: String; let sizes: [Size] }
        struct Size: Decodable { let id: String; let price: Int; let more: Int }
        let buying: Bool
        let test: Bool
        let kinds: [Kind]
    }

    struct Order: Decodable, Identifiable {
        struct Item: Decodable {
            struct Art: Decodable { let id: String; let title: String }
            let kind: String
            let size: String
            let frame: String?
            let price: Int
            let art: Art?

            var words: String {
                let print = PrintKind(rawValue: kind)?.name.lowercased() ?? kind
                return "\(art?.title ?? "Your photo"), \(PrintSize.with(id: size)?.name ?? size) \(print)\(frame.map { ", \($0)" } ?? "")"
            }
        }

        let id: String
        let status: String
        let items: [Item]
        let price: Int
        let test: Bool
        let tracking: URL?
        let paidAt: Double?

        var isPaid: Bool { !["new", "photo", "checkout", "expired"].contains(status) }
        var isOver: Bool { status == "expired" }

        var words: String {
            switch status {
            case "paid", "printing": return "Being made"
            case "shipped": return "On its way"
            case "refunded": return "Refunded"
            case "problem": return "We’re looking into this order"
            default: return "Not paid"
            }
        }
    }

    private struct Orders: Decodable { let orders: [Order] }
    private struct Checkout: Decodable { let url: URL }

    @Published private(set) var catalog: Catalog?
    @Published private(set) var orders: [Order] = []
    /// Debug builds only: made-up prices and a payment that never leaves the phone, so buying can be
    /// tried before anything is for sale, and a debug build can't charge anyone.
    @Published private(set) var isPractice = false

    // MARK: Prices

    private func entry(_ product: Product) -> Catalog.Size? {
        guard let catalog, catalog.buying else { return nil }
        return catalog.kinds.first { $0.id == product.kind.id }?.sizes.first { $0.id == product.size.id }
    }

    /// nil when this isn't sold, buying is off, or there is no connection. The app then just previews.
    func price(_ product: Product) -> Int? { entry(product)?.price }

    /// What these cost together: the dearest at its full price, the others at their lower one
    /// (pricesOf in functions/catalog.js). The server works it out again and has the last word.
    func total(_ products: [Product]) -> Int? {
        let entries = products.compactMap { entry($0) }
        guard !entries.isEmpty, entries.count == products.count, let top = entries.max(by: { $0.price < $1.price }) else { return nil }
        return entries.reduce(0) { $0 + $1.more } + top.price - top.more
    }

    var isTest: Bool { catalog?.test ?? false }
    var isOpen: Bool { catalog?.buying ?? false }

    static func money(_ cents: Int) -> String {
        (Double(cents) / 100).formatted(.currency(code: "USD").precision(.fractionLength(cents % 100 == 0 ? 0 : 2)))
    }

    /// What this can be bought as, the cheapest first. Without prices: every size it comes in, as a poster.
    func choices(_ hanging: Hanging) -> [Product] {
        let frame = hanging.product.frame
        guard isOpen else { return hanging.sizes.map { Product(kind: .poster, size: $0, frame: frame) } }
        let all = PrintKind.allCases.flatMap { kind in hanging.sizes.map { Product(kind: kind, size: $0, frame: frame) } }
        // A set hangs side by side, so it comes in the smallest sizes.
        let fits = hanging.isSet ? all.filter { $0.size.width <= 12 } : all
        let sold = fits.compactMap { product in price(product).map { (product: product, price: $0) } }
        return sold.enumerated().sorted { ($0.element.price, $0.offset) < ($1.element.price, $1.offset) }.map(\.element.product)
    }

    /// How a piece hangs before anyone picks a size: a poster, the biggest that is sold up to this wide.
    func shown(_ piece: ArtPiece, upTo width: Double) -> Product {
        let sold = piece.sizes.filter { id in PrintSize.with(id: id).map { price(Product(size: $0)) != nil } ?? false }
        return .poster(sold.isEmpty ? piece.sizes : sold, upTo: width)
    }

    /// The second cheapest: big enough to fill a wall.
    func usual(_ hanging: Hanging) -> Product? {
        let all = choices(hanging)
        return all.count > 1 && !hanging.isSet ? all[1] : all.first
    }

    /// "from $30", for a piece in a row.
    func from(_ piece: ArtPiece) -> String? {
        var least: Int?
        for kind in PrintKind.allCases {
            for size in piece.sizes.compactMap({ PrintSize.with(id: $0) }) {
                if let price = price(Product(kind: kind, size: size)) { least = min(least ?? price, price) }
            }
        }
        return least.map { "from \(Shop.money($0))" }
    }

    func total(_ hanging: Hanging) -> Int? { total(hanging.subjects.map { _ in hanging.product }) }

    // MARK: The server

    func open() async {
        guard Backend.isReady else { return practice() }
        do {
            catalog = try JSONDecoder().decode(Catalog.self, from: try await Backend.call("GET", "v1/catalog"))
        } catch {
            PhoneLog.step("shop stays closed", ["error": LogText.reason(error)])
        }
        practice()
    }

    #if DEBUG
    /// On: checkout stays a pretend one even with the server up. Off: a server that sells in test mode
    /// is used, with Stripe's test cards.
    private let practiceOnly = true
    #endif

    /// A debug build never uses a shop that takes real money.
    private func practice() {
        #if DEBUG
        if practiceOnly == false, let catalog, catalog.buying, catalog.test { return }
        func size(_ id: String, _ price: Int, _ more: Int) -> Catalog.Size { Catalog.Size(id: id, price: price, more: more) }
        isPractice = true
        catalog = Catalog(buying: true, test: true, kinds: [
            Catalog.Kind(id: "poster", about: "", sizes: [size("12x16", 3000, 1000), size("18x24", 4000, 3000)]),
            Catalog.Kind(id: "framed", about: "", sizes: [size("12x16", 6000, 5000)]),
        ])
        #endif
    }

    func loadOrders() async throws {
        orders = try JSONDecoder().decode(Orders.self, from: try await Backend.call("GET", "v1/orders")).orders
    }

    func order(_ id: String) async throws -> Order {
        try JSONDecoder().decode(Order.self, from: try await Backend.call("GET", "v1/orders/\(id)"))
    }

    /// Makes the order, sends the photos in it and gives back the payment page.
    func checkout(_ hanging: Hanging) async throws -> (id: String, page: URL) {
        guard !isPractice else { throw Backend.Failure.notReady }
        let (subjects, product) = (hanging.subjects, hanging.product)
        let asked: [[String: Any]] = subjects.map { subject in
            var want: [String: Any] = ["kind": product.kind.id, "size": product.size.id]
            if product.kind == .framed { want["frame"] = product.frame.id }
            if let art = subject.art { want["art"] = art.id } else { want["landscape"] = subject.landscape }
            if subject.look != nil { want["look"] = true }
            return want
        }
        // The server makes the print files of our own art in this call, which takes it a while.
        let order = try JSONDecoder().decode(Order.self, from: try await Backend.call("POST", "v1/orders", json: ["items": asked], timeout: 90))
        for (n, subject) in subjects.enumerated() {
            guard case .photo(let picture) = subject.source else { continue }
            let crop = subject.crop(for: product.size)
            let file = try await Task.detached(priority: .userInitiated) { try picture.printFile(crop) }.value
            _ = try await Backend.call("PUT", "v1/orders/\(order.id)/photo/\(n)", jpeg: file, timeout: 120)
        }
        let checkout = try JSONDecoder().decode(Checkout.self, from: try await Backend.call("POST", "v1/orders/\(order.id)/checkout", json: [:]))
        // The photos go to our server and the money to Stripe, and nowhere else.
        guard checkout.url.scheme == "https", checkout.url.host() == "checkout.stripe.com" else {
            PhoneLog.fail("payment page from somewhere else")
            throw Backend.Failure.said(0, "Something went wrong. Nothing was charged.")
        }
        Track.event(.checkoutOpened, ["count": subjects.count, "kind": product.kind.id, "size": product.size.id])
        return (order.id, checkout.url)
    }
}
