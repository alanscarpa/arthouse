import SafariServices
import SwiftUI

/// What someone is about to buy, and the way to Stripe's payment page.
struct BasketView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    @State private var busy = false
    @State private var trouble: String?
    @State private var paying: Paying?
    @State private var done: Shop.Order?

    private struct Paying: Identifiable {
        let id: String
        let page: URL
    }

    var body: some View {
        NavigationStack {
            Group {
                if let done { thanks(done) } else { list }
            }
            .navigationTitle(done == nil ? "Basket" : "Thank you")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(busy) } }
        }
        .interactiveDismissDisabled(busy)
        .sheet(item: $paying, onDismiss: nil) { paying in
            PayPage(url: paying.page).ignoresSafeArea().task { await wait(for: paying.id) }
        }
        .alert(trouble ?? "", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } })) {}
    }

    private var list: some View {
        List {
            Section {
                ForEach(shop.basket) { item in
                    HStack {
                        Image(decorative: item.subject.image(for: item.product.size), scale: 1).resizable().scaledToFit().frame(width: 56, height: 56)
                        VStack(alignment: .leading) {
                            Text(item.subject.name)
                            Text(item.product.words).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { rows in for item in rows.map({ shop.basket[$0] }) { shop.remove(item) } }
            } footer: {
                if shop.isTest { Text("Test mode: nothing is charged and nothing is printed.") }
            }
            if let total = shop.total(shop.basket.map(\.product)) {
                Section {
                    LabeledContent("Total, shipping included", value: Shop.money(total)).font(.headline)
                    Button(busy ? "One moment…" : "Pay") { Task { await pay() } }
                        .buttonStyle(BigButton())
                        .disabled(busy)
                } footer: {
                    Text("You pay on Stripe’s page and give your address there. We ship to the US.")
                }
            }
        }
        .overlay { if shop.basket.isEmpty { ContentUnavailableView("Nothing here yet", systemImage: "basket") } }
    }

    private func thanks(_ order: Shop.Order) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle").font(.system(size: 56))
            Text("Your order is in.").font(.title2.bold())
            Text("We print it and send it to you. You can follow it under Orders.").multilineTextAlignment(.center)
            if order.test { Text("This was a test: nothing was charged and nothing gets printed.").foregroundStyle(.secondary) }
        }
        .padding()
    }

    private func pay() async {
        busy = true
        defer { busy = false }
        do {
            let checkout = try await Trace.tap("pay tapped") { try await shop.checkout() }
            paying = Paying(id: checkout.id, page: checkout.page)
        } catch is CancellationError {
        } catch {
            PhoneLog.fail("payment page not opened", error)
            trouble = (error as? LocalizedError)?.errorDescription ?? "Something went wrong. Nothing was charged."
        }
    }

    /// Asks the server until it has heard from Stripe. The page itself is never believed.
    private func wait(for id: String) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            if Task.isCancelled { return }
            guard let order = try? await shop.order(id) else { continue }
            if order.isPaid {
                for art in shop.basket.compactMap(\.subject.art) { gallery.note(.ordered, art) }
                Track.event(.ordered, ["count": order.items.count])
                PhoneLog.step("order paid", ["order": id])
                shop.emptyBasket()
                done = order
                paying = nil
                return
            }
            if order.isOver {
                paying = nil
                trouble = "That payment page ran out of time. Nothing was charged. Tap Pay to try again."
                return
            }
        }
    }
}

/// Stripe's own page, in Safari, so no card number ever touches the app.
struct PayPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
