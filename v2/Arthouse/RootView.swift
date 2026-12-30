import SwiftUI

/// The four places in the app. The first open starts with "Tap 3 you'd actually hang".
struct RootView: View {
    enum Tab: Hashable { case shop, deck, saved, photo }

    @EnvironmentObject private var gallery: Gallery
    @State private var tab = Tab.shop

    var body: some View {
        if gallery.started {
            TabView(selection: $tab) {
                ShopView { tab = .deck }.tabItem { Label("Shop", systemImage: "house.fill") }.tag(Tab.shop)
                DeckView { tab = .shop }.tabItem { Label("Yep or nope", systemImage: "rectangle.stack.fill") }.badge(gallery.deck.isOver ? nil : Text("New")).tag(Tab.deck)
                SavedView().tabItem { Label("Saved", systemImage: "heart.fill") }.tag(Tab.saved)
                YourPicView().tabItem { Label("Your pic", systemImage: "photo.fill") }.tag(Tab.photo)
            }
        } else {
            PickView(engine: gallery.engine).id(gallery.art.map(\.id)) // starts over when the server's art comes in
        }
    }
}

/// Nine pictures. Three taps fill the shop with their kind of thing.
struct PickView: View {
    @EnvironmentObject private var gallery: Gallery
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var pick: PickThree

    init(engine: ArtEngine) { _pick = State(initialValue: PickThree(engine)) }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Tap 3 you’d\nactually hang").headline(42).lineSpacing(-6)
                    Text("We’ll fill the shop with your kind of thing.").font(.gabarito(17)).foregroundStyle(Look.quiet).padding(.top, 9)
                    LazyVGrid(columns: columns, spacing: 10) {
                        // By place, so a new picture lands where the old one was.
                        ForEach(Array(pick.shown.enumerated()), id: \.offset) { _, id in
                            if let piece = gallery.piece(id) { card(piece) }
                        }
                    }
                    .padding(.top, 16)
                    Button { refresh() } label: { Label("New ones", systemImage: "arrow.clockwise") }
                        .buttonStyle(Pill())
                        .frame(maxWidth: .infinity)
                        .padding(.top, 18)
                        .accessibilityHint("Keeps the ones you tapped")
                }
                .padding(.horizontal, Look.side)
                .padding(.vertical, 22)
            }
            HStack(spacing: 8) {
                Button("Skip") { gallery.start(nil) }.buttonStyle(BigButton(kind: .page)).frame(width: 110)
                Button(pick.isDone ? "Show me" : "\(pick.toGo) to go") { done() }
                    .buttonStyle(BigButton())
                    .disabled(!pick.isDone)
            }
            .padding(.horizontal, Look.side)
            .padding(.vertical, 12)
        }
        .background(Look.page)
        .foregroundStyle(Look.ink)
    }

    private func card(_ piece: ArtPiece) -> some View {
        let on = pick.picked.contains(piece.id)
        return Button { pick.tap(piece.id) } label: {
            Color.clear
                .aspectRatio(0.75, contentMode: .fit)
                .overlay { ArtImage(piece: piece, fill: true) }
                .clipped()
                .overlay { if on { Rectangle().strokeBorder(Look.orange, lineWidth: 5) } }
                .overlay(alignment: .bottomTrailing) {
                    if on {
                        Image(systemName: "checkmark").font(.system(size: 16, weight: .black)).foregroundStyle(Look.onOrange)
                            .frame(width: 34, height: 34).background(Look.orange, in: .circle).padding(8)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(piece.id)
        .transition(still ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
        .accessibilityLabel(piece.title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: on)
    }

    private func refresh() {
        withAnimation(.snappy) { pick.refresh() }
    }

    private func done() {
        PhoneLog.step("picked three", ["pieces": pick.picked.joined(separator: " ")])
        withAnimation { gallery.start(pick) }
    }
}
