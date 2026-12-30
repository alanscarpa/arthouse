import SwiftUI

/// Their own wall, through the camera, at true size.
struct HangView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    @ObservedObject var hanging: Hanging
    /// They want this one: the screen under this shows the sizes.
    let chosen: @MainActor () -> Void
    @StateObject private var session = WallSession()
    @State private var shared: Shot?
    @State private var note: String?

    private struct Shot: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    var body: some View {
        ZStack {
            if WallSession.works {
                WallView(hanging: hanging, session: session).ignoresSafeArea()
            } else {
                Stage(room: gallery.room, prints: hanging.subjects.map { OnWall($0, size: hanging.product.size) }, product: hanging.product, lower: -60).ignoresSafeArea()
            }
            VStack(spacing: 12) {
                top
                if WallSession.works, !session.hung { help }
                if let note { say(note) }
                Spacer()
                if session.hung || !WallSession.works { bottom }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .sheet(item: $shared) { ShareSheet(items: [$0.image]) }
        .onChange(of: session.hung) { _, hung in
            guard hung else { return }
            for art in hanging.subjects.compactMap({ $0.art }) { gallery.note(.hung, art) }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            Track.event(.cameraOpened, ["what": hanging.what])
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var top: some View {
        HStack(spacing: 8) {
            Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
            Spacer()
            if session.hung {
                Button { Task { await matchRoom() } } label: { Label("Match my room", systemImage: "eyedropper") }
                Button("Send a picture", systemImage: "square.and.arrow.up") { Task { await share() } }.labelStyle(.iconOnly)
                Button("Hang again", systemImage: "arrow.counterclockwise") { session.takeDown() }.labelStyle(.iconOnly)
            }
        }
        .buttonStyle(Pill())
    }

    @ViewBuilder private var help: some View {
        if let trouble = session.trouble {
            say(trouble)
            Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }.buttonStyle(Pill())
        } else {
            say(session.words)
            if let other = session.otherWay { Button(other) { session.takeOtherWay() }.buttonStyle(Pill(onPanel: false)) }
        }
    }

    private func say(_ words: String) -> some View {
        Text(words).font(.gabarito(20, .extraBold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Look.panel, in: .rect(cornerRadius: Look.corner))
            .foregroundStyle(Look.onPanel)
    }

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(WallSession.works ? "True size. Nice wall." : "This device can’t show your own wall.").font(.gabarito(20, .extraBold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(shop.choices(hanging), id: \.self) { product in
                        let on = product.kind == hanging.product.kind && product.size == hanging.product.size
                        Button {
                            hanging.product = product
                            if !on { Track.event(.sizePicked, hanging.trackFacts) }
                        } label: {
                            Text("\(product.kind.name) \(product.size.name)").font(.gabarito(16, .extraBold))
                                .padding(.horizontal, 14).frame(minHeight: 46)
                                .background(on ? Look.button : Look.tile, in: .rect(cornerRadius: Look.small))
                                .foregroundStyle(on ? Look.onButton : Look.onPanel)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            Button(shop.total(hanging).map { "Get it, \(Shop.money($0))" } ?? "Use this size") {
                Track.event(.getTapped, ["from": "camera", "what": hanging.what])
                chosen()
                dismiss()
            }
            .buttonStyle(BigButton())
        }
        .padding(16)
        .background(Look.panel, in: .rect(cornerRadius: 26))
        .foregroundStyle(Look.onPanel)
    }

    private func share() async {
        guard let image = await session.photo() else { return }
        Track.event(.shared)
        shared = Shot(image: image)
    }

    /// Uses what the camera sees as their room. It happens on the phone and stays there.
    private func matchRoom() async {
        guard let image = await session.emptyPhoto()?.cgImage else { return }
        gallery.useRoom(image)
        Track.event(.roomMatched)
        withAnimation { note = "Matched. Art for this room is in the shop." }
        try? await Task.sleep(for: .seconds(2.5))
        withAnimation { note = nil }
    }
}
