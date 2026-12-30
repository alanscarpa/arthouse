import SwiftUI

/// Home: search, genres near the top, the top row first, one picture big on a wall, then their rows.
struct ShopView: View {
    let openDeck: @MainActor () -> Void
    @EnvironmentObject private var looks: LookStudio
    @State private var picking = false
    @State private var look: String?
    @State private var start: LookStart?
    @State private var kept: LookStudio.Kept?
    @State private var trouble: String?
    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    @State private var text = ""
    @State private var genre: String?
    @State private var opened: Opened?
    @State private var rooms = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                        results(gallery.search.find(text, gallery.taste))
                    } else if let genre {
                        grid(gallery.engine.pieces(genre: genre, gallery.taste), from: "genre").padding(.top, 10)
                    } else {
                        rows
                    }
                }
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await gallery.load() }
        }
        .background(Look.page)
        .foregroundStyle(Look.ink)
        .fullScreenCover(item: $opened) { WallScreen(opened: $0) }
        .sheet(isPresented: $rooms) { RoomSheet() }
        .trackScreen(.shop)
        .fullScreenCover(item: $start) { LookFlow(start: $0) }
        .fullScreenCover(item: $kept) { KeptLookScreen(kept: $0) }
        .photoPicker(isOn: $picking) { result in
            switch result {
            case .success(let picture):
                Track.event(.photoPicked, ["place": "card"])
                start = LookStart(photo: picture, look: look)
            case .failure(let error): trouble = error.localizedDescription
            }
        }
        .alert(trouble ?? "", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } })) {}
    }

    // MARK: On top

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .black))
                TextField("", text: $text, prompt: Text("blue abstract, cats, funny").foregroundStyle(Look.quietOnPanel))
                    .font(.gabarito(18, .bold))
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .focused($typing)
                    .onSubmit { countSearch() }
                    .accessibilityLabel("Search art")
                if !text.isEmpty {
                    Button { text = "" } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .black)).frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("Clear")
                }
            }
            .padding(.leading, 15)
            .padding(.trailing, text.isEmpty ? 15 : 4)
            .frame(minHeight: 52)
            .background(Look.panel, in: .rect(cornerRadius: 16))
            .foregroundStyle(Look.onPanel)
            .contentShape(.rect)
            .onTapGesture { typing = true }
            .padding(.horizontal, Look.side)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    tab("For you", on: genre == nil, colors: (Look.button, Look.onButton)) { genre = nil }
                    ForEach(gallery.engine.genres()) { one in
                        tab(one.name, on: genre == one.id, colors: Look.genre(one.id)) { genre = one.id }
                    }
                }
                .padding(.horizontal, Look.side)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func tab(_ name: String, on: Bool, colors: (back: Color, text: Color), tap: @escaping @MainActor () -> Void) -> some View {
        Button {
            text = ""
            typing = false
            tap()
        } label: {
            Text(name).font(.gabarito(17, .extraBold)).padding(.horizontal, 16).frame(minHeight: 44)
                .background(on ? colors.back : Look.field, in: .rect(cornerRadius: Look.small))
                .foregroundStyle(on ? colors.text : Look.ink)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Rows

    @ViewBuilder private var rows: some View {
        let all = gallery.browse
        LookCards(pick: { look in
            Track.event(.lookCardOpened, ["look": look])
            self.look = look
            picking = true
        }, openKept: { kept = $0 })
        if let first = all.first { ArtRowView(row: first, show: { show($0, from: first.id) }, openSet: openSet) }
        if !gallery.deck.isOver { deckCard }
        if let hero = gallery.hero {
            RowTitle(title: "We’d hang this", why: nil, button: "Change room") { rooms = true }
            Button { show(hero, from: "hero") } label: { heroCard(hero) }.buttonStyle(.plain).accessibilityLabel("\(hero.title), on a wall")
        }
        ForEach(all.dropFirst()) { row in
            if row.id == "room" {
                ArtRowView(row: row, button: "Change room", tapButton: { rooms = true }, show: { show($0, from: row.id) }, openSet: openSet)
            } else {
                ArtRowView(row: row, show: { show($0, from: row.id) }, openSet: openSet)
            }
        }
    }

    private var deckCard: some View {
        Button(action: openDeck) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Yep or nope?").font(.gabarito(24, .black))
                    Text("Swipe \(gallery.deck.cards.count - gallery.deck.at). The shop learns what you like.").font(.gabarito(16)).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 20, weight: .black))
            }
            .padding(18)
            .background(Look.orange, in: .rect(cornerRadius: 20))
            .foregroundStyle(Look.onOrange)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Look.side)
        .padding(.top, 26)
    }

    private func heroCard(_ piece: ArtPiece) -> some View {
        VStack(spacing: 0) {
            Stage(room: gallery.room, prints: [OnWall(piece)], product: shop.shown(piece, upTo: 18), lower: -4)
                .frame(height: 300)
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(piece.title).font(.gabarito(24, .black)).lineLimit(1)
                    if let from = shop.from(piece) { Text(from).font(.gabarito(16)).foregroundStyle(Look.quietOnPanel) }
                }
                Spacer()
                Text("See it").font(.gabarito(18, .extraBold)).padding(.horizontal, 18).frame(minHeight: 48)
                    .background(Look.button, in: .rect(cornerRadius: Look.small)).foregroundStyle(Look.onButton)
            }
            .padding(12)
            .padding(.leading, 4)
            .background(Look.panel)
            .foregroundStyle(Look.onPanel)
        }
        .clipShape(.rect(cornerRadius: 20))
        .padding(.horizontal, Look.side)
        .contentShape(.rect)
    }

    // MARK: Search

    @ViewBuilder private func results(_ answer: ArtSearch.Answer) -> some View {
        let exact = affordable(gallery.pieces(answer.exact), under: answer.under)
        if !answer.fixed.isEmpty {
            Text("Showing \(answer.fixed.joined(separator: ", "))").font(.gabarito(15)).foregroundStyle(Look.quiet).padding(.horizontal, Look.side).padding(.top, 14)
        }
        RowTitle(title: headline(answer, exact.count), why: nil)
        grid(exact, from: "search")
        if !answer.near.isEmpty {
            if !exact.isEmpty { RowTitle(title: "Close enough", why: nil) }
            grid(gallery.pieces(answer.near), from: "search")
        }
    }

    /// How many they saw. Never what they typed.
    private func countSearch() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let answer = gallery.search.find(text, gallery.taste)
        Track.event(.searched, ["count": affordable(gallery.pieces(answer.exact), under: answer.under).count])
    }

    private func affordable(_ art: [ArtPiece], under: Int?) -> [ArtPiece] {
        guard let under, shop.isOpen else { return art }
        return art.filter { piece in
            for size in piece.sizes.compactMap({ PrintSize.with(id: $0) }) {
                for kind in PrintKind.allCases {
                    if let price = shop.price(Product(kind: kind, size: size)), price <= under * 100 { return true }
                }
            }
            return false
        }
    }

    private func headline(_ answer: ArtSearch.Answer, _ count: Int) -> String {
        if let missing = answer.missing.first { return "No \(missing) yet. Closest we have:" }
        if count == 0 { return answer.under != nil && !answer.exact.isEmpty ? "Nothing under $\(answer.under ?? 0) yet" : "Not quite. Closest we have:" }
        if let under = answer.under, shop.isOpen { return "\(count) under $\(under)" }
        return count == 1 ? "1 match" : "\(count) matches"
    }

    // MARK: Opening

    /// Swiping on from here goes through these first.
    private func grid(_ art: [ArtPiece], from place: String) -> some View {
        ArtGrid(art: art) { piece in show(piece, from: place, then: art.filter { $0.id != piece.id }) }
    }

    private func show(_ piece: ArtPiece, from place: String, then rest: [ArtPiece] = []) {
        typing = false
        gallery.note(.opened, piece)
        Track.event(.artOpened, ["place": place, "what": "art", "genre": piece.genres.first ?? "none"])
        opened = Opened(art: [piece] + rest)
    }

    private func openSet(_ pieces: [ArtPiece]) {
        Track.event(.artOpened, ["place": "shop", "what": "set"])
        opened = Opened(art: pieces, isSet: true)
    }
}

