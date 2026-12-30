import SwiftUI

/// Something to show on a drawn wall: a piece of art, or a picture that is ready to hang.
struct OnWall: Identifiable {
    enum Picture {
        case art(ArtPiece)
        case ready(CGImage)
    }

    let id: String
    let picture: Picture
    let landscape: Bool
    let name: String

    init(_ piece: ArtPiece) {
        id = piece.id
        picture = .art(piece)
        landscape = piece.landscape
        name = piece.title
    }

    init(_ subject: Subject, size: PrintSize) {
        id = subject.id.uuidString
        if let art = subject.art { picture = .art(art) } else { picture = .ready(subject.image(for: size)) }
        landscape = subject.landscape
        name = subject.name
    }
}

/// A wall in a room with art on it, true to scale. No camera needed.
struct Stage: View {
    let room: Room
    let prints: [OnWall]
    var product = Product()
    /// How far below the middle the art hangs, in points of a 390 point wide phone.
    var lower: CGFloat = 0
    var drag: CGSize = .zero
    /// Tapped a picture, by its place in the row. Without it, taps go to whatever the wall is in.
    var tap: (@MainActor (Int) -> Void)?

    var body: some View {
        GeometryReader { space in
            let k = Double(space.size.width) / Room.drawnWidth
            let middle = CGFloat(Double(space.size.height) / 2 + Double(lower) * k)
            ZStack(alignment: .topLeading) {
                wall(space.size, k, middle)
                row(k)
                    .rotationEffect(.degrees(Double(drag.width) / 18))
                    .offset(drag)
                    .position(x: space.size.width / 2, y: middle)
            }
        }
        .clipped()
    }

    @ViewBuilder private func wall(_ size: CGSize, _ k: Double, _ middle: CGFloat) -> some View {
        if room.kind == .own, let photo = RoomPicture.image {
            Image(uiImage: photo).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
        } else {
            let drawn = room.kind == .own ? Room.dorm : room
            Image(uiImage: Pictures.ready("room-\(drawn.kind.rawValue).jpg") ?? UIImage())
                .resizable()
                .frame(width: size.width, height: CGFloat(Room.drawnHeight * k))
                .offset(y: middle - CGFloat(Room.artAt * k))
                .accessibilityHidden(true)
        }
    }

    private func row(_ k: Double) -> some View {
        let inch = CGFloat(Room.pointsPerInch * k)
        let small = CGFloat(k)
        let isFramed = product.kind == .framed
        let edge: CGFloat = isFramed ? 0.875 * inch : 0
        return HStack(spacing: 2 * inch) {
            ForEach(Array(prints.enumerated()), id: \.element.id) { at, print in
                let inches = product.size.inches(landscape: print.landscape)
                let hung = PrintLook(print: print)
                    .frame(width: CGFloat(inches.width) * inch, height: CGFloat(inches.height) * inch)
                    .padding(edge)
                    .background(isFramed ? Color(uiColor: product.frame.color) : Color.clear)
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.32), radius: 2 * small, y: 2 * small)
                    .shadow(color: .black.opacity(0.22), radius: 10 * small, y: 11 * small)
                if let tap {
                    hung.contentShape(.rect).onTapGesture { tap(at) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(print.name)
                        .accessibilityHint("Opens the whole picture")
                        .accessibilityAddTraits([.isButton, .isImage])
                        .accessibilityAction { tap(at) }
                } else {
                    hung
                }
            }
        }
        .fixedSize()
    }
}

/// The front of one print, cut to its size.
struct PrintLook: View {
    let print: OnWall

    var body: some View {
        switch print.picture {
        case .art(let piece): Color.clear.overlay { ArtImage(piece: piece, full: true, fill: true) }.clipped()
        case .ready(let image): Image(decorative: image, scale: 1).resizable()
        }
    }
}

/// Pick the wall behind the art.
struct RoomSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gallery: Gallery
    @State private var picking = false
    @State private var trouble: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Whose wall?").headline(30).padding(.bottom, 8)
            ForEach(Room.ours, id: \.kind) { room in
                line(room.name, "Drawn to scale", on: gallery.room.kind == room.kind) {
                    Image(uiImage: Pictures.ready("room-\(room.kind.rawValue).jpg") ?? UIImage()).resizable().scaledToFill()
                } tap: {
                    gallery.use(room)
                    dismiss()
                }
            }
            line("Your room", "A photo of it. We match its colors", on: gallery.room.kind == .own) {
                Look.panel.overlay { Image(systemName: "camera.fill").foregroundStyle(Look.onPanel) }
            } tap: { picking = true }
            if let trouble { Text(trouble).font(.gabarito(16)).foregroundStyle(Look.quiet) }
            Spacer(minLength: 0)
        }
        .padding(Look.side)
        .padding(.top, 10)
        .foregroundStyle(Look.ink)
        .background(Look.page)
        .presentationDetents([.height(430)])
        .presentationCornerRadius(26)
        .photoPicker(isOn: $picking) { result in
            switch result {
            case .success(let picture):
                gallery.useRoom(picture.shown)
                PhoneLog.step("room matched")
                dismiss()
            case .failure(let error): trouble = error.localizedDescription
            }
        }
    }

    private func line(_ name: String, _ about: String, on: Bool, @ViewBuilder picture: () -> some View, tap: @escaping @MainActor () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 14) {
                picture().frame(width: 52, height: 52).clipShape(.rect(cornerRadius: Look.small))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.gabarito(19, .extraBold))
                    Text(about).font(.gabarito(15)).foregroundStyle(Look.quiet)
                }
                Spacer()
                if on { Image(systemName: "checkmark").font(.headline) }
            }
            .frame(minHeight: 64)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
