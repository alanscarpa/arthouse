import SwiftUI

// Someone's own photo, made into art. `LookStudio` does the work, these are the screens: the cards on
// top of the shop, picking a look, the wait, and a no. The result hangs in `BuyView`.

// MARK: - The cards on top of the shop

/// A dog, half photo and half king. Swipes on to a cat and to friends. Which ones comes from the server.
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
        var beforeFocus = LookFocus.usual
        var afterFocus = LookFocus.usual
        var kept: LookStudio.Kept?
        var look = ""
    }

    private var faces: [Face] {
        guard let menu = studio.menu, studio.isOn else {
            #if DEBUG
            return Face.samples
            #else
            return []
            #endif
        }
        let mine = studio.kept.first
        let free = studio.left ?? menu.free ?? 0
        var out: [Face] = []
        if let mine {
            out.append(Face(id: mine.id, before: mine.before, after: mine.after, name: mine.name, headline: "You made this.", line: "See it on the wall again", button: "See it", kept: mine))
        }
        for card in menu.cards where card.look != mine?.look {
            let name = menu.looks.first { $0.id == card.look }?.name ?? ""
            out.append(Face(id: card.id, before: card.before, after: card.after, name: name, headline: card.headline, line: free > 0 ? "Your photo as art, \(free) free" : "Your photo as art", button: card.button, beforeFocus: card.beforeFocus ?? .usual, afterFocus: card.afterFocus ?? .usual, look: card.look))
        }
        #if DEBUG
        if menu.cards.isEmpty { out += Face.samples.filter { $0.look != mine?.look } } // drawn ones, until the server has real ones
        #endif
        return Array(out.prefix(3))
    }

    var body: some View {
        let faces = faces
        if !faces.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                Text("Turn your pic into art").headline(26).padding(.horizontal, Look.side).accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(faces) { face in
                            Button { if let kept = face.kept { openKept(kept) } else { pick(face.look) } } label: {
                                LookCard(face: face, isShowing: (at ?? faces.first?.id) == face.id)
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, Look.side)
                            .containerRelativeFrame(.horizontal) // one whole card at a time
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $at)
                if faces.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(faces) { face in
                            let on = (at ?? faces.first?.id) == face.id
                            Capsule().fill(on ? Look.ink : Look.field).frame(width: on ? 20 : 7, height: 7)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                }
            }
            .padding(.top, 8)
        }
    }
}

#if DEBUG
extension LookCards.Face {
    /// Drawn stand-ins, so the cards can be seen before the AI is on. Left out of release builds
    /// (project.yml), and to be replaced by pictures the feature really made.
    static var samples: [LookCards.Face] {
        func one(_ file: String, _ look: String, _ name: String, _ headline: String, _ before: LookFocus, _ after: LookFocus) -> LookCards.Face? {
            guard let photo = Bundle.main.url(forResource: "sample-\(file)-a", withExtension: "jpg"),
                  let art = Bundle.main.url(forResource: "sample-\(file)-b", withExtension: "jpg") else { return nil }
            return LookCards.Face(id: file, before: photo, after: art, name: name, headline: headline, line: "Your photo as art, 3 free", button: "Use my pic", beforeFocus: before, afterFocus: after, look: look)
        }
        return [
            one("dog", "royal", "Royal", "Always knew it.", LookFocus(x: 0.589, y: 0.5, wide: 0.48), LookFocus(x: 0.578, y: 0.5, wide: 0.48)),
            one("cat", "loud-pop", "Loud", "Still judging you.", LookFocus(x: 0.432, y: 0.52, wide: 0.66), LookFocus(x: 0.405, y: 0.53, wide: 0.67)),
            one("pals", "anime", "Anime", "Main characters.", LookFocus(x: 0.432, y: 0.6, wide: 0.745), LookFocus(x: 0.51, y: 0.6, wide: 0.91)),
        ].compactMap { $0 }
    }
}
#endif

