# 民谣开放麦 OpenMic

晚场开放麦排麦管理 iOS App（服务员用）。独立 SwiftUI 工程，iOS 16+。

## 使用场景
晚场开放麦，客人按桌报名点歌。服务员按顺序录入「桌号 + 歌名」，App 形成一条上场队列；客人依次上台，唱完一首即标记「已唱」。

## 功能
- **排麦队列**：按录入顺序排队，序号一目了然。
- **快速录入**：「保存并继续」自动保留桌号、清空歌名，方便同桌连续点歌、多桌快速录入。
- **当前/下一位高亮**：队列顶部卡片显示「正在上场」和「下一位」，行内有「上场 / 下一位 / 已唱」标签。
- **标记已唱**：点行内圆圈或右滑「已唱」；唱完的歌划线置灰但保留位置。
- **撤销 / 编辑 / 删除**：误标可撤销，左滑编辑，右滑删除。
- **拖动排序**：左上「编辑」进入排序模式，临时插队随手拖。
- **按桌号查看**：第二个标签页按桌汇总，显示每桌「已唱 X/Y」。
- **统计**：待唱 / 已唱 / 总数 + 进度条。
- **本地持久化**：自动存到 App 沙盒，重启不丢当晚队列。「重置全场」一键清空。

## 工程结构
```
OpenMic/
├─ OpenMic.xcodeproj
└─ OpenMic/
   ├─ OpenMicApp.swift        App 入口
   ├─ RootView.swift          TabView 容器
   ├─ Models/OpenMicModels.swift   PerformanceEntry / TableGroup
   ├─ Store/OpenMicStore.swift     队列状态 + JSON 持久化
   └─ Views/
      ├─ QueueListView.swift   排麦队列主页
      ├─ AddEntryView.swift    录入 / 编辑
      └─ TableGroupView.swift  按桌号查看
```

## 打开方式
Xcode 打开 `OpenMic.xcodeproj`，选模拟器或真机直接运行。Bundle ID `com.manjoytony.openmic`，已套用开发团队 `JWH2T5V8TZ`（与现有 App 一致）。
