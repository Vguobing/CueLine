import Foundation
import SwiftData

/// 稿件（F-01 稿件管理：本地持久化）
@Model
final class ScriptItem {
    var id: UUID
    var title: String
    var content: String
    var createdAt: Date
    var updatedAt: Date

    init(title: String, content: String) {
        self.id = UUID()
        self.title = title.isEmpty ? "未命名稿件" : title
        self.content = content
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
