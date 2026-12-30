import PhotosUI
import SwiftUI

/// The wall. Free and without limits: any picture, any size, any frame.
struct HangView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    @ObservedObject var hanging: Hanging
    @StateObject private var session = WallSession()
    @State private var basket = false
    @State private var picked: PhotosPickerItem?
    @State private var shared: Shot?
    @State private var trouble: String?
    /// The room's colors, once a photo of the wall was taken for "match my room".
    @State private var matches: [ArtPiece] = []

    private struct Shot: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if WallSession.works {
                    WallView(hanging: hanging, session: session).ignoresSafeArea(edges: .top)
                    help
                } else {
                    FlatWall(hanging: hanging)
                }
            }
            controls
        }
        .overlay(alignment: .topLeading) { top }
        .sheet(isPresented: $basket) { BasketView() }
        .sheet(item: $shared) { ShareSheet(items: [$0.image]) }
        .alert(trouble ?? "", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } })) {}
        .onChange(of: session.hung) { _, hung in
            guard hung else { return }
            for art in hanging.subjects.compactMap(\.art) { gallery.note(.hung, art) }
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task { await add { try await Opener.subject(item) } }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var top: some View {
        HStack {
            Button("Close", systemImage: "xmark") { dismiss() }
            Spacer()
            if session.hung {
                Button("Hang again", systemImage: "arrow.counterclockwise") { session.takeDown() }
                Button("Send a picture", systemImage: "square.and.arrow.up") { Task { await share() } }
            }
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .padding()
    }

    @ViewBuilder private var help: some View {
        if let trouble = session.trouble {
            note(trouble)
        } else if !session.hung {
            VStack(spacing: 8) {
                note(session.words)
                if let other = session.otherWay { Button(other) { session.takeOtherWay() }.buttonStyle(.bordered) }
            }
        }
    }

    private func note(_ words: String) -> some View {
        Text(words)
            .multilineTextAlignment(.center)
            .padding()
            .background(.regularMaterial, in: .rect(cornerRadius: Look.corner))
            .padding(.horizontal)
            .padding(.top, 70)
    }

    // MARK: Choosing

    private var controls: some View {
        VStack(spacing: Look.gap) {
            Picker("Print", selection: $hanging.product.kind) {
                ForEach(PrintKind.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(PrintSize.all) { size in
                        let fits = hanging.sizes.contains(size)
                        Button(size.name) { hanging.product.size = size }
                            .buttonStyle(.bordered)
                            .tint(hanging.product.size == size ? Look.accent : .secondary)
                            .disabled(!fits)
                            .accessibilityHint(fits ? "" : "This picture is too small for that size")
                    }
                }
            }
            if hanging.product.kind == .framed {
                Picker("Frame", selection: $hanging.product.frame) {
                    ForEach(FrameStyle.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            more
            buy
        }
        .padding()
        .background(Look.page)
    }

    /// Up to six side by side, for a set of three over the bed.
    private var more: some View {
        HStack {
            if hanging.subjects.count < Hanging.most {
                PhotosPicker(selection: $picked, matching: .images) { Label("Add a photo", systemImage: "plus") }
                if !suggestions.isEmpty {
                    Menu("Add art", systemImage: "plus") {
                        ForEach(suggestions) { piece in
                            Button(piece.title) { Task { await add { try await Opener.subject(piece) } } }
                        }
                    }
                }
            }
            Spacer()
            if session.hung, !gallery.art.isEmpty {
                Button("Match my room", systemImage: "eyedropper") { Task { await matchRoom() } }
            }
            if hanging.subjects.count > 1, let last = hanging.subjects.last {
                Button("Remove last", systemImage: "minus") { hanging.remove(last) }
            }
        }
        .font(.subheadline)
    }

    /// What goes with it: the room's colors if we have them, else pieces like this one.
    private var suggestions: [ArtPiece] {
        if !matches.isEmpty { return matches }
        if let art = hanging.subjects.last?.art { return Array(gallery.like(art).prefix(8)) }
        return Array(gallery.forYou.prefix(8))
    }

    @ViewBuilder private var buy: some View {
        if hanging.sizes.isEmpty {
            Text("This picture is too small to print well. It still hangs here for free.").font(.footnote).foregroundStyle(.secondary)
        } else if hanging.quality(at: hanging.product.size) == .soft {
            Text("At this size it will look a little soft up close. One size down is sharper.").font(.footnote).foregroundStyle(.secondary)
        }
        // No price: not sold like this, buying is off, or no connection. Hanging works all the same.
        if let total = shop.total(hanging.subjects.map { _ in hanging.product }), hanging.sizes.contains(hanging.product.size) {
            Button("Add to basket, \(Shop.money(total))") {
                if shop.add(hanging) { basket = true } else { trouble = "One order holds up to \(Hanging.most) prints. Order what’s in the basket first." }
            }
            .buttonStyle(BigButton())
            Text("Shipping in the US is included.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: Doing

    private func add(_ make: () async throws -> Subject) async {
        do {
            hanging.add(try await make())
        } catch {
            PhoneLog.fail("picture not added", error)
            trouble = (error as? LocalizedError)?.errorDescription ?? "That didn’t open. Try again."
        }
    }

    private func share() async {
        guard let image = await session.photo() else { return }
        Track.event(.shared)
        shared = Shot(image: image)
    }

    /// Reads the main colors of what the camera sees. It happens on the phone and the photo isn't kept.
    private func matchRoom() async {
        guard let image = await session.photo()?.cgImage else { return }
        let room = await Task.detached { RoomColors.main(in: image) }.value
        matches = Array(gallery.match(room: room).prefix(8))
        PhoneLog.step("room matched", ["colors": room.count])
    }
}

/// For devices that can't do AR: a plain wall drawn on screen, ten feet wide.
struct FlatWall: View {
    @ObservedObject var hanging: Hanging

    var body: some View {
        GeometryReader { space in
            let perMeter = Double(space.size.width) / (120 * Measure.metersPerInch)
            ZStack {
                Color(white: 0.9)
                ForEach(hanging.places) { place in
                    let subject = place.subject
                    let inches = hanging.product.size.inches(landscape: subject.landscape)
                    let edge = hanging.product.kind == .framed ? FrameStyle.width * perMeter : 0
                    Image(decorative: subject.image(for: hanging.product.size), scale: 1)
                        .resizable()
                        .frame(width: inches.width * Measure.metersPerInch * perMeter, height: inches.height * Measure.metersPerInch * perMeter)
                        .padding(edge)
                        .background(Color(uiColor: hanging.product.frame.color))
                        .shadow(radius: 3, y: 2)
                        .offset(x: place.x * perMeter)
                }
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