/// What the wall opens with: pieces to swipe through, with more like the first after them, or a set
/// to hang together.
struct Opened: Identifiable {
    let id = UUID()
    let art: [ArtPiece]
    var isSet = false
}

struct RowTitle: View {
    let title: String
    let why: String?
    var button: String?
    var tap: @MainActor () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .lastTextBaseline) {
                Text(title).headline(26).accessibilityAddTraits(.isHeader)
                Spacer()
                if let button { Button(action: tap) { Text(button).font(.gabarito(16, .bold)).foregroundStyle(Look.quiet).frame(minHeight: 44).contentShape(.rect) } }
            }
            if let why { Text(why).font(.gabarito(15)).foregroundStyle(Look.quiet) }
        }
        .padding(.horizontal, Look.side)
        .padding(.top, 26)
        .padding(.bottom, 11)
    }
}

/// A row that scrolls sideways: art, art with big numbers, or sets of three.
struct ArtRowView: View {
    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    let row: ArtRow
    var button: String?
    var tapButton: @MainActor () -> Void = {}
    let show: @MainActor (ArtPiece) -> Void
    let openSet: @MainActor ([ArtPiece]) -> Void

    var body: some View {
        RowTitle(title: row.title, why: row.why, button: button, tap: tapButton)
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .bottom, spacing: 12) {
                if let sets = row.sets {
                    ForEach(sets, id: \.self) { ids in setCard(gallery.pieces(ids)) }
                } else {
                    ForEach(Array(gallery.pieces(row.pieces).enumerated()), id: \.element.id) { at, piece in
                        if row.isRanked { ranked(piece, at) } else { ArtCard(piece: piece, height: 190, show: show) }
                    }
                }
            }
            .padding(.horizontal, Look.side)
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func ranked(_ piece: ArtPiece, _ at: Int) -> some View {
        HStack(alignment: .bottom, spacing: -8) {
            Text("\(at + 1)").font(.custom("Gabarito-Black", fixedSize: 128)).tracking(-4)
                .foregroundStyle(Look.ranks[at % Look.ranks.count])
                .frame(height: 96)
                .padding(.bottom, 28)
                .accessibilityHidden(true)
            ArtCard(piece: piece, height: 190, show: show).accessibilityLabel("Number \(at + 1), \(piece.title)")
        }
    }

