import SwiftUI

@main
struct ArthouseApp: App {
    @StateObject private var gallery: Gallery
    @StateObject private var shop = Shop()
    @StateObject private var looks = LookStudio()
    @Environment(\.scenePhase) private var phase

    init() {
        Backend.configure()
        Track.start()
        PhoneLog.start()
        _gallery = StateObject(wrappedValue: Gallery())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(gallery)
                .environmentObject(shop)
                .environmentObject(looks)
                .tint(Look.ink)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .task {
                    async let art: Void = gallery.load()
                    async let prices: Void = shop.open()
                    async let menu: Void = looks.load()
                    _ = await (art, prices, menu)
                }
                #if DEBUG
                .task { DebugBadge.show() }
                #endif
                .onChange(of: phase) { _, now in
                    if now == .active {
                        gallery.refreshDay()
                        Task { await looks.load() } // it may have been switched on since, and tries change
                    }
                    if now == .background { Task { await gallery.tellServer() } }
                }
        }
    }
}
