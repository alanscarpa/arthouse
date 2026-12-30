import SwiftUI

// Someone's own photo, made into art. `LookStudio` does the work, these are the screens: the cards on
// top of the shop, picking a look, the wait, and a no. The result hangs in `BuyView`.

// MARK: - The cards on top of the shop

/// A dog before, a dog after. Swipes on to a cat and to friends. Which ones comes from the server.
/// After their first picture, the first card is their own.
struct LookCards: View {
    @EnvironmentObject private var studio: LookStudio
    /// Tapped a sample: pick a photo for this look.
    let pick: @MainActor (_ look: String) -> Void
    let openKept: @MainActor (LookStudio.Kept) -> Void
    @State private var at: String?

    struct Face: Identifiable {
        let id: String
        let before: URL
        let after: URL
        let name: String
        let headline: String
        let line: String
        let button: String
        var kept: LookStudio.Kept?
        var look = ""
    }

    private var faces: [Face] {
        guard let menu = studio.menu, studio.isOn else { return [] }
        let mine = studio.kept.first
        let free = studio.left ?? menu.free ?? 0
        var out: [Face] = []
        if let mine {
            out.append(Face(id: mine.id, before: mine.before, after: mine.after, name: mine.name, headline: "You made this.", line: "See it on the wall again", button: "See it", kept: mine))
        }
        for card in menu.cards where card.look != mine?.look {
            let name = menu.looks.first { $0.id == card.look }?.name ?? ""
            out.append(Face(id: card.id, before: card.before, after: card.after, name: name, headline: card.headline, line: free > 0 ? "Your photo as art, \(free) free" : "Your photo as art", button: card.button, look: card.look))
        }
        return Array(out.prefix(3))
    }

    var body: some View {
        let faces = faces
        if !faces.isEmpty {
            VStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(faces) { face in
                            Button { if let kept = face.kept { openKept(kept) } else { pick(face.look) } } label: {
                                LookCard(face: face, isShowing: (at ?? faces.first?.id) == face.id)
                            }
                            .buttonStyle(.plain)
                            .containerRelativeFrame(.horizontal) { width, _ in min(faces.count > 1 ? width - 38 : width, faces.count > 1 ? 330 : 354) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $at)
                .contentMargins(.horizontal, Look.side, for: .scrollContent)
                if faces.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(faces) { face in
                            let on = (at ?? faces.first?.id) == face.id
                            Capsule().fill(on ? Look.ink : Look.field).frame(width: on ? 20 : 7, height: 7)
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            .padding(.top, 8)
        }
    }
}

/// The photo turns into the art once, left to right, and then stays in the corner.
private struct LookCard: View {
    let face: LookCards.Face
    let isShowing: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var share: CGFloat = 0
    @State private var isOver = false

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    sample(face.after, space.size)
                    sample(face.before, space.size).mask(alignment: .trailing) { Rectangle().frame(width: space.size.width * (1 - share)) }
                    Rectangle().fill(.white).frame(width: 4).offset(x: (space.size.width + 4) * share - 4) // out of sight at both ends
                }
            }
            .frame(height: 208)
            .clipped()
            .overlay(alignment: .topTrailing) {
                Text(face.name).font(.gabarito(15, .extraBold)).padding(.horizontal, 11).padding(.vertical, 7)
                    .background(.black.opacity(0.85), in: .rect(cornerRadius: 11)).foregroundStyle(.white).padding(10)
            }
            .overlay(alignment: .bottomLeading) {
                if isOver {
                    sample(face.before, CGSize(width: 74, height: 48)).clipShape(.rect(cornerRadius: 9))
                        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white, lineWidth: 3) }
                        .padding(10).transition(.opacity)
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(face.headline).font(.gabarito(22, .black)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(face.line).font(.gabarito(15)).foregroundStyle(Look.quietOnPanel).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(face.button).font(.gabarito(17, .extraBold)).padding(.horizontal, 15).frame(minHeight: 44)
                    .background(Look.button, in: .rect(cornerRadius: Look.small)).foregroundStyle(Look.onButton)
            }
            .padding(.leading, 16)
            .padding(.trailing, 11)
            .padding(.vertical, 11)
            .background(Look.panel)
            .foregroundStyle(Look.onPanel)
        }
        .clipShape(.rect(cornerRadius: 20))
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(face.headline) \(face.line). \(face.button)")
        .task(id: isShowing) {
            guard isShowing, !isOver else { return }
            if !still {
                try? await Task.sleep(for: .seconds(0.9))
                if Task.isCancelled { return }
                withAnimation(.easeInOut(duration: 1.1)) { share = 1 }
                try? await Task.sleep(for: .seconds(1.1))
            }
            share = 1
            withAnimation { isOver = true }
        }
    }

    private func sample(_ url: URL, _ size: CGSize) -> some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Look.field }
            .frame(width: size.width, height: size.height)
            .clipped()
    }
}

