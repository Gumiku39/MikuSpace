# Miku Space 首版实施计划

**目标**　交付原生单首页应用及可重复执行的 IPA 构建流程。

**架构**　Core 保留可独立测试的业务规则和持久化，App 负责导航、共享界面与通知，Features 隔离各模块界面。

**技术栈**　Swift 6、SwiftUI、Foundation、UserNotifications、Xcode。

- 在 `Core` 定义记录、查询、金额与版本化备份。通过 `swift test` 验证日期边界、金额、分类及恢复行为。
- 在 `App` 实现纯黑单首页、提醒协调、应用级状态和备份入口。
- 在 `Features` 分别实现待办编辑、倒计时关联、消费明细和分类管理，使用同一套表单与金钱输入规则。
- 在 `MikuSpace.xcodeproj` 配置 iPhone／iPad 真机与模拟器目标。使用 GitHub Actions 执行测试、构建和 IPA 结构检查，记录验证结果。
