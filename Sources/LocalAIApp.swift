import SwiftUI

@main
struct LocalAIApp: App {
    @StateObject private var store = ChatStore()

    var body: some Scene {
        WindowGroup {
            ChatView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .onAppear { store.bootstrap() }
                .onOpenURL { url in
                    store.importModels([url])
                }
        }
    }
}
