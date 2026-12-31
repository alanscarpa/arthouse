import SwiftUI

struct OrdersView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var shop: Shop
    @State private var trouble: String?
    @State private var loaded = false

    private var paid: [Shop.Order] { shop.orders.filter(\.isPaid) }

    var body: some View {
        NavigationStack {
            List(paid) { order in
                Section {
                    ForEach(Array(order.items.enumerated()), id: \.offset) { _, item in Text(item.words) }
                    LabeledContent("Status", value: order.words)
                    LabeledContent("Paid", value: Shop.money(order.price))
                    if let tracking = order.tracking, tracking.scheme == "https" { Link("Track the parcel", destination: tracking) }
                } header: {
                    Text("Order \(order.id)")
                } footer: {
                    if order.test { Text("A test order.") }
                }
            }
            .overlay {
                if let trouble {
                    ContentUnavailableView("Orders didn’t load", systemImage: "wifi.slash", description: Text(trouble))
                } else if loaded, paid.isEmpty {
                    ContentUnavailableView("No orders yet", systemImage: "shippingbox")
                }
            }
            .font(.gabarito(17))
            .navigationTitle("Orders")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await load() }
            .refreshable { await load() }
            .trackScreen(.orders)
        }
    }

    private func load() async {
        do {
            try await shop.loadOrders()
            trouble = nil
        } catch is CancellationError {
        } catch {
            PhoneLog.fail("orders not loaded", error)
            trouble = (error as? LocalizedError)?.errorDescription ?? "Try again in a minute."
        }
        loaded = true
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var looks: LookStudio
    @State private var asking = false
    @State private var isWriting = false
    @State private var reports = Track.isAllowed

    var body: some View {
        NavigationStack {
            List {
                if SupportServer.isShown {
                    Section {
                        Button("Help or ideas", systemImage: "bubble.left.and.bubble.right.fill") { isWriting = true }
                    } footer: {
                        Text("Broken? Missing? Tell us.")
                    }
                }
                Section {
                    Button("Forget what I like", role: .destructive) { asking = true }
                } footer: {
                    Text("Arthouse learns your style from what you open, hang and save. What it learns stays on this phone.")
                }
                Section {
                    Toggle("Share crash and usage reports", isOn: $reports).onChange(of: reports) { _, on in Track.isAllowed = on }
                } footer: {
                    Text("Tells us what breaks and what people use. Never your photos, your name or anything you type.")
                }
                #if DEBUG
                Section { PremiumTestSwitch() }
                #endif
                if looks.hasAgreed {
                    Section {
                        Button("Stop sending photos") { looks.takeBackYes() }
                    } footer: {
                        Text("You said yes to sending photos to make them into art. After this we ask again first.")
                    }
                }
                Section {
                    if let terms = Links.terms { Link("Terms", destination: terms) }
                    if let privacy = Links.privacy { Link("Privacy", destination: privacy) }
                    LabeledContent("Version", value: Backend.appVersion)
                }
            }
            .font(.gabarito(17))
            .navigationTitle("Settings")
            .trackScreen(.settings)
            .sheet(isPresented: $isWriting) { SupportSheet(place: "settings") }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Forget what I like?", isPresented: $asking, titleVisibility: .visible) {
                Button("Forget it", role: .destructive) { gallery.forgetTaste() }
            }
        }
    }
}
