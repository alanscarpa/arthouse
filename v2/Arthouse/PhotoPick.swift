import PhotosUI
import SwiftUI

/// The system's photo picker. The app sees only the photo they pick, so it needs no permission.
private struct PhotoPick: ViewModifier {
    @Binding var isOn: Bool
    let done: @MainActor (Result<Picture, Error>) -> Void
    @State private var item: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $isOn, selection: $item, matching: .images)
            .onChange(of: item) { _, picked in
                guard let picked else { return }
                item = nil
                Task {
                    do {
                        guard let data = try await picked.loadTransferable(type: Data.self) else { throw Picture.Failure.unreadable }
                        let picture = try await Task.detached(priority: .userInitiated) { try Picture(data) }.value
                        PhoneLog.step("photo picked", ["pixels": "\(picture.width)x\(picture.height)"])
                        try? await Task.sleep(for: .seconds(0.3)) // the picker has to be gone before the next screen can come
                        done(.success(picture))
                    } catch {
                        PhoneLog.fail("photo not opened", error)
                        done(.failure(error))
                    }
                }
            }
    }
}

extension View {
    func photoPicker(isOn: Binding<Bool>, done: @escaping @MainActor (Result<Picture, Error>) -> Void) -> some View {
        modifier(PhotoPick(isOn: isOn, done: done))
    }
}
