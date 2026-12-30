import SwiftUI

/// Art on a wall, one at a time: swipe for more like it, or tap Get it. A set hangs together.
struct WallScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    @State private var art: [ArtPiece]
    @State private var at = 0
    /// Swiping on shows more like this one.
    @State private var anchor: ArtPiece?
    @State private var why: [String: ArtEngine.Why] = [:]
    @State private var drag = CGSize.zero
    @State private var since = Date()
    /// Did something with this piece, so leaving it says nothing.
    @State private var acted = false
    @State private var buying: Ready?
    @State private var onWall: Ready?
    /// Tapped Get it at the camera, with this on the wall.
    @State private var wanted: Hanging?
    @State private var rooms = false
    @State private var busy = false
    @State private var note: String?
    @State private var zoom: ZoomStart?
    @State private var width: CGFloat = 390
    let isSet: Bool

    struct Ready: Identifiable, Hashable {
        let id = UUID()
        let hanging: Hanging
        static func == (one: Ready, two: Ready) -> Bool { one.id == two.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    init(opened: Opened) {
        _art = State(initialValue: opened.art)
        _anchor = State(initialValue: opened.art.first)
        isSet = opened.isSet
    }

    private var piece: ArtPiece? { art.indices.contains(at) ? art[at] : nil }

    /// What the price on the wall is for: a poster in the size most people take.
    private func shownAs(_ piece: ArtPiece) -> Product {
        shop.shown(piece, upTo: isSet ? 12 : 18)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let piece {
                    wall(piece)
                    panel(piece)
                }
            }
            .background(Look.panel.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $buying) { ready in BuyView(hanging: ready.hanging, close: { dismiss() }) }
        }
        .fullScreenCover(item: $onWall, onDismiss: { afterWall() }) { ready in HangView(hanging: ready.hanging) { wanted = ready.hanging } }
        .sheet(isPresented: $rooms) { RoomSheet() }
        .fullScreenCover(item: $zoom) { ZoomScreen(start: $0) }
        .onAppear { since = Date() }
        .trackScreen(.wall)
    }

    // MARK: The wall

    private func wall(_ piece: ArtPiece) -> some View {
        Stage(room: gallery.room, prints: (isSet ? art : [piece]).map { OnWall($0) }, product: shownAs(piece), lower: 6, drag: drag, tap: { look(at: $0) })
            .ignoresSafeArea(edges: .top)
            .contentShape(.rect)
            .gesture(isSet ? nil : swipe)
            .overlay(alignment: .top) { top }
            .overlay(alignment: .bottom) { if !isSet { sides(piece) } }
            .overlay(alignment: .top) { toast }
            .background { GeometryReader { space in Color.clear.onAppear { width = space.size.width } } }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Next") { next() }
            .accessibilityAction(named: "Back") { back() }
    }

    private func look(at n: Int) {
        guard let piece else { return }
        if !isSet {
            gallery.note(.looked, piece)
            acted = true
        }
        zoom = ZoomStart(prints: (isSet ? art : [piece]).map { OnWall($0) }, first: n)
    }

    private var top: some View {
        HStack(spacing: 8) {
            Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).buttonStyle(Pill())
            Spacer()
            Button(gallery.room.name) { rooms = true }.buttonStyle(Pill()).accessibilityHint("Pick another room")
            Button { make { onWall = $0 } } label: { Label("Your wall", systemImage: "camera.fill") }.buttonStyle(Pill())
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private func sides(_ piece: ArtPiece) -> some View {
        HStack {
            Button { nope(piece) } label: { Label("Not my style", systemImage: "xmark") }
            Spacer()
            Button { more(piece) } label: { Label("More like this", systemImage: "plus") }
        }
        .buttonStyle(Pill(onPanel: false))
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var toast: some View {
        if let note {
            Text(note).font(.gabarito(17, .bold)).padding(.horizontal, 16).padding(.vertical, 11)
                .background(Look.ink, in: .rect(cornerRadius: Look.small)).foregroundStyle(Look.page)
                .padding(.top, 66)
                .transition(.opacity)
                .task(id: note) {
                    try? await Task.sleep(for: .seconds(1.9))
                    withAnimation { self.note = nil }
                }
        }
    }

    // MARK: The panel

    private func panel(_ piece: ArtPiece) -> some View {
        let product = shownAs(piece)
        let price = shop.total((isSet ? art : [piece]).map { _ in product })
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                if let reason = reason(piece) {
                    Text(reason).font(.gabarito(14, .extraBold)).padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Look.orange, in: .rect(cornerRadius: 8)).foregroundStyle(Look.onOrange)
                }
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(isSet ? "Set of \(art.count)" : piece.title).headline(piece.title.count > 13 && !isSet ? 26 : 34).lineLimit(2).minimumScaleFactor(0.7)
                        Text(isSet ? "\(art.count) posters, \(product.size.name) each" : product.words).font(.gabarito(16)).foregroundStyle(Look.quietOnPanel)
                    }
                    Spacer()
                    if let price {
                        VStack(alignment: .trailing, spacing: 5) {
                            Text(Shop.money(price)).headline(34)
                            Text("shipped").font(.gabarito(16)).foregroundStyle(Look.quietOnPanel)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                if !isSet {
                    Button(gallery.isSaved(piece) ? "Unsave" : "Save", systemImage: gallery.isSaved(piece) ? "heart.fill" : "heart") { save(piece) }
                        .buttonStyle(IconButton(on: gallery.isSaved(piece)))
                }
                AskButton(prints: (isSet ? art : [piece]).map { OnWall($0) }, name: isSet ? "This set" : piece.title, product: product) {
                    IconLabel(icon: "bubble.left.fill", words: "Ask the roommate")
                }
                .buttonStyle(IconButton())
                Button(busy ? "One moment…" : shop.isOpen ? "Get it" : "Pick a size") { make { buying = $0 } }.buttonStyle(BigButton()).disabled(busy)
            }
        }
        .padding(.horizontal, Look.side)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(Look.panel)
        .foregroundStyle(Look.onPanel)
    }

    /// Why this one is here, when there is a reason worth saying.
    private func reason(_ piece: ArtPiece) -> String? {
        switch why[piece.id] {
        case .wild: return "Wild card"
        case .like(let id): return gallery.piece(id).map { "More like \($0.spoken)" }
        case nil: return nil
        }
    }

    // MARK: Moving on

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { drag = CGSize(width: $0.translation.width, height: 0) }
            .onEnded { end in
                let far = end.translation.width
                if far < -64, fill(at + 1) { fling(-1) { next() } } else if far > 64, at > 0 { fling(1) { back() } } else {
                    if far < -64 { say("That’s all of them") }
                    withAnimation(.bouncy) { drag = .zero }
                }
            }
    }

    private func fling(_ way: CGFloat, then: @escaping @MainActor () -> Void) {
        guard !still else { drag = .zero; return then() }
        withAnimation(.easeIn(duration: 0.15)) { drag = CGSize(width: way * width * 1.1, height: 0) } completion: {
            then()
        }
    }

    /// Makes sure there is a piece in this place. False when they have seen it all.
    private func fill(_ place: Int) -> Bool {
        if place < art.count { return true }
        guard let anchor, let more = gallery.engine.after(gallery.taste, anchor: anchor, shown: art.map(\.id)) else { return false }
        art.append(more.piece)
        why[more.piece.id] = more.why
        return true
    }

    private func leave() {
        guard let piece, !isSet else { return }
        if !acted, at > 0 { // the first one was tapped open, which counted already
            let seconds = Date().timeIntervalSince(since)
            gallery.note(seconds < 1.3 ? .skipped : seconds > 4.5 ? .looked : .passed, piece)
        }
        acted = false
        since = Date()
    }

    private func next() {
        leave()
        guard fill(at + 1) else { return say("That’s all of them") }
        at += 1
        land(from: 1)
    }

    /// The new picture comes in from the side with a small bounce.
    private func land(from side: CGFloat) {
        guard !still else { return drag = .zero }
        drag = CGSize(width: side * width, height: 0)
        withAnimation(.bouncy) { drag = .zero }
    }

    private func back() {
        guard at > 0 else { return land(from: -1) }
        acted = false
        since = Date()
        at -= 1
        land(from: -1)
    }

    private func nope(_ piece: ArtPiece) {
        gallery.notMyStyle(piece)
        // What is still to come leaves out anything close to it.
        art = Array(art.prefix(at)) + art.dropFirst(at + 1).filter { !gallery.engine.blocked(gallery.taste, $0) }
        if anchor?.id == piece.id { anchor = art.first ?? gallery.hero }
        acted = false
        since = Date()
        guard fill(at) else {
            guard at > 0 else { return dismiss() }
            at -= 1
            return say("That’s all of them")
        }
        land(from: 1)
        say("Got it. Fewer like that.")
    }

    private func more(_ piece: ArtPiece) {
        gallery.note(.looked, piece)
        art = Array(art.prefix(at + 1))
        anchor = piece
        acted = true
        next()
    }

    private func save(_ piece: ArtPiece) {
        acted = true
        gallery.toggleSaved(piece)
        say(gallery.isSaved(piece) ? "Saved" : "Unsaved")
    }

    private func say(_ words: String) { withAnimation { note = words } }

    // MARK: Your wall, and buying

    private func make(_ go: @escaping @MainActor (Ready) -> Void) {
        guard !busy, let piece else { return }
        busy = true
        acted = true
        Task {
            defer { busy = false }
            do {
                let hanging = Hanging(try await Pictures.subjects(isSet ? art : [piece]), product: shownAs(piece))
                go(Ready(hanging: hanging))
            } catch {
                PhoneLog.fail("piece not opened", error)
                say("That didn’t load. Try again.")
            }
        }
    }

    /// Back from the camera: on to the sizes, if that is what they tapped there.
    private func afterWall() {
        guard let hanging = wanted else { return }
        wanted = nil
        buying = Ready(hanging: hanging)
    }
}

