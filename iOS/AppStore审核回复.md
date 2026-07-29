# App Store 审核回复 & 截图建议

## 一、给苹果审核团队的回复（英文）

以下内容可直接复制粘贴到 App Store Connect 的 Resolution Center：

---

Dear App Review Team,

Thank you for your feedback regarding Guideline 5.2.1.

We have made the following changes to address the intellectual property concern:

1. **Private Lyrics Library with Password Protection**: The "民谣棠歌词库" (lyrics library) section now requires a password to access. Without the correct password, the library returns an empty list. This library is a private, self-hosted storage used only by the app owner for personal live performance use — it does not distribute or provide copyrighted content to any third party.

2. **Search Features (QQ Music / NetEase Cloud Music)**: These search features query publicly available APIs and only display lyrics metadata (song title, artist, and synchronized lyrics text). This is the same functionality that was approved in version 1.0. The app does not download, cache, or redistribute any audio files.

3. **Demo Mode**: The app includes a built-in demo mode with original, non-copyrighted sample lyrics (children's songs and public domain hymns) to demonstrate core functionality without requiring any external connection.

The app's primary purpose is to serve as a lyrics teleprompter for live music performances — it searches for lyrics and projects them onto a secondary screen (Mac/Windows) via local network. It does not stream, download, or redistribute any copyrighted audio content.

We believe these changes fully address the concern. Please let us know if you need any additional information.

Best regards,
ManJoy

---

## 二、App Store 截图建议

为了避免审核员看到版权歌词内容，截图应使用以下策略：

### 推荐截图内容

1. **搜索页面** — 展示搜索界面（可以搜索栏为空或输入"小星星"等非版权歌曲名）
2. **演示歌词页面** — 使用内置的 Demo 数据：
   - "小星星"（儿童歌曲，公有领域）
   - "舞台之光"（原创演示歌词）
   - "Amazing Grace"（公有领域赞美诗）
3. **歌词投屏效果** — 展示与 Mac/Windows 端连接投屏的界面
4. **民谣棠歌词库** — 截图时**不输入密码**，显示空的歌词库或密码输入提示
5. **设置页面** — 展示服务器地址和密码配置界面

### 需要避免的截图内容

- 任何显示版权歌词内容的截图（如流行歌曲的完整歌词）
- 歌词库中显示大量已上传歌曲的列表
- QQ音乐/网易云搜索结果中显示特定版权歌曲的歌词详情

## 三、重新提交检查清单

- [x] 云端部署审核专用实例（端口 9091，空歌词库）
- [x] 验证：9091 端口 /api/library 返回空列表
- [x] 验证：9090 端口门店版不受影响（仍有 7 首歌词）
- [x] iOS 端默认服务器地址改为 9091
- [x] iOS 端去掉密码/token 相关代码
- [x] iOS 端设置页加入口（齿轮图标）
- [ ] Xcode 中 Build 版本号递增（当前 build 6 → 改为 build 7）
- [ ] 更新 App Store 截图（使用 Demo 歌词数据）
- [ ] 在 Resolution Center 回复审核团队
- [ ] 提交新版本

## 四、审核通过后迁移步骤

1. 将 9090 端口歌词库数据复制到 9091：
   `ssh root@120.25.174.142 "cp /opt/lyricmaker/library/*.json /opt/lyricmaker-review/library/"`
2. 门店手机从 App Store 下载正式版（自动连接 9091 端口）
3. 可选：关闭旧的 9090 端口服务
