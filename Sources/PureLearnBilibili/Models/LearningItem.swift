import Foundation
import SwiftData

@Model
final class LearningItem {
    // 中文说明：每个分P作为独立条目，所以唯一键可以理解为 (bvid, page)。
    // SwiftData 目前不强制唯一约束；我们在导入/新增时做去重。

    @Attribute(.unique) var id: UUID

    var bvid: String
    var page: Int

    var url: String

    var title: String

    // 合集/分组（仅用于合集导入，不做分类/搜索体系）
    var folder: LearningFolder?
    var sortIndex: Int?

    // 进度
    var lastPositionSeconds: Double
    var durationSeconds: Double
    var isCompleted: Bool

    var createdAt: Date
    var lastWatchedAt: Date?

    init(
        bvid: String,
        page: Int,
        url: String,
        title: String = ""
    ) {
        self.id = UUID()
        self.bvid = bvid
        self.page = page
        self.url = url
        self.title = title

        self.folder = nil
        self.sortIndex = nil

        self.lastPositionSeconds = 0
        self.durationSeconds = 0
        self.isCompleted = false

        self.createdAt = Date()
        self.lastWatchedAt = nil
    }

    var displayTitle: String {
        if title.isEmpty { return "\(bvid) · P\(page)" }
        return title
    }

    var progressPercent: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(1, max(0, lastPositionSeconds / durationSeconds))
    }
}
