# CloudPhone iOS 客户端

连接自建 ScrcpyOverWebRTC 服务的 iOS 原生客户端。SwiftUI + GoogleWebRTC，未签名出包，配合全能签重签安装。

## 功能（MVP）

- 服务器地址输入（支持 `host:port` / `https://host:port`）
- 用户名密码登录，Bearer token 保存
- TOFU 证书锁定（自签证书首次信任，变更即拒绝）
- 设备列表（在线状态、别名）
- WebRTC 投屏（h264，Metal 渲染）
- 触控（多点）、Home / 返回 / 多任务 / 电源键、文本注入

## 目录结构

```
CloudPhone/
├── App/CloudPhoneApp.swift       入口
├── Models/Models.swift           数据模型 + 地址解析 + 错误
├── Network/
│   ├── ApiClient.swift           REST + Bearer token
│   ├── PinningDelegate.swift     TOFU 证书锁定
│   ├── SignalingProtocol.swift   信令消息编解码 + scrcpy 参数
│   └── SignalingClient.swift     WebSocket 信令
├── RTC/
│   ├── InputProtocol.swift       触控/按键/文本/剪贴板编码
│   └── RtcSession.swift          PeerConnection 全流程
├── UI/
│   ├── LoginView.swift
│   ├── DeviceListView.swift
│   ├── StreamView.swift
│   ├── VideoView.swift           Metal 视频渲染
│   └── TouchSurface.swift        触控捕获
└── Store/SessionStore.swift      全局会话
project.yml                       XcodeGen 工程定义
Podfile                           GoogleWebRTC 依赖
.github/workflows/build.yml       自动编译出 IPA
```

## 用 GitHub Actions 出 IPA（推荐，无需 Mac）

1. 新建 GitHub 空仓库（建议私有）
2. 把本目录所有文件推上去：
   ```bash
   cd cloudphone-ios
   git init
   git add .
   git commit -m "init"
   git remote add origin https://github.com/<你的用户名>/<仓库名>.git
   git push -u origin main
   ```
3. 打开仓库 → Actions → 允许 workflow 运行 → 手动点 **Run workflow**（或 push 自动触发）
4. 编译完成后，在本次 run 页面底部 **Artifacts** 下载 `CloudPhone-unsigned-IPA`
5. 解压得到 `CloudPhone-unsigned.ipa`（未签名、未加密）

> workflow 用 `macos-13` runner + Xcode 15（自动探测版本），全程 `CODE_SIGNING_ALLOWED=NO`，不需要任何 Apple 账号。

## 用全能签重签安装

1. 打开全能签，导入 `CloudPhone-unsigned.ipa`
2. 选择证书签名（或超级签名），设置 Bundle ID（建议保持 `com.cloudphone.app`，或按全能签要求改成它签发的 ID）
3. 签名后下载安装到手机
4. 首次打开若提示"不受信任的企业开发者"，去 **设置 → 通用 → VPN 与设备管理** 信任对应证书

## 连接服务端

- 服务器地址填你的信令服务地址，例如 `146.235.195.132:9443`（需带实际端口，默认 8443 被占用时改 9443）
- 首次连接会信任服务端证书（TOFU）；如果服务端换了证书，在登录页点"重置证书信任"再连
- 服务端需已部署 ScrcpyOverWebRTC 且云手机（Redroid）已接入

## 已知限制

- 我这里没有 macOS，代码无法本地编译验证，靠 GitHub Actions 日志迭代。首次 push 大概率需要几轮修编译错误。
- 全能签签名的应用可能 7~30 天掉签（取决于证书类型），掉签后需重新签。
- iOS 切后台 WebRTC 会被系统挂起，这是平台限制。
- 音频默认关闭（MVP），剪贴板/文件/终端未实现。

## 排错

- **Actions 编译失败**：把日志贴给我，我改代码
- **连不上画面**：确认服务端信令端口、TURN 配置、云手机在线；看 App 内的错误提示
- **证书错误**：登录页"重置证书信任"