struct IconLabel: View {
    let icon: String
    let words: String
    var body: some View { Label(words, systemImage: icon) }
}

/// Sends a picture of the art on the wall to someone, with a question.
struct AskButton<Face: View>: View {
    @EnvironmentObject private var gallery: Gallery
    @Environment(\.displayScale) private var scale
    let prints: [OnWall]
    let name: String
    let product: Product
    @ViewBuilder let face: () -> Face
    @State private var asking: Asking?

    private struct Asking: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    var body: some View {
        Button { ask() } label: { face() }
            .sheet(item: $asking) { ShareSheet(items: [$0.image, "\(name) for our wall. Yep or nope?"], kind: "ask").presentationDetents([.medium, .large]) }
    }

    private func ask() {
        let card = VStack(spacing: 0) {
            Stage(room: gallery.room, prints: prints, product: product).frame(width: 390, height: 420)
            Text("\(name) for our wall. Yep or nope?").font(.gabarito(24, .extraBold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading).padding(18).background(Look.blue)
        }
        .frame(width: 390)
        let renderer = ImageRenderer(content: card)
        renderer.scale = max(scale, 2)
        guard let image = renderer.uiImage else { return PhoneLog.fail("picture for the roommate not drawn") }
        asking = Asking(image: image)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    /// For the counts, and only when it really left the app.
    let kind: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.completionWithItemsHandler = { [kind] _, sent, _, _ in
            if sent { Track.event(.share, ["kind": kind]) }
        }
        return sheet
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
