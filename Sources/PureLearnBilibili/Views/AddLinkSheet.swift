import SwiftData
import SwiftUI

struct AddLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var urlText: String = ""

    let onAdded: (LearningItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("添加学习链接")
                .font(.headline)

            TextField("粘贴 B站视频链接（包含 BV 号）", text: $urlText)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("添加") {
                    add()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(BilibiliURL.parse(urlText) == nil)
            }
        }
        .padding(16)
        .frame(width: 520)
    }

    private func add() {
        guard let parsed = BilibiliURL.parse(urlText) else { return }

        // 去重：同 (bvid,page) 不重复插入
        // 中文说明：SwiftData 里做“唯一约束”不如 SQLite 直观，所以这里用查询兜底。
        let bvid = parsed.bvid
        let page = parsed.page

        let fetch = FetchDescriptor<LearningItem>(
            predicate: #Predicate {
                $0.bvid == bvid && $0.page == page
            })

        if let existing = try? modelContext.fetch(fetch).first {
            Log.data.info("duplicate ignored: \(bvid, privacy: .public) p\(page)")
            onAdded(existing)
            dismiss()
            return
        }

        let item = LearningItem(
            bvid: parsed.bvid,
            page: parsed.page,
            url: parsed.canonicalURL.absoluteString,
            title: "\(parsed.bvid) · P\(parsed.page)"
        )

        modelContext.insert(item)
        do {
            try modelContext.save()
            Log.data.info("added item: \(item.url, privacy: .public)")
        } catch {
            Log.data.error("save failed: \(String(describing: error))")
        }

        onAdded(item)
        dismiss()
    }
}