/// How many tries are left, as dots.
struct Tries: View {
    @EnvironmentObject private var studio: LookStudio

    var body: some View {
        if let left = studio.left {
            HStack(spacing: 5) {
                if left <= 3 {
                    ForEach(0..<3, id: \.self) { n in
                        Circle().strokeBorder(n < left ? Look.orange : Look.ink, lineWidth: n < left ? 6 : 2).frame(width: 12, height: 12)
                    }
                }
                Text("\(left) free left").font(.gabarito(16, .extraBold))
            }
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - From a photo to a print

/// A photo to do something with, and the look they already chose, if any.
struct LookStart: Identifiable {
    let id = UUID()
    let photo: Picture
    var look: String?
    /// One they made before: opens on the wall.
    var made: LookStudio.Made?
}

/// Leave it as is, or make it art. Ends on the wall, with sizes and prices.
struct LookFlow: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var studio: LookStudio
    let start: LookStart
    @State private var ready: Ready?
    @State private var asking: LookChoice?
    @State private var words = ""
    @State private var noTries = false
    @State private var isBusy = false
    @State private var hasBegun = false
    @FocusState private var typing: Bool

    private struct Ready: Identifiable, Hashable {
        let id = UUID()
        let hanging: Hanging
        var look: LookResult?
        static func == (one: Ready, two: Ready) -> Bool { one.id == two.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    static let mostWords = 160 // MOST_WORDS in functions/look-menu.js

    private var photo: Picture { start.photo }
    private var job: LookStudio.Job? { studio.job.flatMap { $0.photo.id == photo.id ? $0 : nil } }
    private var doneID: String? {
        if case .done(let made) = job?.state { return made.id }
        return nil
    }

    var body: some View {
        NavigationStack {
            Group {
                switch job?.state {
                case .making: WaitView(photo: photo, choice: job?.choice, cancel: { studio.clear() }, leave: { dismiss() })
                case .failed(let words, let refused): OopsView(words: words, refused: refused) { studio.clear() }
                default: picker
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $ready) { ready in BuyView(hanging: ready.hanging, close: { dismiss() }, look: ready.look) }
        }
        .sheet(item: $asking) { choice in
            if let agree = studio.menu?.agree {
                AgreeSheet(agree: agree) {
                    studio.agree()
                    asking = nil
                    studio.start(photo, choice)
                }
            }
        }
        .alert("That’s all the free ones.", isPresented: $noTries) {} message: { Text("Order any print and get \(studio.menu?.perOrder ?? 10) more. Leaving your photo as it is never uses one.") }
        .alert("One at a time. Still on the last one.", isPresented: $isBusy) {}
        .onAppear {
            studio.isWatched = true
            guard !hasBegun else { return }
            hasBegun = true
            if let made = start.made { return hang(made) }
            if job == nil, let look = studio.menu?.looks.first(where: { $0.id == start.look }) { choose(.ready(look)) }
        }
        .onDisappear { studio.isWatched = false }
        .onChange(of: doneID, initial: true) { _, id in
            guard id != nil, case .done(let made) = job?.state else { return }
            studio.clear()
            hang(made)
        }
    }

    private func choose(_ choice: LookChoice) {
        typing = false
        if studio.isMaking { isBusy = true } else if studio.left == 0 { noTries = true } else if studio.hasAgreed { studio.start(photo, choice) } else { asking = choice }
    }

    private func hang(_ made: LookStudio.Made) {
        let hanging = Hanging([Subject(source: .photo(made.picture))], product: Product(size: PrintSize.with(id: "18x24") ?? Product().size))
        ready = Ready(hanging: hanging, look: LookResult(before: Subject(source: .photo(photo)), made: made))
    }

    // MARK: Picking

    private var picker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Button("Close", systemImage: "chevron.left") { dismiss() }.labelStyle(.iconOnly).buttonStyle(Pill())
                    Text("Your pic").headline(34)
                }
                Button {
                    ready = Ready(hanging: Hanging([Subject(source: .photo(photo))], product: Product(size: PrintSize.with(id: "18x24") ?? Product().size)))
                } label: {
                    HStack(spacing: 16) {
                        Image(decorative: photo.shown, scale: 1).resizable().scaledToFill().frame(width: 84, height: 112).clipped()
                            .shadow(color: .black.opacity(0.25), radius: 5, y: 4)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Leave it as is").font(.gabarito(22, .black))
                            Text("Straight to sizes").font(.gabarito(17)).foregroundStyle(Look.quiet)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 18, weight: .black))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.top, 18)
                if studio.isOn { looks }
            }
            .padding(Look.side)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Look.page)
        .foregroundStyle(Look.ink)
    }

