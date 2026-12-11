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
                    // gguf 当模型导入，其它文件丢进沙箱当附件
                    if url.pathExtension.lowercased() == "gguf" {
                        store.importModels([url])
                    } else {
                        store.attachFiles([url])
                    }
                }
        }
    }
}
