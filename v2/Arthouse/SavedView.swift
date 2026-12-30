import SwiftUI

struct SavedView: View {
    enum Sheet: String, Identifiable {
        case orders, settings
        var id: String { rawValue }
    }

    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    @State private var opened: Opened?
    @State private var sheet: Sheet?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Saved").headline(42)
                    Spacer()
                    if shop.isOpen, !shop.isPractice { Button("Orders") { sheet = .orders }.buttonStyle(Pill()) }
                    Button("Settings", systemImage: "gearshape.fill") { sheet = .settings }.labelStyle(.iconOnly).buttonStyle(Pill())
                }
                .padding(.horizontal, Look.side)
                if gallery.savedPieces.isEmpty {
                    Text("Nothing yet. Tap the heart on anything you’d hang.").font(.gabarito(17)).foregroundStyle(Look.quiet).padding(.horizontal, Look.side)
                }
                ArtGrid(art: gallery.savedPieces) { piece in opened = Opened(art: [piece] + gallery.savedPieces.filter { $0.id != piece.id }) }
            }
            .padding(.vertical, 14)
        }
        .background(Look.page)
        .foregroundStyle(Look.ink)
        .fullScreenCover(item: $opened) { WallScreen(opened: $0) }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .orders: OrdersView()
            case .settings: SettingsView()
            }
        }
    }
}

/// Their own photo on the wall, and as a print. Never asks whose photo it is.
struct YourPicView: View {
    @EnvironmentObject private var gallery: Gallery
    @State private var picking = false
    @State private var ready: WallScreen.Ready?
    @State private var trouble: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("Your pic,\non your wall").headline(42).lineSpacing(-6)
                Text("Your dog, your people, that one sunset. See it real size, then get it printed.").font(.gabarito(17)).foregroundStyle(Look.quiet).padding(.top, 10)
                Stage(room: gallery.room, prints: [])
                    .overlay {
                        Button { picking = true } label: {
                            Image(systemName: "plus").font(.system(size: 40, weight: .black)).foregroundStyle(Look.ink)
                                .frame(width: 150, height: 200)
                                .background(Look.page.opacity(0.8))
                                .overlay { Rectangle().strokeBorder(Look.ink, style: StrokeStyle(lineWidth: 3, dash: [10, 8])) }
                        }
                        .accessibilityLabel("Pick a photo")
                    }
                    .clipShape(.rect(cornerRadius: 20))
                    .padding(.vertical, 18)
                Button("Pick a photo") { picking = true }.buttonStyle(BigButton())
                Text("It stays on your phone until you order a print.").font(.gabarito(15)).foregroundStyle(Look.quiet).frame(maxWidth: .infinity).padding(.top, 10)
            }
            .padding(Look.side)
            .background(Look.page)
            .foregroundStyle(Look.ink)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $ready) { ready in
                // Restyling a photo goes in here, before the wall and the order: `Hanging.swap`.
                BuyView(hanging: ready.hanging, close: { self.ready = nil }).toolbar(.hidden, for: .tabBar)
            }
        }
        .photoPicker(isOn: $picking) { result in
            switch result {
            case .success(let picture):
                Track.event(.photoPicked)
                ready = WallScreen.Ready(hanging: Hanging([Subject(source: .photo(picture))], product: Product(size: PrintSize.with(id: "18x24") ?? Product().size)))
            case .failure(let error): trouble = error.localizedDescription
            }
        }
        .alert(trouble ?? "", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } })) {}
    }
}
