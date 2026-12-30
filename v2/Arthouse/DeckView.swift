import SwiftUI

/// Yep or nope: ten posters a day, one at a time on the wall. Every answer teaches the shop their taste.
struct DeckView: View {
    let openShop: @MainActor () -> Void
    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var drag = CGSize.zero
    @State private var flying = false
    @State private var opened: Opened?

    private var piece: ArtPiece? {
        let deck = gallery.deck
        return deck.isOver ? nil : gallery.piece(deck.cards[deck.at])
    }

    var body: some View {
        VStack(spacing: 0) {
            if let piece { swiping(piece) } else { over }
        }
        .background(Look.page)
        .foregroundStyle(Look.ink)
        .onAppear { gallery.refreshDay() }
        .trackScreen(.deck)
        .fullScreenCover(item: $opened) { WallScreen(opened: $0) }
    }

    // MARK: One at a time

    private func swiping(_ piece: ArtPiece) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Yep or nope?").headline(34)
                    Spacer()
                    if gallery.canUndo {
                        Button { withAnimation(still ? nil : .snappy) { gallery.undo() } } label: { Label("Undo", systemImage: "arrow.uturn.backward") }.buttonStyle(Pill())
                    }
                }
                .frame(minHeight: 46)
                HStack(spacing: 4) {
                    ForEach(gallery.deck.cards.indices, id: \.self) { n in
                        Capsule().fill(n < gallery.deck.at ? Look.ink : Look.field).frame(height: 6)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("\(gallery.deck.at + 1) of \(gallery.deck.cards.count)")
            }
            .padding(.horizontal, Look.side)
            .padding(.vertical, 12)

            Stage(room: gallery.room, prints: [OnWall(piece)], product: shop.shown(piece, upTo: 18), lower: 4, drag: drag)
                .overlay(alignment: .top) { stamp }
                .overlay(alignment: .bottom) {
                    Text(piece.title).font(.gabarito(17, .extraBold)).padding(.horizontal, 13).padding(.vertical, 9)
                        .background(Look.page.opacity(0.94), in: .rect(cornerRadius: Look.small)).padding(.bottom, 12)
                }
                .contentShape(.rect)
                .gesture(swipe)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(piece.title)
                .accessibilityAction(named: "Yep") { answer(true) }
                .accessibilityAction(named: "Nope") { answer(false) }

            HStack(spacing: 8) {
                Button("Nope") { answer(false) }.buttonStyle(BigButton(kind: .no))
                Button("Yep") { answer(true) }.buttonStyle(BigButton())
            }
            .disabled(flying)
            .padding(.horizontal, Look.side)
            .padding(.vertical, 12)
        }
    }

    /// Shows which way it will count while they drag.
    @ViewBuilder private var stamp: some View {
        let yep = drag.width > 0
        Text(yep ? "Yep" : "Nope").headline(44).padding(.horizontal, 20).padding(.vertical, 8)
            .background(yep ? Look.panel : Look.orange, in: .rect(cornerRadius: Look.corner))
            .foregroundStyle(yep ? Look.onPanel : Look.onOrange)
            .rotationEffect(.degrees(yep ? -6 : 6))
            .padding(.top, 24)
            .opacity(min(Double(abs(drag.width)) / 90, 1))
            .accessibilityHidden(true)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { if !flying { drag = $0.translation } }
            .onEnded { end in
                guard !flying else { return }
                let far = end.translation.width
                if abs(far) > 90 || (abs(far) > 40 && abs(end.predictedEndTranslation.width) > 200) { answer(far > 0) } else { withAnimation(.bouncy) { drag = .zero } }
            }
    }

    private func answer(_ yep: Bool) {
        guard !flying else { return }
        UIImpactFeedbackGenerator(style: yep ? .medium : .light).impactOccurred()
        guard !still else {
            drag = .zero
            return gallery.answer(yep)
        }
        flying = true
        withAnimation(.easeIn(duration: 0.2)) { drag = CGSize(width: yep ? 560 : -560, height: drag.height + 30) } completion: {
            gallery.answer(yep)
            // The next one drops onto the wall.
            drag = CGSize(width: 0, height: -26)
            withAnimation(.bouncy) { drag = .zero }
            flying = false
        }
    }

    // MARK: Done for today

    private var over: some View {
        let yeps = gallery.pieces(gallery.deck.yeps)
        let vibe = gallery.engine.vibe(yeps)
        let three = gallery.topThree
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let vibe {
                    Text("Your vibe:\n\(vibe.mood)").headline(46).lineSpacing(-6)
                    Text("Mostly \(vibe.genres.formatted(.list(type: .and))). The shop has more of it now.").font(.gabarito(18)).foregroundStyle(Look.quiet).padding(.top, 10)
                } else {
                    Text("Tough crowd").headline(46)
                    Text("Ten new ones tomorrow.").font(.gabarito(18)).foregroundStyle(Look.quiet).padding(.top, 10)
                }
                if three.count == 3 {
                    topSet(three).padding(.top, 20)
                }
                Button("See the shop") { openShop() }.buttonStyle(BigButton()).padding(.top, 14)
                HStack(spacing: 8) {
                    if gallery.canUndo { Button("Undo") { gallery.undo() }.buttonStyle(BigButton(kind: .page)) }
                    Button("Swipe more") { withAnimation { gallery.deal() } }.buttonStyle(BigButton(kind: .page))
                }
                .padding(.top, 8)
            }
            .padding(Look.side)
            .padding(.top, 10)
        }
    }

    private func topSet(_ three: [ArtPiece]) -> some View {
        let product = shop.shown(three[0], upTo: 12)
        return Button { Track.event(.artOpened, ["place": "deck", "what": "set"]); opened = Opened(art: three, isSet: true) } label: {
            VStack(spacing: 0) {
                Stage(room: gallery.room, prints: three.map { OnWall($0) }, product: product).frame(height: 280)
                HStack {
                    Text("Your top three, as a set").font(.gabarito(19, .extraBold))
                    Spacer()
                    if let price = shop.total(three.map { _ in product }) { Text(Shop.money(price)).headline(26) }
                }
                .padding(16)
                .background(Look.panel)
                .foregroundStyle(Look.onPanel)
            }
            .clipShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
    }
}
