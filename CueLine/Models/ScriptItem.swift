import Foundation
import SwiftData

/// 稿件（F-01 稿件管理：本地持久化）
///
/// 字段约定（docs/地基-AI与上架.md §4.3）：不要用 `@Attribute(.unique)`（与 CloudKit 不兼容），
/// 新增字段一律带默认值（零迁移成本，为以后云同步留好 revision / isArchived）。
@Model
final class ScriptItem {
    var id: UUID
    var title: String
    var content: String
    var createdAt: Date
    var updatedAt: Date
    /// 修订号（以后云同步冲突判定用；初始 1）
    var revision: Int = 1
    /// 软删除 / 回收站标记（默认 false）
    var isArchived: Bool = false

    init(title: String, content: String) {
        self.id = UUID()
        self.title = title.isEmpty ? "未命名稿件" : title
        self.content = content
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

/// SwiftData 版本化 schema 壳子（V1）。
/// 现在只有一版；以后加字段 / 改结构时新增 ScriptSchemaV2 并在 ScriptMigrationPlan.stages 里补迁移阶段。
enum ScriptSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [ScriptItem.self] }
}

/// 迁移计划壳子：当前只有 V1，尚无迁移阶段（stages 为空）。
enum ScriptMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [ScriptSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
