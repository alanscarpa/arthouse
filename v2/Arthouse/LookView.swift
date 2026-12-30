import SwiftUI

/// The Loud colors these screens need, from the design page in the brain. They move into Theme.swift
/// when the rest of the app gets them.
private enum Loud {
    static let yellow = Color(red: 1, green: 0.847, blue: 0.290)
    static let ink = Color(red: 0.090, green: 0.075, blue: 0.059)
    static let onYellow = Color(red: 0.329, green: 0.278, blue: 0.110)
    static let field = Color(red: 0.953, green: 0.937, blue: 0.902)
    static let orange = Color(red: 1, green: 0.310, blue: 0.180)
    static let side: CGFloat = 18
    static func font(_ size: CGFloat, _ weight: Font.Weight = .heavy) -> Font { .custom("Gabarito", size: size, relativeTo: .body).weight(weight) }
}

private struct LoudButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Loud.font(20, .bold))
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(Loud.ink.opacity(enabled ? 1 : 0.35), in: .rect(cornerRadius: 18))
            .foregroundStyle(Loud.yellow)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

// MARK: - The cards at the top of home

/// A dog before, a dog after. Swipes to a cat and to friends. What it shows comes from the server.
struct LookCards: View {
    let cards: [LookMenu.Card]
    let pick: (LookMenu.Card) -> Void
    @State private var at = 0

    var body: some View {
        if !cards.isEmpty {
            TabView(selection: $at) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { n, card in
                    Button { pick(card) } label: { LookCard(card: card, isShowing: n == at) }
                        .buttonStyle(.plain)
                        .padding(.horizontal, Loud.side)
                        .tag(n)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: cards.count > 1 ? .always : .never))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .frame(height: 430)
        }
    }
}

private struct LookCard: View {
    let card: LookMenu.Card
    let isShowing: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var share = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BeforeAfter(before: card.before, after: card.after, share: share)
                .frame(height: 280)
                .clipped()
            HStack {
                Text(card.headline).font(Loud.font(24)).foregroundStyle(Loud.ink).lineLimit(2).minimumScaleFactor(0.8)
                Spacer()
                Text(card.button)
                    .font(Loud.font(16, .bold))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 46)
                    .background(Loud.ink, in: .rect(cornerRadius: 14))
                    .foregroundStyle(Loud.yellow)
            }
            .padding(16)
            .frame(maxHeight: .infinity)
        }
        .background(Loud.yellow)
        .clipShape(.rect(cornerRadius: 26))
        .padding(.bottom, 44) // room for the dots
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(card.headline). \(card.button)")
        .accessibilityAddTraits(.isButton)
        .onChange(of: isShowing, initial: true) { _, showing in
            guard showing else { return share = still ? 0.5 : 1 }
            if still { share = 0.5 } else { withAnimation(.easeInOut(duration: 1.1).delay(0.5)) { share = 0.38 } }
        }
    }
}

/// The photo on the left, what became of it on the right. `share` is how much of the width the photo has.
private struct BeforeAfter: View {
    let before: URL
    let after: URL
    let share: Double

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                sample(after, space.size)
                sample(before, space.size).mask(alignment: .leading) { Rectangle().frame(width: space.size.width * share) }
                Rectangle().fill(.white).frame(width: 4).offset(x: space.size.width * share - 2)
            }
        }
    }

    private func sample(_ url: URL, _ size: CGSize) -> some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Loud.field }
            .frame(width: size.width, height: size.height)
            .clipped()
    }
}

// MARK: - Picking a look

