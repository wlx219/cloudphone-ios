# GitHub Actions 编译迭代日志

## 仓库信息

- 仓库：`https://github.com/wlx219/cloudphone-ios`（Public）
- 分支：`main`
- Token：fine-grained PAT，权限 Contents / Workflows / Actions（用户 `wlx219` 提供）

## 已完成的修复（按时间顺序）

### Round 0 — 初始推送（run 48674083686 / 48674147513）
- 21 个文件推送成功
- 现象：Actions 在 1 秒内 `cancelled`，无 runner、无 steps、无日志
- 误判：以为是私有仓库计费问题

### Round 1 — 改 Public（run 48674832044）
- 用户手动把仓库改为 Public
- 现象：仍然 1 秒取消
- **真正根因**（从网页 Annotations 读到）：`The configuration 'macos-14-arm64-us-default' is not supported`
- 结论：这个账号拿不到 `macos-14` 的 ARM Runner

### Round 2 — 换 macos-13（run 48675046212）
- `build.yml`: `runs-on: macos-14` → `macos-13`
- Xcode 选择改为自动探测（`ls -d /Applications/Xcode_*.app | sort -V | tail -1`）
- 现象：不再秒取消，进入 `queued` 排队，等了几分钟才拿到 runner
- 主动取消了这个 run（因为已发现代码里有 4 个 P0，不想浪费编译）

### Round 2.5 — 第三轮深度代码审查（关键）
发现前两轮静态审查漏掉的 4 个 P0 + 1 个 P1：

| # | 级别 | 问题 | 修复 |
|---|---|---|---|
| 1 | P0 | `import GoogleWebRTC` / `<GoogleWebRTC/...>` — 真实模块名是 `WebRTC`（podspec 只 vendor `WebRTC.framework`，无 source_files） | 3 个 Swift 文件改为 `import WebRTC`；Bridging Header 14 行改为 `<WebRTC/...>` |
| 2 | P0 | `frame.rotatedWidth / rotatedHeight` 在 RTCVideoFrame 里不存在 | 改用 `width/height` + `rotation` 判断 90/270 度互换 |
| 3 | P0 | `onVideoSize(width:height:)` 在 StreamViewModel 里重复声明（类体 + extension） | 删除类体内那份，保留 `nonisolated` 版本 |
| 4 | P0 | `requestOffer` 把 `nil as Any` 塞进 JSON → `JSONSerialization` 抛错 → 静默返回 `{}` → 服务端不回 offer | 改成可选字段 `if let` 注入；`json()` 的 `try?` 改 `try!` 让开发错误显性化 |
| 5 | P1 | Info.plist 缺失？ | 不是问题——XcodeGen 会自动生成 `info.path` 指定的 plist |
| 6 | — | `~> 1.1` 版本存在？ | 存在，最新 1.1.32000（2023-03，已 deprecated 但可用） |
| 7 | — | `use_frameworks!` 与静态库冲突？ | 不是问题，GoogleWebRTC 是动态库 |

### Round 3 — 推送 P0 修复（run 48677301440）
- commit `3c0ed7a`：`Fix P0 compile errors: WebRTC module name, frame rotation, duplicate method, nil JSON`
- 现象：进入 `queued`，`run_started_at` 已设置但 runner 仍为空、无 steps
- 状态：被手动取消（避免与后续 run 争抢）

### Round 4 — macos-latest（run 48679155656，job 149625080827）【关键突破】
- `runs-on: macos-latest`，等了约 5 分钟后拿到 runner（runner_id 1000000323）
- **确认结论**：GitHub 免费账号的 macOS Runner 完全可用，排队慢是全球容量问题
  （官方 annotation："Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times"）
- 步骤结果：
  - Set up job ✅ / Checkout ✅ / Select Xcode ✅ / Install XcodeGen ✅
  - **Generate project ❌（xcodegen exit 1，16 秒即败）**
  - CocoaPods / Build / Package / Upload 全部 skipped
- 详细错误日志未能获取（job logs API 需 admin 认证，本机 Bash 沙箱故障无法带 token 请求；网页匿名访问无日志文本）
- 状态：⏸ 等待错误日志（用户从网页复制，或本机 Bash 恢复）

## 排查过程用到的关键事实

1. **秒取消 + 无日志 + 无 steps** → 去网页 Actions run 页面看 **Annotations**，那里有 API 看不到的错误（`macos-14-arm64-us-default not supported`）。
2. Job logs API 对未启动的 job 返回 404 `BlobNotFound`，不是权限问题。
3. `macos-14` 在这个账号不可用；`macos-13` 可用但需要较长排队。
4. GitHub Actions 规则：公开仓库 macOS Runner 免费；私有仓库免费账号会被取消。
5. fine-grained Token（只给 Contents/Workflows/Actions）**无法**改仓库可见性（需 Administration 权限），改 Public 必须用户手动做。

## 下一步

- 等 run 48677301440 拿到 Runner 并跑完
- 若有编译错误 → 抓日志 → 修 → 重推（循环）
- 若成功 → 从 Artifact 下载 `CloudPhone-unsigned.ipa` → 交给用户全能签重签
