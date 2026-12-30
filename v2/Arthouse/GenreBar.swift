import SwiftUI

/// The genres in one line that scrolls, with a button that stays put and shows them all at once.
/// The tab at the right edge is always cut through (`TabFit`), so it's plain there are more.
struct GenreBar: View {
    let genres: [Genre]
    /// Nil is "For you".
    let genre: String?
    let openMenu: @MainActor () -> Void
    let pick: @MainActor (String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var still
    /// They have scrolled it, or it has shown them that it scrolls.
    @AppStorage("genres.scrolled") private var knows = false
    @State private var shown: CGFloat = 0
    @State private var ends = Ends(before: false, after: true)
    @State private var nudge: CGFloat = 0

    /// Whether there are tabs outside the edges.
    private struct Ends: Equatable { var before: Bool; var after: Bool }

    private static let first = "for-you"
    private static let lead: CGFloat = 4

    var body: some View {
        HStack(spacing: 0) {
            Button(action: openMenu) {
                HStack(spacing: 7) {
                    Image(systemName: "line.3.horizontal").font(.system(size: 17, weight: .black))
                    Text("Genres").font(.gabarito(17, .extraBold)).lineLimit(1).fixedSize()
                }
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .background(Look.panel, in: .rect(cornerRadius: Look.small))
                .foregroundStyle(Look.onPanel)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows every genre")
            .padding(.leading, Look.side)
            .padding(.trailing, 6)

            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    TabRow(lead: GenreBar.lead, shown: shown) {
                        tab("For you", on: genre == nil, colors: (Look.button, Look.onButton)) { pick(nil) }.id(GenreBar.first)
                        ForEach(genres) { one in
                            tab(one.name, on: genre == one.id, colors: Look.genre(one.id)) { pick(one.id) }.id(one.id)
                        }
                    }
                    .padding(.leading, GenreBar.lead)
                    .padding(.trailing, Look.side)
                    .background {
                        GeometryReader { space in
                            let frame = space.frame(in: .named("genres"))
                            Color.clear.onChange(of: Ends(before: frame.minX < -4, after: frame.maxX > shown + 4), initial: true) { _, now in ends = now }
                        }
                    }
                    .offset(x: nudge)
                }
                .coordinateSpace(name: "genres")
                .background { GeometryReader { space in Color.clear.onChange(of: space.size.width, initial: true) { _, now in shown = now } } }
                .mask { fade }
                .onChange(of: genre) { _, now in
                    withAnimation(still ? nil : .snappy) { reader.scrollTo(now ?? GenreBar.first, anchor: .center) }
                }
            }
        }
        .onChange(of: ends.before) { _, past in if past { knows = true } }
        .task { await showItScrolls() }
    }

    /// Once, for someone who has never scrolled it: the tabs slide a little and come back.
    private func showItScrolls() async {
        guard !knows, !still else { return }
        try? await Task.sleep(for: .seconds(1.2))
        guard !Task.isCancelled, !knows, ends.after else { return }
        knows = true
        withAnimation(.easeOut(duration: 0.35)) { nudge = -48 }
        try? await Task.sleep(for: .seconds(0.45))
        withAnimation(.spring(duration: 0.55, bounce: 0.3)) { nudge = 0 }
    }

    private var fade: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [ends.before ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing).frame(width: 20)
            Color.black
            LinearGradient(colors: [.black, ends.after ? .clear : .black], startPoint: .leading, endPoint: .trailing).frame(width: 34)
        }
    }

    private func tab(_ name: String, on: Bool, colors: (back: Color, text: Color), tap: @escaping @MainActor () -> Void) -> some View {
        Button(action: tap) {
            Text(name).font(.gabarito(17, .extraBold)).lineLimit(1).padding(.horizontal, 10).frame(minHeight: 44).frame(maxWidth: .infinity)
                .background(on ? colors.back : Look.field, in: .rect(cornerRadius: Look.small))
                .foregroundStyle(on ? colors.text : Look.ink)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Tabs next to each other, each a bit wider than its words, by as much as `TabFit` says.
private struct TabRow: Layout {
    let lead: CGFloat
    /// How much of the line fits on the screen.
    let shown: CGFloat
    private let gap: CGFloat = 8

    private func widths(_ tabs: Subviews) -> [CGFloat] {
        let own = tabs.map { $0.sizeThatFits(.unspecified).width }
        let extra = TabFit.extra(own.map { Double($0) }, gap: Double(gap), lead: Double(lead), shown: Double(shown))
        return own.map { $0 + CGFloat(extra) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: widths(subviews).reduce(0, +) + gap * CGFloat(max(subviews.count - 1, 0)), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (tab, width) in zip(subviews, widths(subviews)) {
            tab.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + gap
        }
    }
}

/// Every genre as a big tile, with one of its posters and how many there are.
struct GenreSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gallery: Gallery
    /// Nil is "For you".
    let genre: String?
    let pick: @MainActor (String?) -> Void

    var body: some View {
        let shelves = gallery.engine.shelves(gallery.taste)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Genres").headline(30).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).buttonStyle(Pill())
                }
                .padding(.bottom, 2)
                forYou
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                    ForEach(shelves) { tile($0) }
                }
            }
            .padding(.horizontal, Look.side)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .foregroundStyle(Look.ink)
        .background(Look.page)
        .presentationDetents([.large])
        .presentationCornerRadius(26)
    }

    private var forYou: some View {
        choice(nil, colors: (Look.button, Look.onButton)) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("For you").font(.gabarito(24, .black)).lineLimit(1)
                    Text("Top picks and your taste").font(.gabarito(15)).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    ForEach(gallery.engine.forYou(gallery.taste, most: 3)) { ArtImage(piece: $0).frame(maxWidth: 54, maxHeight: 72) }
                }
                .accessibilityHidden(true)
            }
        }
        .accessibilityLabel("For you")
    }

    private func tile(_ shelf: GenreShelf) -> some View {
        choice(shelf.id, colors: Look.genre(shelf.id)) {
            VStack(alignment: .leading, spacing: 10) {
                ArtImage(piece: shelf.cover).frame(maxWidth: .infinity).frame(height: 128)
                    .shadow(color: .black.opacity(0.25), radius: 5, y: 3)
                VStack(alignment: .leading, spacing: 0) {
                    Text(shelf.genre.name).font(.gabarito(21, .black)).lineLimit(1).minimumScaleFactor(0.7)
                    Text("\(shelf.count) posters").font(.gabarito(15, .bold))
                }
            }
        }
        .accessibilityLabel("\(shelf.genre.name), \(shelf.count) posters")
    }

    /// The one they're in has an outline.
    private func choice(_ id: String?, colors: (back: Color, text: Color), @ViewBuilder _ inside: () -> some View) -> some View {
        Button {
            pick(id)
            dismiss()
        } label: {
            inside()
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.back, in: .rect(cornerRadius: Look.corner))
                .foregroundStyle(colors.text)
                .padding(5)
                .overlay { if genre == id { RoundedRectangle(cornerRadius: Look.corner + 5).strokeBorder(Look.ink, lineWidth: 3) } }
                .padding(-5)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(genre == id ? .isSelected : [])
    }
}