/// Someone's photo on top, the looks under it. One tap makes it, and it lands on their wall.
struct LookView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var studio: LookStudio
    let photo: Picture
    /// The look on the card they came from, if any.
    var suggested: String?

    @State private var choice: LookChoice?
    @State private var words = ""
    @State private var asking = false
    @State private var making: LookChoice?
    @State private var made: LookStudio.Made?
    @State private var hanging: Opener.Opened?
    @State private var trouble: String?
    @State private var job: Task<Void, Never>?
    @FocusState private var typing: Bool

    static let mostWords = 160 // MOST_WORDS in functions/look-menu.js

    var body: some View {
        NavigationStack {
            Group {
                if let making { MakingView(photo: photo, name: making.name) } else { picker }
            }
            .background(Color.white)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", systemImage: "xmark") { job?.cancel(); dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if making == nil, let left = studio.left { Text(left == 1 ? "1 try left" : "\(left) tries left").font(Loud.font(16, .bold)).foregroundStyle(Loud.ink) }
                }
            }
        }
        .preferredColorScheme(.light)
        .onAppear {
            if choice == nil, let look = studio.menu?.looks.first(where: { $0.id == suggested }) { choice = .ready(look) }
        }
        .sheet(isPresented: $asking) {
            if let agree = studio.menu?.agree {
                AgreeSheet(agree: agree) { asking = false; studio.agree(); start() }
            }
        }
        .fullScreenCover(item: $hanging) { HangView(hanging: $0.hanging) }
        .alert(trouble ?? "", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } })) {}
    }

    private var picker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                top
                if studio.left == 0 { outOfTries } else { looks; ownWords }
            }
            .padding(.horizontal, Loud.side)
            .padding(.bottom, 110)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { if studio.left != 0 { go } }
    }

    @ViewBuilder private var top: some View {
        if let made {
            Image(decorative: made.picture.shown, scale: 1).resizable().scaledToFit().frame(maxHeight: 380).frame(maxWidth: .infinity)
            Button("Hang it") { hang(made) }.buttonStyle(LoudButton())
            HStack {
                ShareLink(item: Image(decorative: made.picture.shown, scale: 1), preview: SharePreview("My \(made.choice.name.lowercased())")) { Label("Send it to the group chat", systemImage: "square.and.arrow.up") }
                Spacer()
                Menu("More", systemImage: "ellipsis") {
                    Button("It doesn’t look like them") { report(made, "not-me") }
                    Button("Something’s wrong with it") { report(made, "wrong") }
                    Button("It’s offensive") { report(made, "offensive") }
                    Button("Throw it away", role: .destructive) { self.made = nil; Task { await studio.delete(made) } }
                }
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
            }
            .font(Loud.font(16, .semibold))
            .foregroundStyle(Loud.ink)
            Text("Not feeling it? Try another.").font(Loud.font(26))
        } else {
            Image(decorative: photo.shown, scale: 1).resizable().scaledToFit().frame(maxHeight: 260).frame(maxWidth: .infinity)
            Text("Make it weird.").font(Loud.font(34))
        }
    }

    private var looks: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            ForEach(studio.menu?.looks ?? []) { look in
                let on = choice == .ready(look)
                Button { choice = .ready(look); typing = false } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Loud.field
                            .aspectRatio(3 / 4, contentMode: .fit)
                            .overlay { AsyncImage(url: look.picture) { $0.resizable().scaledToFill() } placeholder: { Loud.field } }
                            .clipped()
                            .overlay { if on { Rectangle().strokeBorder(Loud.orange, lineWidth: 5) } }
                        Text(look.name).font(Loud.font(20, .bold))
                        Text(look.line).font(Loud.font(15, .medium)).foregroundStyle(Loud.ink.opacity(0.7))
                    }
                    .foregroundStyle(Loud.ink)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(look.name). \(look.line)")
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    @ViewBuilder private var ownWords: some View {
        if let own = studio.menu?.words {
            VStack(alignment: .leading, spacing: 8) {
                Text("Or describe your own").font(Loud.font(26))
                TextField(own.hint, text: $words, axis: .vertical)
                    .lineLimit(2...4)
                    .font(Loud.font(17, .medium))
                    .padding(14)
                    .background(Loud.field, in: .rect(cornerRadius: 14))
                    .focused($typing)
                    .onChange(of: words) { _, now in
                        // One line, and never longer than the server takes.
                        let short = String(now.replacingOccurrences(of: "\n", with: " ").prefix(Self.mostWords))
                        if short != now { words = short }
                        let text = short.trimmingCharacters(in: .whitespaces)
                        if !text.isEmpty { choice = .words(text) } else if case .words = choice { choice = nil }
                    }
            }
            .padding(.top, 8)
        }
    }

    private var go: some View {
        Button(choice.map { "Make it: \($0.name)" } ?? "Pick a look") {
            typing = false
            if studio.hasAgreed { start() } else { asking = true }
        }
        .buttonStyle(LoudButton())
        .disabled(choice == nil)
        .padding(.horizontal, Loud.side)
        .padding(.vertical, 12)
        .background(.white)
    }

    private var outOfTries: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("That’s your free tries.").font(Loud.font(26))
            Text("Order any print and you get \(studio.menu?.perOrder ?? 10) more, on us. Hanging your own photo as it is stays free.")
                .font(Loud.font(17, .medium)).foregroundStyle(Loud.onYellow)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Loud.yellow, in: .rect(cornerRadius: 18))
    }

    // MARK: Doing

    private func start() {
        guard let choice, making == nil else { return }
        making = choice
        job = Task {
            defer { making = nil }
            do {
                let new = try await Trace.tap("photo look") { try await studio.make(photo, choice) }
                guard !Task.isCancelled else { return }
                made = new
                hang(new)
            } catch is CancellationError {
            } catch {
                PhoneLog.step("no photo look", ["error": LogText.reason(error)])
                trouble = (error as? LocalizedError)?.errorDescription ?? "That didn’t work. Try again in a minute."
            }
        }
    }

    /// Straight onto their wall, with sizes and prices.
    private func hang(_ made: LookStudio.Made) {
        hanging = Opener.Opened(hanging: Hanging(Subject(source: .photo(made.picture))))
    }

    private func report(_ made: LookStudio.Made, _ why: String) {
        self.made = nil
        trouble = "Thanks. A person will look at it."
        Task { await studio.report(made, why: why) }
    }
}

