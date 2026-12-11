import SwiftUI
import UIKit

struct ConversationListView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss

    @State private var renaming: ConversationMeta?
    @State private var draftTitle = ""
    @State private var shareItem: ShareItem?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.conversations) { meta in
                        Button {
                            store.selectConversation(meta.id)
                            dismiss()
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(meta.title)
                                        .font(.system(size: 14.5, weight: meta.id == store.activeConversationID ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(meta.messageCount) 条 · \(timeText(meta.updatedAt))")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if meta.id == store.activeConversationID {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Palette.accent)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                store.deleteConversation(meta.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button {
                                draftTitle = meta.title
                                renaming = meta
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }
                            .tint(Palette.accent)
                        }
                    }
                } header: {
                    Text("全部对话")
                } footer: {
                    Text("长按助手回复 →「在新对话继续」，会把那段对话压成要点带到新对话里。")
                }

                Section("当前对话") {
                    Button {
                        if let url = store.exportMarkdown(store.activeConversationID) {
                            shareItem = ShareItem(url: url)
                        }
                    } label: {
                        Label("导出为 Markdown", systemImage: "square.and.arrow.up")
                    }
                    .disabled(store.messages.isEmpty)

                    Button("清空当前对话", role: .destructive) {
                        store.clearConversation()
                    }
                    .disabled(store.messages.isEmpty || store.isGenerating)
                }
            }
            .navigationTitle("对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        store.newConversation()
                        dismiss()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(store.isGenerating)
                }
            }
            .sheet(item: $shareItem) { item in
                ShareSheet(items: [item.url])
            }
            .alert("重命名", isPresented: Binding(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } })) {
                TextField("对话名称", text: $draftTitle)
                Button("取消", role: .cancel) { renaming = nil }
                Button("保存") {
                    if let target = renaming {
                        store.renameConversation(target.id, title: draftTitle)
                    }
                    renaming = nil
                }
            }
        }
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        if Calendar.current.isDateInToday(date) {
            formatter.dateFormat = "HH:mm"
        } else if Calendar.current.isDateInYesterday(date) {
            return "昨天"
        } else {
            formatter.dateFormat = "M月d日"
        }
        return formatter.string(from: date)
    }
}


struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