/// Two whole pictures with a slash between them: the photo left, the art right, each centered in its
/// own half. The slash slides in once and then stays: dragging changes the card, so it can't move the
/// line too.
private struct LookCard: View {
    let face: LookCards.Face
    let isShowing: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var isIn = false
    @State private var before: UIImage?
    @State private var after: UIImage?

    var body: some View {
        let at = isIn || still ? 0.5 : 0.6
        VStack(spacing: 0) {
            Look.field
                .aspectRatio(1 / 0.65, contentMode: .fit)
                .overlay {
                    ZStack {
                        if let after { Half(image: after, focus: face.afterFocus, isLeft: false) }
                        if let before { Half(image: before, focus: face.beforeFocus, isLeft: true).clipShape(Slash(at: at)) }
                        SlashLine(at: at).stroke(.white, lineWidth: 6)
                    }
                }
                .clipped()
            // Under the picture, so nothing covers a face or a crown.
            HStack {
                Text("Your pic")
                Spacer()
                Text(face.name)
            }
            .font(.gabarito(15, .extraBold))
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(.black)
            .foregroundStyle(.white)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(face.headline).font(.gabarito(22, .black)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(face.line).font(.gabarito(15)).foregroundStyle(Look.quietOnPanel).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(face.button).font(.gabarito(17, .extraBold)).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 44)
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
        .accessibilityLabel("\(face.headline) \(face.line), \(face.name). \(face.button)")
        .task(id: face.id) {
            before = await picture(face.before)
            after = await picture(face.after)
        }
        .task(id: isShowing) {
            guard isShowing, !isIn else { return }
            try? await Task.sleep(for: .seconds(0.35))
            if Task.isCancelled { return }
            withAnimation(.spring(duration: 0.6, bounce: 0.3)) { isIn = true }
        }
    }

    private func picture(_ url: URL) async -> UIImage? {
        guard let data = try? await URLSession.shared.data(from: url).0 else { return nil }
        return await UIImage(data: data)?.byPreparingForDisplay()
    }
}

/// One picture in one half of a card. What matters in it (`focus`) fits the half and sits in its
/// middle, and the picture always reaches the edges.
private struct Half: View {
    let image: UIImage
    let focus: LookFocus
    let isLeft: Bool

    var body: some View {
        GeometryReader { space in
            let place = self.place(in: space.size)
            Image(uiImage: image).resizable()
                .frame(width: place.width, height: place.height)
                .offset(x: place.minX, y: place.minY)
        }
        .clipped()
    }

