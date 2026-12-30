import SafariServices
import SwiftUI

/// Pick a size, see it on the wall, pay. For a piece, a set or someone's own photo.
struct BuyView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    @EnvironmentObject private var looks: LookStudio
    @ObservedObject var hanging: Hanging
    let close: @MainActor () -> Void
    /// When this is a photo made into art.
    var look: LookResult?
    @State private var paying: Paying?
    /// The order on the payment page, until we know how it ended.
    @State private var order: String?
    @State private var practising = false
    @State private var done: Done?
    @State private var busy = false
    @State private var trouble: String?
    @State private var camera = false
    @State private var focus: (x: Double, y: Double)?
    @State private var more: Opened?
    @State private var showsBefore = false
    @State private var zoom: ZoomStart?
    @State private var thanked = false
    @State private var seen = false

    private struct Paying: Identifiable {
        let id: String
        let page: URL
    }

    private struct Done: Identifiable {
        let id = UUID()
        let test: Bool
    }

    private var art: ArtPiece? { hanging.isSet ? nil : hanging.subjects.first?.art }
    private var total: Int? { shop.total(hanging) }
    private var prints: [OnWall] {
        if showsBefore, let look { return [OnWall(look.before, size: hanging.product.size)] }
        return hanging.subjects.map { OnWall($0, size: hanging.product.size) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Stage(room: gallery.room, prints: prints, product: hanging.product, lower: 14, tap: { zoom = ZoomStart(prints: prints, first: $0) })
                    .frame(height: 340)
                    .contentShape(.rect)
                    .gesture(art == nil && !hanging.isSet && !showsBefore ? slide : nil)
                    .overlay(alignment: .bottomLeading) { if let look { before(look) } }
                panel
                if let art {
                    let like = gallery.engine.moreLike(art).filter { !gallery.engine.blocked(gallery.taste, $0) }.prefix(8)
                    VStack(alignment: .leading, spacing: 0) {
                        ArtRowView(row: ArtRow(id: "like", title: "More like this", why: nil, pieces: like.map(\.id)), show: { piece in
                            gallery.note(.opened, piece)
                            Track.event(.artOpened, ["place": "more-like-this", "what": "art", "genre": piece.genres.first ?? "none"])
                            more = Opened(art: [piece])
                        }, openSet: { _ in })
                    }
                    .padding(.bottom, 24)
                    .background(Look.page)
                    .foregroundStyle(Look.ink)
                }
            }
        }
        .background(Look.panel.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .top) { top }
        .safeAreaInset(edge: .bottom) { if let total { buy(total) } }
        .toolbar(.hidden, for: .navigationBar)
        .foregroundStyle(Look.onPanel)
        .fullScreenCover(isPresented: $camera) { HangView(hanging: hanging) {} }
        .fullScreenCover(item: $zoom) { ZoomScreen(start: $0) }
        .fullScreenCover(item: $more) { WallScreen(opened: $0) }
        .sheet(item: $paying, onDismiss: { Task { await lastLook() } }) { paying in PayPage(url: paying.page).ignoresSafeArea().task { await wait(for: paying.id) } }
        .sheet(isPresented: $practising) { practice }
        .fullScreenCover(item: $done, onDismiss: { close() }) { DoneView(hanging: hanging, test: $0.test) }
        .alert(trouble ?? "", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } })) {}
        .onAppear {
            let choices = shop.choices(hanging)
            if !choices.contains(hanging.product), let usual = shop.usual(hanging) { hanging.product = usual }
            if !seen { Track.event(.paywallSeen, ["place": hanging.what]) }
            seen = true
        }
    }

    private var top: some View {
        HStack {
            Button("Back", systemImage: "chevron.left") { dismiss() }.labelStyle(.iconOnly).buttonStyle(Pill())
            Spacer()
            Button { camera = true } label: { Label("Your wall", systemImage: "camera.fill") }.buttonStyle(Pill())
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    // MARK: The panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                if let total { Text(Shop.money(total)).headline(50) }
                Spacer(minLength: 0)
                Text(shop.isOpen ? "Shipping included.\n\(hangs)" : hangs).font(.gabarito(16)).multilineTextAlignment(.trailing).padding(.top, 4)
            }
            HStack(spacing: 6) {
                Text(heading).font(.gabarito(21, .extraBold))
                if let credit = art?.credit { Text(credit).font(.gabarito(16)).foregroundStyle(Look.quietOnPanel) }
            }
            .padding(.top, 10)
            if let soft { Text(soft).font(.gabarito(16, .bold)).foregroundStyle(Look.onOrange).padding(.horizontal, 12).padding(.vertical, 9).background(Look.orange, in: .rect(cornerRadius: 12)).padding(.top, 10) }
            SizePicker(hanging: hanging) { if let art { gallery.note(.sized, art) } }.padding(.top, 16)
            if hanging.product.kind == .framed { frames.padding(.top, 14) }
            if let look { again(look).padding(.top, 14) }
            HStack(spacing: 8) {
                AskButton(prints: prints, name: hanging.isSet ? "This set" : hanging.name, product: hanging.product) { IconLabel(icon: "bubble.left.fill", words: "Ask the roommate") }
                    .buttonStyle(BigButton(kind: .tile))
                if let art {
                    Button(gallery.isSaved(art) ? "Unsave" : "Save", systemImage: gallery.isSaved(art) ? "heart.fill" : "heart") { gallery.toggleSaved(art) }
                        .buttonStyle(IconButton(on: gallery.isSaved(art)))
                }
            }
            .padding(.top, 18)
            if shop.isTest {
                Text(shop.isPractice ? "Practice prices. Nothing is charged and nothing is printed." : "Test mode. Nothing is charged and nothing is printed.")
                    .font(.gabarito(15)).foregroundStyle(Look.quietOnPanel).padding(.top, 12)
            }
        }
        .padding(.horizontal, Look.side)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .background(Look.panel)
    }

    private var heading: String {
        guard hanging.isSet else { return hanging.name }
        return "\(hanging.name): \(hanging.subjects.map { $0.name }.joined(separator: ", "))"
    }

    /// Tap to go back and forth.
    private func before(_ look: LookResult) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { showsBefore.toggle() } } label: {
            VStack(spacing: 0) {
                if let other = showsBefore ? hanging.subjects.first : look.before {
                    Image(decorative: other.image(for: hanging.product.size), scale: 1).resizable().scaledToFit().frame(width: 66, height: 78)
                }
                Text(showsBefore ? "After" : "Before").font(.gabarito(14, .extraBold)).frame(width: 66, height: 26)
            }
            .background(Look.page).foregroundStyle(Look.ink)
            .clipShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .padding(12)
    }

    private func again(_ look: LookResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Button("Try another look") { dismiss() }.buttonStyle(BigButton(kind: .tile))
                Tries()
            }
            Menu {
                Button("It doesn’t look like them") { report(look, "not-me") }
                Button("Something’s wrong with it") { report(look, "wrong") }
                Button("It’s offensive") { report(look, "offensive") }
                Button("Throw it away", role: .destructive) {
                    Task { await looks.delete(look.made) }
                    dismiss()
                }
            } label: {
                Text("Something off?").font(.gabarito(16, .bold)).foregroundStyle(Look.quietOnPanel).frame(minHeight: 44)
            }
        }
        .alert("Thanks. A person will look at it.", isPresented: $thanked) {}
    }

    private func report(_ look: LookResult, _ why: String) {
        thanked = true
        Task { await looks.report(look.made, why: why) }
    }

    private var hangs: String {
        switch hanging.product.kind {
        case .poster: return "Hangs with poster strips, no drilling."
        case .canvas: return "Comes stretched, ready to hang."
        case .framed: return "Comes framed, ready to hang."
        }
    }

    private var soft: String? {
        if hanging.sizes.isEmpty { return "This pic is too small to print well. It still hangs here for free." }
        return hanging.quality(at: hanging.product.size) == .soft ? "This pic is small, so it may print a little soft at this size." : nil
    }

    private var frames: some View {
        HStack(spacing: 8) {
            ForEach(FrameStyle.allCases) { frame in
                let on = hanging.product.frame == frame
                Button { hanging.product.frame = frame } label: {
                    HStack(spacing: 8) {
                        Circle().fill(Color(uiColor: frame.color)).overlay { Circle().strokeBorder(.black.opacity(0.25)) }.frame(width: 20, height: 20)
                        Text(frame.name).font(.gabarito(16, .extraBold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(on ? Look.button : Look.tile, in: .rect(cornerRadius: Look.small))
                    .foregroundStyle(on ? Look.onButton : Look.onPanel)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// Their own photo slides under the print's edge, to pick what shows.
    private var slide: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { move in
                guard let subject = hanging.subjects.first else { return }
                let from = focus ?? (x: subject.focusX, y: subject.focusY)
                focus = from
                let crop = subject.crop(for: hanging.product.size)
                let inches = hanging.product.size.inches(landscape: subject.landscape)
                let scale = Room.pointsPerInch * Double(UIScreen.main.bounds.width) / Room.drawnWidth
                let across = Double(move.translation.width) / (inches.width * scale) * crop.width
                let down = Double(move.translation.height) / (inches.height * scale) * crop.height
                hanging.setFocus(subject.id, x: from.x - across, y: from.y - down)
            }
            .onEnded { _ in focus = nil }
    }

    // MARK: Paying

    private func buy(_ total: Int) -> some View {
        Button(busy ? "One moment…" : "Buy it, \(Shop.money(total))") { Task { await pay() } }
            .buttonStyle(BigButton())
            .disabled(busy || hanging.sizes.isEmpty)
            .padding(.horizontal, Look.side)
            .padding(.vertical, 10)
            .background(Look.panel)
    }

    private func pay() async {
        if shop.isPractice {
            Track.event(.beginCheckout, hanging.trackFacts)
            practising = true
            return
        }
        busy = true
        defer { busy = false }
        do {
            let checkout = try await Trace.tap("buy tapped") { try await shop.checkout(hanging) }
            order = checkout.id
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
                PhoneLog.step("order paid", ["order": id])
                finish(test: order.test, cents: order.price)
                return
            }
            if order.isOver {
                self.order = nil
                paying = nil
                Track.event(.checkoutLeft, hanging.trackFacts)
                Task { // its own, since this one ends with the sheet
                    try? await Task.sleep(for: .seconds(0.5))
                    trouble = "That payment page ran out of time. Nothing was charged. Tap Buy to try again."
                }
                return
            }
        }
    }

    /// They closed the payment page. Maybe right after paying, and our server hears that from Stripe a
    /// moment later, so this asks a few times before it counts them as gone.
    private func lastLook() async {
        guard let id = order else { return }
        for turn in 0..<5 {
            if turn > 0 { try? await Task.sleep(for: .seconds(2)) }
            guard order == id else { return } // done, or they tapped Buy again
            guard let now = try? await shop.order(id), order == id else { continue }
            if now.isPaid { return finish(test: now.test, cents: now.price) }
            if now.isOver {
                order = nil
                break
            }
        }
        Track.event(.checkoutLeft, hanging.trackFacts)
    }

    private func finish(test: Bool, cents: Int) {
        guard done == nil, order != nil || practising else { return }
        order = nil
        for art in hanging.subjects.compactMap({ $0.art }) { gallery.note(.ordered, art) }
        Track.event(.purchase, hanging.trackFacts.merging(["value": Double(cents) / 100, "currency": "USD"]) { _, new in new })
        paying = nil
        practising = false
        Task { await looks.load() } // a print brings more tries
        Task {
            try? await Task.sleep(for: .seconds(0.5)) // the sheet goes first
            done = Done(test: test)
        }
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Practice run").headline(30)
            Text("In the real app, the payment page opens here. This build can’t charge anything or print anything.").font(.gabarito(17)).foregroundStyle(Look.quiet)
            HStack { Text("\(hanging.name), \(hanging.product.words)"); Spacer(); Text(total.map { Shop.money($0) } ?? "") }.font(.gabarito(18, .bold)).padding(.vertical, 6)
            Spacer(minLength: 0)
            Button("Pretend I paid") { finish(test: true, cents: total ?? 0) }.buttonStyle(BigButton())
        }
        .padding(Look.side)
        .padding(.top, 10)
        .foregroundStyle(Look.ink)
        .background(Look.page)
        .presentationDetents([.height(320)])
        .presentationCornerRadius(26)
    }
}

/// The ways to buy it, each with its price, drawn next to each other to scale.
struct SizePicker: View {
    @EnvironmentObject private var shop: Shop
    @ObservedObject var hanging: Hanging
    var picked: @MainActor () -> Void = {}

    var body: some View {
        let choices = shop.choices(hanging)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(choices, id: \.self) { choice($0) }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func same(_ product: Product) -> Bool { product.kind == hanging.product.kind && product.size == hanging.product.size }

    private func choice(_ product: Product) -> some View {
        let on = same(product)
        let scale: CGFloat = 3.2
        let edge: CGFloat = product.kind == .framed ? 4 : 0
        let lift: CGFloat = product.kind == .poster ? 1 : 3
        let price = shop.total(hanging.subjects.map { _ in product }).map { Shop.money($0) }
        return Button {
            hanging.product = Product(kind: product.kind, size: product.size, frame: hanging.product.frame)
            if !on { Track.event(.sizePicked, hanging.trackFacts) }
            picked()
        } label: {
            VStack(spacing: 10) {
                if let subject = hanging.subjects.first {
                    let inches = product.size.inches(landscape: subject.landscape)
                    PrintLook(print: OnWall(subject, size: product.size))
                        .frame(width: CGFloat(inches.width) * scale, height: CGFloat(inches.height) * scale)
                        .padding(edge)
                        .background(edge > 0 ? Color(uiColor: hanging.product.frame.color) : Color.clear)
                        .shadow(color: .black.opacity(product.kind == .poster ? 0.12 : 0.3), radius: lift, y: lift)
                }
                VStack(spacing: 1) {
                    if let price { Text(price).headline(25) }
                    Text(product.kind.name).font(.gabarito(15, .bold))
                    Text(product.size.name).font(.gabarito(15, .bold))
                }
                .frame(minWidth: 104)
                .padding(.vertical, 9)
                .background(on ? Look.button : Look.tile.opacity(0.55), in: .rect(cornerRadius: Look.small))
                .foregroundStyle(on ? Look.onButton : Look.onPanel)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([product.words, price].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// Stripe's own page, in Safari, so no card number ever touches the app. It offers Apple Pay itself.
struct PayPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct DoneView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gallery: Gallery
    let hanging: Hanging
    let test: Bool
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(test ? "It would be\non the way." : "It’s on\nthe way.").headline(test ? 46 : 58)
            Stage(room: gallery.room, prints: hanging.subjects.map { OnWall($0, size: hanging.product.size) }, product: hanging.product)
                .frame(height: 320)
                .clipShape(.rect(cornerRadius: 20))
                .padding(.top, 22)
            Text("\(hanging.name), \(hanging.product.words)").font(.gabarito(20, .extraBold)).padding(.top, 16)
            Text(test ? "This was a test. Nothing was charged and nothing gets printed." : "We print it and send it to you. Follow it under Saved, Orders.").font(.gabarito(17)).foregroundStyle(Look.quietOnPanel).padding(.top, 4)
            Spacer()
            Button("Keep looking") { dismiss() }.buttonStyle(BigButton())
        }
        .padding(Look.side)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Look.panel.ignoresSafeArea())
        .foregroundStyle(Look.onPanel)
        .onAppear { shown = true }
        .sensoryFeedback(.success, trigger: shown)
    }
}