/// Asked once, before the first photo goes anywhere, and again when the text changes.
private struct AgreeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let agree: LookMenu.Agree
    let yes: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Your photo goes to \(agree.company).").font(Loud.font(28))
            Text(agree.text).font(Loud.font(17, .medium)).foregroundStyle(Loud.ink.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            if let privacy = Links.privacy { Link("How we handle photos", destination: privacy).font(Loud.font(16, .bold)) }
            Spacer(minLength: 0)
            Button("OK, send it", action: yes).buttonStyle(LoudButton())
            Button("Not now") { dismiss() }.font(Loud.font(17, .bold)).frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(Loud.ink)
        }
        .padding(24)
        .background(Color.white)
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(26)
    }
}

private struct MakingView: View {
    let photo: Picture
    let name: String
    @Environment(\.accessibilityReduceMotion) private var still
    private let lines = ["Mixing the paint", "Finding the good side", "Arguing about the background", "Stepping back, squinting", "One more brush stroke", "Letting it dry"]

    var body: some View {
        VStack(spacing: 22) {
            Image(decorative: photo.shown, scale: 1).resizable().scaledToFit().frame(maxHeight: 420)
            Text(name).font(Loud.font(34))
            TimelineView(.periodic(from: .now, by: 4)) { time in
                let line = lines[Int(time.date.timeIntervalSinceReferenceDate / 4) % lines.count]
                Text(line).font(Loud.font(17, .medium)).foregroundStyle(Loud.ink.opacity(0.7)).contentTransition(still ? .identity : .opacity)
            }
            ProgressView().tint(Loud.orange)
            Text("About half a minute. You can stay in the app or come back.").font(Loud.font(14, .medium)).foregroundStyle(Loud.ink.opacity(0.7)).multilineTextAlignment(.center)
        }
        .foregroundStyle(Loud.ink)
        .padding(Loud.side)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
