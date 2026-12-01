# Miku Space

供 iPhone 和 iPad 自用的 SwiftUI 应用。最低系统版本为 iOS／iPadOS 18。

## 使用

- 在纯黑首页右上角点「＋」，添加待办、倒计时或账单。
- 点圆圈完成待办，长按事项可延期到明天。进入倒计时可添加关联待办。
- 点「分类明细」查看按月汇总的消费与流水，右上角菜单可以设置月预算、管理收入或支出分类。支付渠道单独保存。
- 在齿轮设置中调整首页模块、开启提醒或导出 JSON 备份。恢复时先核对备份内容；确认后替换本机数据，并保存一份替换前的恢复点。
- 两台设备分别在本地保存数据。手动导出、导入备份可迁移全部记录。恢复是整库替换。

## 安装

GitHub Actions 工作流 Build Miku Space 会先运行核心测试，再在 iPhone 和 iPad 模拟器运行界面测试。测试通过后构建 arm64 真机目标，产物名为 MikuSpace-unsigned。下载产物 ZIP，解压得到 MikuSpace.ipa。

在 Windows 打开 Sideloadly，连接自己的设备，拖入 IPA，选自己的 Apple 账号并开始签名安装。后续覆盖更新请使用同一账号、同一 Bundle ID；更新前可先导出备份。

## 开发

用 Xcode 16.4 或更高版本打开 MikuSpace.xcodeproj，选 MikuSpace scheme。模拟器可直接运行。Swift Package 在 Mac 上使用 swift test 单独运行核心测试。构建脚本可从仓库根目录运行：

```sh
swift test
bash Scripts/test-simulators.sh
bash Scripts/package-ipa.sh
```

| 目录 | 职责 |
| --- | --- |
| App | 首页、导航、共享样式、状态写入和系统通知 |
| Features | 待办、倒计时、消费、设置的页面与表单 |
| Core | 记录模型、日期和金额规则、快照读写及校验 |
| Tests / UITests | 核心测试和界面端到端测试 |
| Scripts | 选择模拟器、测试和导出真机 IPA |

独立增加功能时，在 Features 增加页面，在 Core 增加需要持久化的数据。给旧备份提供兼容默认值或增加迁移；写入经 SpaceStore 串行处理，磁盘编码和写入在独立 actor 执行。金额统一用整数分。自签证书和个人数据保留在自己的设备。