    @ViewBuilder private var looks: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Or go wild").headline(26)
            Spacer()
            Tries()
        }
        .padding(.top, 26)
        .padding(.bottom, 12)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3), spacing: 14) {
            ForEach(studio.menu?.looks ?? []) { look in
                Button { choose(.ready(look)) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Look.field.aspectRatio(0.75, contentMode: .fit)
                            .overlay { AsyncImage(url: look.picture) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
                            .clipped()
                        Text(look.name).font(.gabarito(17, .extraBold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(look.name). \(look.line)")
                .accessibilityAddTraits(.isButton)
            }
        }
        .opacity(studio.left == 0 ? 0.4 : 1)
        if let own = studio.menu?.words {
            HStack(spacing: 8) {
                TextField("", text: $words, prompt: Text(own.hint).foregroundStyle(Look.quietOnPanel))
                    .font(.gabarito(18, .bold))
                    .submitLabel(.go)
                    .focused($typing)
                    .onSubmit { say() }
                    .onChange(of: words) { _, now in if now.count > Self.mostWords { words = String(now.prefix(Self.mostWords)) } }
                    .accessibilityLabel("Describe your own look")
                Button { say() } label: {
                    Text("Go").font(.gabarito(17, .extraBold)).padding(.horizontal, 16).frame(minHeight: 44)
                        .background(Look.button, in: .rect(cornerRadius: 12)).foregroundStyle(Look.onButton)
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 15)
            .padding(.trailing, 5)
            .frame(minHeight: 54)
            .background(Look.panel, in: .rect(cornerRadius: 16))
            .foregroundStyle(Look.onPanel)
            .padding(.top, 20)
        }
    }

    private func say() {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { typing = true } else { choose(.words(text)) }
    }
}

extension LookChoice: Identifiable {
    var id: Self { self }
}

/// What a photo became, for the screen with the sizes.
struct LookResult {
    let before: Subject
    let made: LookStudio.Made
}

/// One they made before, from the shop or from Saved.
struct KeptLookScreen: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var studio: LookStudio
    let kept: LookStudio.Kept
    @State private var start: LookStart?
    @State private var gone = false

    var body: some View {
        if let start {
            LookFlow(start: start)
        } else {
            ZStack { Look.page.ignoresSafeArea(); ProgressView() }
                .task {
                    do {
                        let (before, made) = try await studio.open(kept)
                        start = LookStart(photo: before, made: made)
                    } catch {
                        PhoneLog.fail("made picture not opened", error)
                        gone = true
                    }
                }
                .alert("That one didn’t open.", isPresented: $gone) { Button("OK") { dismiss() } }
        }
    }
}

// MARK: - Around it

/// Asked once, before the first photo goes anywhere, and again when the text changes. Names the company.
private struct AgreeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let agree: LookMenu.Agree
    let yes: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Send this photo?").headline(30)
            ScrollView { Text(agree.text).font(.gabarito(18)).foregroundStyle(Look.quiet).frame(maxWidth: .infinity, alignment: .leading) }
                .scrollBounceBehavior(.basedOnSize)
            if let privacy = Links.privacy { Link("How we handle photos", destination: privacy).font(.gabarito(16, .bold)) }
            HStack(spacing: 8) {
                Button("Not now") { dismiss() }.buttonStyle(BigButton(kind: .page))
                Button("Send it") { yes() }.buttonStyle(BigButton())
            }
        }
        .padding(Look.side)
        .padding(.top, 12)
        .background(Look.page)
        .foregroundStyle(Look.ink)
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(26)
    }
}

