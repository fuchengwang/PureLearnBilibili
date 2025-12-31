import SwiftData
import SwiftUI

struct EditTitleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let item: LearningItem

    @State private var title: String

    init(item: LearningItem) {
        self.item = item
        _title = State(initialValue: item.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("修改标题")
                .font(.headline)

            TextField("标题（留空则显示 BV + P）", text: $title)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 520)
    }

    private func save() {
        item.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try modelContext.save()
            Log.data.info("title updated: \(item.bvid, privacy: .public) p\(item.page)")
        } catch {
            Log.data.error("title save failed: \(String(describing: error))")
        }
        dismiss()
    }
}
