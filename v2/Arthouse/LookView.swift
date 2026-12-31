import SwiftUI

// Someone's own photo, made into art. `LookStudio` does the work, these are the screens: the cards on
// top of the shop, picking a look, the wait, and a no. The result hangs in `BuyView`.

// MARK: - The cards on top of the shop

/// A dog, and next to it the dog as a king. Swipes on to the next one. Which ones comes from the server.
/// After their first picture, the first card is their own. A sample only shows what can come out: every
/// one leads to the same place, and they pick the look there.
struct LookCards: View {
    @EnvironmentObject private var studio: LookStudio
    /// Tapped a sample: pick a photo, then a look. Which sample is only for the count.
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
        /// What has to show of the photo. Without it: all of it.
        var beforeFocus: LookFocus?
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
        let free = studio.left ?? menu.free ?? 0
        var cards = menu.cards.map { card -> Face in
            let name = menu.looks.first { $0.id == card.look }?.name ?? ""
            return Face(id: card.id, before: card.before, after: card.after, name: name, headline: card.headline, line: "Pick from \(menu.looks.count) looks" + (free > 0 ? ", \(free) free" : ""), button: card.button, beforeFocus: card.beforeFocus, look: card.look)
        }
        #if DEBUG
        if cards.isEmpty { cards = Face.samples } // until the server has its own
        #endif
        // Their own takes the first one's place, so the others stay where they are.
        if let mine = studio.kept.first {
            cards = [Face(id: mine.id, before: mine.before, after: mine.after, name: mine.name, headline: "You made this.", line: "See it on the wall again", button: "See it", kept: mine)] + cards.dropFirst()
        }
        return Array(cards.prefix(3))
    }

    var body: some View {
        let faces = faces
        if !faces.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                Text("Turn your pic into art").headline(26).padding(.horizontal, Look.side).accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(Array(faces.enumerated()), id: \.element.id) { n, face in
                            Button { if let kept = face.kept { openKept(kept) } else { pick(face.look) } } label: {
                                LookCard(face: face, back: Look.cards[n % Look.cards.count], isShowing: (at ?? faces.first?.id) == face.id)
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
    /// Real ones, made by the AI, so the cards can be seen before the server is on.
    /// Left out of release builds (project.yml).
    static var samples: [LookCards.Face] {
        func one(_ photo: String, _ look: String, _ name: String, _ headline: String, _ shows: LookFocus = LookFocus(x: 0.42, y: 0.7, wide: 0.78)) -> LookCards.Face? {
            guard let before = Bundle.main.url(forResource: "sample-\(photo)-a", withExtension: "jpg"), let after = LookMenu.sample(look) else { return nil }
            return LookCards.Face(id: look, before: before, after: after, name: name, headline: headline, line: "Pick from \(LookMenu.practice.looks.count) looks, 3 free", button: "Use my pic", beforeFocus: shows, look: look)
        }
        return [
            one("dog", "royal", "Royal portrait", "Always knew it."),
            one("couple", "anime", "Anime hero", "Main characters.", LookFocus(x: 0.55, y: 0.5, wide: 0.85)),
            one("cat", "monster", "Monster movie", "Big cat energy."),
        ].compactMap { $0 }
    }
}
#endif

/// The photo, a slash, and the whole poster it became. The slash slides in once and then stays:
/// dragging changes the card, so it can't move the line too.
private struct LookCard: View {
    let face: LookCards.Face
    /// Behind the poster.
    let back: Color
    let isShowing: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var isIn = false
    @State private var before: UIImage?
    @State private var after: UIImage?

    var body: some View {
        let at = isIn || still ? Slash.rest : Slash.rest + 0.12
        VStack(spacing: 0) {
            back
                .aspectRatio(1 / 0.7, contentMode: .fit)
                .overlay {
                    GeometryReader { space in
                        let line = Slash.right(in: space.size)
                        ZStack(alignment: .topLeading) {
                            if let after {
                                Image(uiImage: after).resizable().scaledToFit()
                                    .shadow(color: .black.opacity(0.4), radius: 5, y: 4)
                                    .frame(width: max(space.size.width - line - 20, 0), height: max(space.size.height - 22, 0))
                                    .offset(x: line + 9, y: 11)
                            }
                            Group {
                                if let before { PhotoSide(image: before, focus: face.beforeFocus) } else { Look.field }
                            }
                            .clipShape(Slash(at: at))
                            SlashLine(at: at).stroke(.white, lineWidth: 6)
                        }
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

/// The photo, left of the slash. What matters in it (`focus`) fits and sits in the middle, and the photo
/// reaches the edges. Without a focus all of it shows, on a blurred copy of itself.
private struct PhotoSide: View {
    let image: UIImage
    let focus: LookFocus?

    var body: some View {
        GeometryReader { space in
            if let focus {
                let place = self.place(focus, in: space.size)
                Image(uiImage: image).resizable()
                    .frame(width: place.width, height: place.height)
                    .offset(x: place.minX, y: place.minY)
            } else {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: Slash.right(in: space.size), height: space.size.height)
                    .clipped()
                    .blur(radius: 18, opaque: true)
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(width: max(Slash.left(in: space.size) - 14, 0), height: max(space.size.height - 22, 0))
                    .offset(x: 9, y: 11)
            }
        }
        .clipped()
    }

    private func place(_ focus: LookFocus, in card: CGSize) -> CGRect {
        let own = image.size
        guard own.width > 0, own.height > 0, card.width > 0 else { return .zero }
        let middle = card.width * CGFloat(Slash.rest)
        let right = Slash.right(in: card)
        let fit = middle * 0.97 / (CGFloat(focus.wide) * own.width)
        let cover = max(right / own.width, card.height / own.height)
        let scale = max(fit, cover)
        let width = own.width * scale
        let height = own.height * scale
        let x = min(max(middle / 2 - CGFloat(focus.x) * width, right - width), 0)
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
    static let lean: CGFloat = 0.09
    /// Where the line ends up. Left of the middle, so the poster gets the bigger part.
    static let rest = 0.425
    /// How far right the line gets, at the top, and how far left, at the bottom.
    static func right(in card: CGSize) -> CGFloat { card.width * CGFloat(rest) + card.height * lean }
    static func left(in card: CGSize) -> CGFloat { card.width * CGFloat(rest) - card.height * lean }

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

/// A photo to do something with. Never with a look: they pick that on the next screen, and nothing is made before.
struct LookStart: Identifiable {
    let id = UUID()
    let photo: Picture
    /// They came to have art made (a card on top of the shop), so the looks come first.
    var isForLook = false
    /// Opened from "Your pic is ready": no new photo.
    var isBack = false
    /// One they made before: opens on the wall.
    var made: LookStudio.Made?
}

/// Leave it as is, or make it art. Ends on the wall, with sizes and prices.
struct LookFlow: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var studio: LookStudio
    let start: LookStart
    @State private var ready: Ready?
    @State private var asking: Asking?
    /// They answered the last question, so closing the sheet isn't leaving.
    @State private var isAnswered = false
    /// What they said about this photo: somebody in it is under 18. Nil until asked.
    @State private var hasKids: Bool?
    @State private var tooYoung = false
    @State private var words = ""
    @State private var noTries = false
    @State private var isBusy = false
    @State private var notYet = false
    @State private var hasBegun = false
    @FocusState private var typing: Bool

    private struct Ready: Identifiable, Hashable {
        let id = UUID()
        let hanging: Hanging
        var look: LookResult?
        static func == (one: Ready, two: Ready) -> Bool { one.id == two.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    /// What has to be answered before a photo goes anywhere, one after the other in one sheet.
    private struct Asking: Identifiable {
        enum Step { case adult, agree, kids }
        let id = UUID()
        let choice: LookChoice
        var step: Step
        /// The server saw somebody who may be under 18 after all.
        var isSecondLook = false
    }

    static let mostWords = 160 // MOST_WORDS in functions/look-menu.js

    private var photo: Picture { start.photo }
    private var job: LookStudio.Job? { studio.job.flatMap { $0.photo.id == photo.id ? $0 : nil } }
    private var isAskedAboutKids: Bool {
        if case .failed(_, refused: _, asksAboutKids: true) = job?.state { return true }
        return false
    }
    private var doneID: String? {
        if case .done(let made) = job?.state { return made.id }
        return nil
    }

    var body: some View {
        NavigationStack {
            Group {
                switch job?.state {
                case .making: WaitView(photo: photo, choice: job?.choice, cancel: { studio.clear() }, leave: { dismiss() })
                case .failed(_, refused: _, asksAboutKids: true): picker // the question comes up over it
                case .failed(let words, let refused, _): OopsView(words: words, refused: refused) { studio.clear() }
                default: picker
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $ready) { ready in BuyView(hanging: ready.hanging, close: { dismiss() }, look: ready.look) }
        }
        .sheet(item: $asking, onDismiss: {
            if studio.saidTooYoung { tooYoung = true } else if !isAnswered { Track.event(.lookLeft, ["kind": "said-no"]) }
        }) { question($0) }
        .alert("No problem.", isPresented: $tooYoung) {
            Button("Hang it as is") { hangAsIs() }
            Button("Back", role: .cancel) {}
        } message: { Text("The AI looks are for 18 and up. Your photo hangs and prints just as it is, any size you like.") }
        .alert("That’s all the free ones.", isPresented: $noTries) {} message: { Text("Order any print and get \(studio.menu?.perOrder ?? 10) more. Leaving your photo as it is never uses one.") }
        .alert("The AI isn’t connected yet.", isPresented: $notYet) {
            Button("Hang it as is") { hangAsIs() }
            Button("Back", role: .cancel) {}
        } message: { Text("The posters here are samples the AI made. Yours can hang on the wall just as it is.\n\n\(studio.whyOff)") }
        .alert("One at a time. Still on the last one.", isPresented: $isBusy) {}
        .onAppear {
            studio.isWatched = true
            if !studio.isOn { Task { await studio.load() } }
            guard !hasBegun else { return }
            hasBegun = true
            if let made = start.made { return hang(made) }
            if !start.isBack { Track.screen(.looks) }
        }
        .onDisappear { studio.isWatched = false }
        .onChange(of: isAskedAboutKids, initial: true) { _, asked in
            guard asked, let choice = job?.choice else { return }
            studio.clear()
            isAnswered = false
            asking = Asking(choice: choice, step: .kids, isSecondLook: true)
        }
        .onChange(of: doneID, initial: true) { _, id in
            guard id != nil, case .done(let made) = job?.state else { return }
            studio.clear()
            hang(made)
        }
    }

    private func choose(_ choice: LookChoice) {
        typing = false
        if !studio.isOn { notYet = true } else if studio.isMaking { isBusy = true } else if studio.left == 0 {
            Track.event(.lookRefused, ["kind": "tries"])
            noTries = true
        } else if studio.saidTooYoung { tooYoung = true } else {
            Task {
                if hasKids == nil, await !studio.shouldAskAboutKids(photo) { hasKids = false }
                goOn(choice)
            }
        }
    }

    /// Asks what still has to be asked, and sends the photo when nothing is left.
    private func goOn(_ choice: LookChoice) {
        let step: Asking.Step? = !studio.isAdult ? .adult : !studio.hasAgreed ? .agree : hasKids == nil ? .kids : nil
        if let step {
            isAnswered = false
            if asking == nil { asking = Asking(choice: choice, step: step) } else { asking?.step = step }
        } else {
            isAnswered = true
            asking = nil
            // With kids in it, back to the picker, which now has only the looks for them.
            if hasKids == true, !isForKids(choice) { return }
            studio.start(photo, choice, hasKids: hasKids ?? false)
        }
    }

    private func isForKids(_ choice: LookChoice) -> Bool {
        if case .ready(let look) = choice { return look.kids == true }
        return false
    }

    @ViewBuilder private func question(_ asked: Asking) -> some View {
        switch asked.step {
        case .adult:
            if let adult = studio.menu?.adult {
                AskSheet(title: "Are you 18 or older?", text: adult.text, no: "Not yet", yes: "I’m 18 or older") {
                    studio.say(isAdult: false)
                    asking = nil // the friendly way back comes up when the sheet is gone
                } onYes: {
                    studio.say(isAdult: true)
                    goOn(asked.choice)
                }
            }
        case .agree:
            if let agree = studio.menu?.agree {
                AskSheet(title: "Send this photo?", text: agree.text, no: "Not now", yes: "Send it") { asking = nil } onYes: {
                    studio.agree()
                    goOn(asked.choice)
                }
            }
        case .kids:
            if let guardian = studio.menu?.guardian {
                AskSheet(title: asked.isSecondLook ? "Is that a kid\nwe see?" : "Any kids\nin this photo?", text: guardian.text,
                         no: asked.isSecondLook ? "Pick another photo" : "No kids", yes: asked.isSecondLook ? "It’s OK to use" : "Yes, and it’s OK") {
                    if asked.isSecondLook {
                        asking = nil
                        dismiss()
                    } else {
                        hasKids = false
                        goOn(asked.choice)
                    }
                } onYes: {
                    hasKids = true
                    goOn(asked.choice)
                }
            }
        }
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
                    Text(looksFirst ? "Pick a look" : "Your pic").headline(34).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if looksFirst {
                        Image(decorative: photo.shown, scale: 1).resizable().scaledToFit().frame(maxWidth: 64, maxHeight: 64)
                            .shadow(color: .black.opacity(0.25), radius: 4, y: 3)
                    }
                }
                if looksFirst {
                    looks
                    asIs.padding(.top, 26)
                } else {
                    asIs.padding(.top, 18)
                    if studio.offer != nil { looks }
                }
            }
            .padding(Look.side)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Look.page)
        .foregroundStyle(Look.ink)
    }

    private var looksFirst: Bool { start.isForLook && studio.offer != nil }

    private var asIs: some View {
        Button { Track.event(.lookLeft, ["kind": "as-is"]); hangAsIs() } label: {
            HStack(spacing: 16) {
                Image(decorative: photo.shown, scale: 1).resizable().scaledToFit().frame(maxWidth: 112, maxHeight: 112)
                    .shadow(color: .black.opacity(0.25), radius: 5, y: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(looksFirst ? "Or leave it as is" : "Leave it as is").font(.gabarito(22, .black))
                    Text("Straight to sizes").font(.gabarito(17)).foregroundStyle(Look.quiet)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 18, weight: .black))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// With kids in the photo, only the looks made for that.
    private var shownLooks: [LookMenu.Look] {
        (studio.offer?.looks ?? []).filter { hasKids != true || $0.kids == true }
    }

    @ViewBuilder private var looks: some View {
        HStack(alignment: .firstTextBaseline) {
            if looksFirst { Text("Tap one and we make it.").font(.gabarito(17)).foregroundStyle(Look.quiet) } else { Text("Or pick a look").headline(26) }
            Spacer()
            Tries()
        }
        .padding(.top, looksFirst ? 14 : 26)
        .padding(.bottom, 12)
        if hasKids == true {
            Text("These are the ones for photos with kids.").font(.gabarito(17)).foregroundStyle(Look.quiet).padding(.bottom, 12)
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2), spacing: 18) {
            ForEach(shownLooks) { look in
                Button { choose(.ready(look)) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        LookPoster(look: look)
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
        if let own = studio.offer?.words, hasKids != true {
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

/// The sample of a look, whole. Without one: a plain tile with its name.
private struct LookPoster: View {
    let look: LookMenu.Look

    var body: some View {
        if let url = look.picture ?? LookMenu.sample(look.id) {
            Look.field.aspectRatio(0.75, contentMode: .fit)
                .overlay { AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.clear } }
        } else {
            Look.panel.aspectRatio(0.75, contentMode: .fit)
                .overlay {
                    Text(look.name).font(.gabarito(34, .black)).minimumScaleFactor(0.5).multilineTextAlignment(.center)
                        .foregroundStyle(Look.onPanel).padding(12)
                }
        }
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

/// A question before a photo goes anywhere, with the server's text under it.
private struct AskSheet: View {
    let title: String
    let text: String
    let no: String
    let yes: String
    let onNo: @MainActor () -> Void
    let onYes: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).headline(30)
            ScrollView { Text(text).font(.gabarito(18)).foregroundStyle(Look.quiet).frame(maxWidth: .infinity, alignment: .leading) }
                .scrollBounceBehavior(.basedOnSize)
            if let privacy = Links.privacy { Link("How we handle photos", destination: privacy).font(.gabarito(16, .bold)) }
            HStack(spacing: 8) {
                Button(no) { onNo() }.buttonStyle(BigButton(kind: .page))
                Button(yes) { onYes() }.buttonStyle(BigButton())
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
        "monster": ["Warning the city", "Hiding the snacks", "Stopping the trains"],
        "astronaut": ["Checking the zipper", "Counting down from ten", "Packing snacks for orbit"],
        "outlaw": ["Dusting off the hat", "Saddling up", "Waiting for high noon"],
        "anime": ["Lighting the sunset", "Adding wind to the hair", "Cueing the theme song"],
        "comic": ["Inking the outlines", "Counting the dots", "Ironing the cape again"],
        "fight": ["Lacing the gloves", "Plugging in the enemy", "Ringing the bell"],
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