/// The photo gets painted over in stripes while the line under it changes.
private struct WaitView: View {
    let photo: Picture
    let choice: LookChoice?
    let cancel: @MainActor () -> Void
    let leave: @MainActor () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var painted = false

    private static let lines: [String: [String]] = [
        "royal": ["Finding a crown that fits", "Ironing the cape", "Practicing the wave"],
        "anime": ["Making the eyes bigger", "Fluffing the clouds", "Cueing the theme song"],
        "loud": ["Turning it up", "Louder", "A bit louder"],
        "comic": ["Inking the lines", "Adding the dots", "Writing POW in the margins"],
        "album": ["Booking the studio", "Picking the single", "Arguing about the font"],
        "paper": ["Finding the good scissors", "Gluing it down", "Peeling glue off our fingers"],
    ]

    private var busy: [String] {
        if case .ready(let look) = choice, let lines = Self.lines[look.id] { return lines }
        return ["Reading your mind", "Squinting at it", "Adding one more thing"]
    }

    var body: some View {
        let lines = busy
        VStack(spacing: 0) {
            Spacer()
            Image(decorative: photo.shown, scale: 1).resizable().scaledToFit()
                .overlay {
                    HStack(spacing: 0) {
                        ForEach(0..<5, id: \.self) { n in
                            Rectangle().fill(Look.ranks[n % Look.ranks.count].opacity(0.75))
                                .scaleEffect(y: painted ? 1 : 0, anchor: n.isMultiple(of: 2) ? .top : .bottom)
                                .animation(still ? nil : .easeInOut(duration: 1.6).delay(Double(n) * 0.35).repeatForever(autoreverses: true), value: painted)
                        }
                    }
                }
                .clipped()
                .frame(maxHeight: 320)
            TimelineView(.periodic(from: .now, by: 2)) { time in
                Text(lines[Int(time.date.timeIntervalSinceReferenceDate / 2) % lines.count])
                    .headline(29).multilineTextAlignment(.center).frame(minHeight: 70)
            }
            .padding(.top, 28)
            Text("About half a minute.").font(.gabarito(17)).foregroundStyle(Look.quietOnPanel)
            Spacer()
            HStack(spacing: 8) {
                Button("Cancel") { cancel() }.buttonStyle(BigButton(kind: .tile))
                Button("Keep shopping") { leave() }.buttonStyle(BigButton())
            }
        }
        .padding(Look.side)
        .frame(maxWidth: .infinity)
        .background(Look.panel.ignoresSafeArea())
        .foregroundStyle(Look.onPanel)
        .onAppear { if !still { painted = true } }
    }
}

private struct OopsView: View {
    let words: String
    let refused: Bool
    let again: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Text(refused ? "We can’t\nmake that one." : "That one\nflopped.").headline(46).lineSpacing(-6)
            Text("\(words) It didn’t use up a try.").font(.gabarito(19))
            Button("Try another look") { again() }.buttonStyle(BigButton()).padding(.top, 10)
            Spacer()
        }
        .padding(Look.side)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Look.panel.ignoresSafeArea())
        .foregroundStyle(Look.onPanel)
    }
}
