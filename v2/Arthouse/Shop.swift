import SwiftUI

/// What the server sells, what is in the basket, and what this person has ordered.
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

    /// One print someone wants.
    struct Item: Identifiable {
        let id = UUID()
        let subject: Subject
        let product: Product
    }

    private struct Orders: Decodable { let orders: [Order] }
    private struct Checkout: Decodable { let url: URL }

    @Published private(set) var catalog: Catalog?
    @Published private(set) var orders: [Order] = []
    @Published private(set) var basket: [Item] = []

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

    // MARK: The basket

    var room: Int { Hanging.most - basket.count }

    /// Puts everything on the wall into the basket. False if it doesn't fit in one order.
    func add(_ hanging: Hanging) -> Bool {
        guard hanging.subjects.count <= room else { return false }
        basket += hanging.subjects.map { Item(subject: $0, product: hanging.product) }
        Track.event(.addedToBasket, ["kind": hanging.product.kind.id, "size": hanging.product.size.id, "count": hanging.subjects.count])
        return true
    }

    func remove(_ item: Item) { basket.removeAll { $0.id == item.id } }
    func emptyBasket() { basket = [] }

    // MARK: The server

    func open() async {
        guard Backend.isReady else { return }
        do {
            catalog = try JSONDecoder().decode(Catalog.self, from: try await Backend.call("GET", "v1/catalog"))
        } catch {
            PhoneLog.step("shop stays closed", ["error": LogText.reason(error)])
        }
    }

    func loadOrders() async throws {
        orders = try JSONDecoder().decode(Orders.self, from: try await Backend.call("GET", "v1/orders")).orders
    }

    func order(_ id: String) async throws -> Order {
        try JSONDecoder().decode(Order.self, from: try await Backend.call("GET", "v1/orders/\(id)"))
    }

    /// Makes the order from the basket, sends the photos in it and gives back the payment page.
    func checkout() async throws -> (id: String, page: URL) {
        let items = basket
        let asked: [[String: Any]] = items.map { item in
            var want: [String: Any] = ["kind": item.product.kind.id, "size": item.product.size.id]
            if item.product.kind == .framed { want["frame"] = item.product.frame.id }
            if let art = item.subject.art { want["art"] = art.id } else { want["landscape"] = item.subject.landscape }
            if item.subject.look != nil { want["look"] = true }
            return want
        }
        // The server makes the print files of our own art in this call, which takes it a while.
        let order = try JSONDecoder().decode(Order.self, from: try await Backend.call("POST", "v1/orders", json: ["items": asked], timeout: 90))
        for (n, item) in items.enumerated() {
            guard case .photo(let picture) = item.subject.source else { continue }
            let crop = item.subject.crop(for: item.product.size)
            let file = try await Task.detached(priority: .userInitiated) { try picture.printFile(crop) }.value
            _ = try await Backend.call("PUT", "v1/orders/\(order.id)/photo/\(n)", jpeg: file, timeout: 120)
        }
        let checkout = try JSONDecoder().decode(Checkout.self, from: try await Backend.call("POST", "v1/orders/\(order.id)/checkout", json: [:]))
        // The photos go to our server and the money to Stripe, and nowhere else.
        guard checkout.url.scheme == "https", checkout.url.host() == "checkout.stripe.com" else {
            PhoneLog.fail("payment page from somewhere else")
            throw Backend.Failure.said(0, "Something went wrong. Nothing was charged.")
        }
        Track.event(.checkoutOpened, ["count": items.count])
        return (order.id, checkout.url)
    }
}
