import SwiftUI

@main
struct ArthouseApp: App {
    @StateObject private var gallery: Gallery
    @StateObject private var shop = Shop()
    @Environment(\.scenePhase) private var phase

    init() {
        Backend.configure()
        PhoneLog.start()
        _gallery = StateObject(wrappedValue: Gallery())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(gallery)
                .environmentObject(shop)
                .tint(Look.ink)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .task {
                    async let art: Void = gallery.load()
                    async let prices: Void = shop.open()
                    _ = await (art, prices)
                }
                #if DEBUG
                .task { DebugBadge.show() }
                #endif
                .onChange(of: phase) { _, now in
                    if now == .active { gallery.refreshDay() }
                    if now == .background { Task { await gallery.tellServer() } }
                }
        }
    }
}