    private func place(in card: CGSize) -> CGRect {
        let own = image.size
        guard own.width > 0, own.height > 0, card.width > 0 else { return .zero }
        let half = card.width / 2
        let lean = card.height * Slash.lean
        // From the card's edge to the far end of the slash.
        let left: CGFloat = isLeft ? 0 : half - lean
        let right: CGFloat = isLeft ? half + lean : card.width
        let middle: CGFloat = isLeft ? half / 2 : card.width - half / 2
        let fit = half * 0.97 / (CGFloat(focus.wide) * own.width)
        let cover = max((right - left) / own.width, card.height / own.height)
        let scale = max(fit, cover)
        let width = own.width * scale
        let height = own.height * scale
        let x = min(max(middle - CGFloat(focus.x) * width, right - width), left)
        let y = min(max(card.height / 2 - CGFloat(focus.y) * height, card.height - height), 0)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Everything left of a slanted line. `at` is where the line crosses the middle, 0 to 1.
private struct Slash: Shape {
    var at: Double
    var animatableData: Double {
        get { at }
        set { at = newValue }
    }

    /// How far the line leans to each side, as a share of the height.
    static let lean: CGFloat = 0.115

    func path(in rect: CGRect) -> Path {
        let x = rect.width * CGFloat(at), lean = rect.height * Slash.lean
        var path = Path()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: x + lean, y: 0))
        path.addLine(to: CGPoint(x: x - lean, y: rect.height))
        path.addLine(to: CGPoint(x: 0, y: rect.height))
        path.closeSubpath()
        return path
    }
}

private struct SlashLine: Shape {
    var at: Double
    var animatableData: Double {
        get { at }
        set { at = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let x = rect.width * CGFloat(at), lean = rect.height * Slash.lean
        var path = Path()
        // A little past both edges, so its ends don't show.
        path.move(to: CGPoint(x: x + lean * 1.1, y: -rect.height * 0.05))
        path.addLine(to: CGPoint(x: x - lean * 1.1, y: rect.height * 1.05))
        return path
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
    @State private var notYet = false
    /// The look that waits for a name.
    @State private var naming: LookMenu.Look?
    @State private var called = ""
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
    static let mostName = 14 // MOST_NAME in functions/look-letters.js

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
        .alert("The AI isn’t connected yet.", isPresented: $notYet) {
            Button("Hang it as is") { hangAsIs() }
            Button("Back", role: .cancel) {}
        } message: { Text("The looks here are drawn samples. Your photo can hang on the wall just as it is.\n\n\(studio.whyOff)") }
        .alert("One at a time. Still on the last one.", isPresented: $isBusy) {}
        .alert("Whose name goes on it?", isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }, presenting: naming) { look in
            TextField("Miso", text: $called)
            Button("Make it") { choose(.ready(look, called: name)) }
            Button("No name") { choose(.ready(look)) }
            Button("Back", role: .cancel) {}
        } message: { _ in Text("Up to \(Self.mostName) letters.") }
        .onAppear {
            studio.isWatched = true
            if !studio.isOn { Task { await studio.load() } }
            guard !hasBegun else { return }
            hasBegun = true
            if let made = start.made { return hang(made) }
            if studio.isOn, job == nil, let look = studio.menu?.looks.first(where: { $0.id == start.look }) { pick(look) }
        }
        .onDisappear { studio.isWatched = false }
        .onChange(of: doneID, initial: true) { _, id in
            guard id != nil, case .done(let made) = job?.state else { return }
            studio.clear()
            hang(made)
        }
    }

    /// What they typed, if it is a name. Too long is cut: the server would say no.
    private var name: String? {
        let text = String(called.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.mostName)).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// Some looks have room for a name. Everything that would stop it comes first, so nobody types one for nothing.
    private func pick(_ look: LookMenu.Look) {
        typing = false
        if look.asksName == true, studio.isOn, !studio.isMaking, studio.left != 0 { naming = look } else { choose(.ready(look)) }
    }

    private func choose(_ choice: LookChoice) {
        typing = false
        if !studio.isOn { notYet = true } else if studio.isMaking { isBusy = true } else if studio.left == 0 { noTries = true } else if studio.hasAgreed { studio.start(photo, choice) } else { asking = choice }
    }

    private func hangAsIs() {
        ready = Ready(hanging: Hanging([Subject(source: .photo(photo))], product: Product(size: PrintSize.with(id: "18x24") ?? Product().size)))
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
                Button { hangAsIs() } label: {
                    HStack(spacing: 16) {
                        Image(decorative: photo.shown, scale: 1).resizable().scaledToFit().frame(maxWidth: 112, maxHeight: 112)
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
                if studio.offer != nil { looks }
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
            ForEach(studio.offer?.looks ?? []) { look in
                Button { pick(look) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Look.field.aspectRatio(0.75, contentMode: .fit)
                            .overlay { AsyncImage(url: look.picture ?? LookMenu.sample(look.id)) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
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
        if let own = studio.offer?.words {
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
        "monster": ["Warning the city", "Hiding the snacks", "Stopping the trains"],
        "astronaut": ["Checking the zipper", "Counting down from ten", "Packing snacks for orbit"],
        "wanted": ["Dusting off the hat", "Asking the witnesses", "Hiding the socks"],
        "fight": ["Lacing the gloves", "Plugging in the enemy", "Ringing the bell"],
    ]

    private var busy: [String] {
        if case .ready(let look, _) = choice, let lines = Self.lines[look.id] { return lines }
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
            Text("About a minute.").font(.gabarito(17)).foregroundStyle(Look.quietOnPanel)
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