    private func setCard(_ pieces: [ArtPiece]) -> some View {
        Button { openSet(pieces) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) { ForEach(pieces) { ArtImage(piece: $0).frame(height: 132) } }
                if let price { Text(price).font(.gabarito(16, .bold)) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Set: \(pieces.map(\.title).joined(separator: ", "))")
    }

    /// Every set in a row is as many small posters, so they cost the same.
    private var price: String? {
        guard let first = row.sets?.first, let piece = first.first.flatMap({ gallery.piece($0) }) else { return nil }
        let product = shop.shown(piece, upTo: 12)
        return shop.total(first.map { _ in product }).map { "\(Shop.money($0)) for all \(first.count)" }
    }
}

struct ArtCard: View {
    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    let piece: ArtPiece
    var height: CGFloat?
    let show: @MainActor (ArtPiece) -> Void

    var body: some View {
        Button { show(piece) } label: {
            VStack(alignment: .leading, spacing: 7) {
                ArtImage(piece: piece)
                    .frame(height: height)
                    .overlay { Rectangle().strokeBorder(.black.opacity(0.06)) }
                    .overlay(alignment: .topTrailing) {
                        if gallery.isSaved(piece) { Image(systemName: "heart.fill").foregroundStyle(Look.orange).padding(6).background(Look.page, in: .circle).padding(6) }
                    }
                Text(shop.from(piece) ?? piece.title).font(.gabarito(16, .bold)).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel([piece.title, shop.from(piece)].compactMap { $0 }.joined(separator: ", "))
        .contextMenu {
            Button(gallery.isSaved(piece) ? "Unsave" : "Save", systemImage: "heart") { gallery.toggleSaved(piece) }
            Button("Not my style", systemImage: "xmark") { gallery.notMyStyle(piece) }
        }
    }
}

struct ArtGrid: View {
    let art: [ArtPiece]
    let show: @MainActor (ArtPiece) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14, alignment: .bottom), GridItem(.flexible(), spacing: 14, alignment: .bottom)], spacing: 16) {
            ForEach(art) { ArtCard(piece: $0, show: show) }
        }
        .padding(.horizontal, Look.side)
    }
}
