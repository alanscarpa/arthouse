import PhotosUI
import SwiftUI

/// The front page: your own photo first, then the art, picked by genre, by search or by taste.
struct HomeView: View {
    enum Sheet: String, Identifiable {
        case basket, orders, settings
        var id: String { rawValue }
    }

    @EnvironmentObject private var gallery: Gallery
    @EnvironmentObject private var shop: Shop
    @StateObject private var opener = Opener()
    @State private var picked: PhotosPickerItem?
    @State private var text = ""
    @State private var genre: String?
    @State private var sheet: Sheet?

    private var browsing: Bool { text.isEmpty && genre == nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    PhotosPicker(selection: $picked, matching: .images) {
                        Label("Hang your own photo", systemImage: "photo.badge.plus")
                    }
                    .buttonStyle(BigButton())
                    .padding(.horizontal)

                    if !gallery.art.isEmpty { genres }

                    if browsing {
                        ForEach(gallery.browse) { row in Shelf(title: row.title, why: row.why, art: gallery.pieces(row), open: open) }
                    } else {
                        let found = gallery.find(text, genre: genre)
                        if found.isEmpty { ContentUnavailableView.search(text: text) }
                        ArtGrid(art: found, open: open)
                    }
                }
                .padding(.vertical)
            }
            .searchable(text: $text, prompt: "Abstract, funny, blue…")
            .onSubmit(of: .search) { Track.event(.searched) }
            .refreshable { await gallery.load() }
            .navigationTitle("Arthouse")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { sheet = .settings }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if shop.isOpen { Button("Orders", systemImage: "shippingbox") { sheet = .orders } }
                    if !shop.basket.isEmpty { Button("Basket, \(shop.basket.count)", systemImage: "basket.fill") { sheet = .basket } }
                }
            }
        }
        .overlay { if opener.busy { ProgressView().controlSize(.large).padding(24).background(.regularMaterial, in: .rect(cornerRadius: Look.corner)) } }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task { await opener.open(item) }
        }
        .fullScreenCover(item: $opener.hanging) { opened in
            HangView(hanging: opened.hanging)
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .basket: BasketView()
            case .orders: OrdersView()
            case .settings: SettingsView()
            }
        }
        .alert(opener.trouble ?? "", isPresented: Binding(get: { opener.trouble != nil }, set: { if !$0 { opener.trouble = nil } })) {}
    }

    private var genres: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                chip("All", on: genre == nil) { genre = nil }
                ForEach(gallery.genres, id: \.self) { name in chip(name.capitalized, on: genre == name) { genre = name } }
            }
            .padding(.horizontal)
        }
    }

    private func chip(_ name: String, on: Bool, tap: @escaping @MainActor () -> Void) -> some View {
        Button(name, action: tap)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(on ? Look.accent : .secondary)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func open(_ piece: ArtPiece) {
        gallery.note(.opened, piece)
        Track.event(.artOpened, ["genre": piece.genre])
        Task { await opener.open(piece) }
    }
}

/// Gets a photo or a piece of art ready to hang.
@MainActor
final class Opener: ObservableObject {
    struct Opened: Identifiable {
        let id = UUID()
        let hanging: Hanging
    }

    @Published var hanging: Opened?
    @Published var trouble: String?
    @Published private(set) var busy = false

    static func subject(_ item: PhotosPickerItem) async throws -> Subject {
        guard let data = try await item.loadTransferable(type: Data.self) else { throw Picture.Failure.unreadable }
        let picture = try await Task.detached(priority: .userInitiated) { try Picture(data) }.value
        Track.event(.photoPicked)
        PhoneLog.step("photo picked", ["pixels": "\(picture.width)x\(picture.height)"])
        return Subject(source: .photo(picture))
    }

    static func subject(_ piece: ArtPiece) async throws -> Subject {
        Subject(source: .art(piece, try await Gallery.image(piece)))
    }

    func open(_ item: PhotosPickerItem) async { await ready { try await Self.subject(item) } }
    func open(_ piece: ArtPiece) async { await ready { try await Self.subject(piece) } }

    private func ready(_ make: () async throws -> Subject) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            hanging = Opened(hanging: Hanging(try await make()))
        } catch {
            PhoneLog.fail("picture not opened", error)
            trouble = (error as? LocalizedError)?.errorDescription ?? "That didn’t open. Try again."
        }
    }
}

/// One row of art that scrolls sideways.
struct Shelf: View {
    let title: String
    let why: String?
    let art: [ArtPiece]
    let open: @MainActor (ArtPiece) -> Void

    var body: some View {
        if !art.isEmpty {
            VStack(alignment: .leading, spacing: Look.gap) {
                VStack(alignment: .leading) {
                    Text(title).font(.title2.bold())
                    if let why { Text(why).font(.subheadline).foregroundStyle(.secondary) }
                }
                .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Look.gap) {
                        ForEach(art) { piece in Thumb(piece: piece, open: open).frame(height: 180) }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}

struct ArtGrid: View {
    let art: [ArtPiece]
    let open: @MainActor (ArtPiece) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Look.gap)], spacing: Look.gap) {
            ForEach(art) { piece in Thumb(piece: piece, open: open) }
        }
        .padding(.horizontal)
    }
}

struct Thumb: View {
    @EnvironmentObject private var gallery: Gallery
    let piece: ArtPiece
    let open: @MainActor (ArtPiece) -> Void

    var body: some View {
        Button { open(piece) } label: {
            AsyncImage(url: piece.thumb) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Look.card.aspectRatio(CGFloat(piece.width) / CGFloat(max(piece.height, 1)), contentMode: .fit)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(piece.title)
        .contextMenu {
            Button(gallery.saved.contains(piece.id) ? "Remove from saved" : "Save", systemImage: "heart") { gallery.toggleSaved(piece) }
            Button("Not for me", systemImage: "hand.thumbsdown") { gallery.note(.notForMe, piece) }
        }
    }
}
