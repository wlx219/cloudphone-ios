# 构建状态与落地说明

## 当前状态

| 项目 | 状态 |
|---|---|
| Swift 源码（14 个文件） | 已写完 |
| 工程配置（project.yml / Podfile） | 已写完 |
| GitHub Actions 编译流程 | 已写完 |
| 静态代码审查（三轮） | 已做，第三轮发现并修复 4 个 P0 编译错误 |
| 本地编译验证 | ❌ 未做（本环境无 macOS/Xcode） |
| GitHub Actions 编译 | 🔄 进行中（见 `CI-ITERATION-LOG.md`） |
| 真机运行验证 | ❌ 未做 |

**诚实声明**：本环境无 macOS/Xcode，无法本地编译，只能靠 GitHub Actions 日志迭代。前两轮静态审查漏掉了几个致命问题（WebRTC 模块名、头文件前缀、frame API、方法重复声明），第三轮已修复并推送。是否还有未预见错误，以实际编译为准，我不会承诺一次成功。

## 已实现功能（MVP）

1. 服务器地址输入（`host:port` / `https://host`）
2. 用户名密码登录 + Bearer token 持久化
3. TOFU 证书锁定（自签证书场景）
4. 设备列表（在线状态、别名、下拉刷新）
5. WebRTC 投屏：Signal → Config → request-offer → Offer/Answer → ICE → 画面
6. 触控（多点）+ Home / 返回 / 多任务 / 电源 + 文本注入
7. 断线/超时/编码降级等错误处理

## 未实现（后续可加）

- 音频播放
- 剪贴板双向同步（协议已写 ClipboardProtocol，但未接线）
- 文件传输 / 远程终端（DataChannel label 已预留）
- 卡密分享登录
- 群控、标签、用户管理

## 下一步（你需要做的）

### 第 1 步：准备 GitHub

二选一：
- **方式 A**：给我一个 fine-grained PAT（授权目标仓库 Contents / Workflows / Actions 读写）和用户名，我直接帮你把代码推上去
- **方式 B**：你自己建一个空仓库，把仓库 HTTPS 地址发我，我给你推送命令你自己执行

> ⚠️ **仓库必须是 Public**：免费 GitHub 账号在私有仓库上跑 macOS Runner 会被直接取消（configuration not supported）。公开仓库的 macOS Runner 免费。
> 不要把 GitHub 密码发给我，只用 Token。

### 第 2 步：触发编译

push 后 Actions 自动跑（或手动 Run workflow）。等编译完成，下载 Artifact `CloudPhone-unsigned-IPA`。

### 第 3 步：把编译日志发我

- **如果编译失败**：把 Actions 页面的错误日志贴给我，我逐个修。可能需要几轮。
- **如果编译成功**：拿到未签名 IPA，进入第 4 步。

### 第 4 步：全能签重签安装

1. 全能签导入 `CloudPhone-unsigned.ipa`
2. 选证书签名 / 超级签名
3. Bundle ID 保持 `com.cloudphone.app`（或按全能签要求改，改了需同步改 project.yml 后重编译）
4. 签名 → 安装到手机
5. 首次打开去「设置 → 通用 → VPN 与设备管理」信任证书

### 第 5 步：实机验证

1. 填服务器地址（带实际端口）
2. 登录
3. 进入云手机，看画面、试触控
4. 有问题把现象告诉我

## 连接前提

服务端需已就绪：
- ScrcpyOverWebRTC 信令服务运行中
- Redroid 云手机已接入且 Agent 在线
- 防火墙放行信令端口与 TURN 端口

（本会话中 Redroid 因服务器沙箱工具故障未能实际部署，部署脚本 `deploy-redroid.sh` 已备好，需在服务器上手动执行。）

## 关键文件索引

- 协议规格：`../ios-cloudphone-client-spec.md`（给 iOS 开发的完整协议文档）
- 部署脚本：`../deploy-redroid.sh`
- 工程配置：`project.yml`、`Podfile`
- 编译流程：`.github/workflows/build.yml`
- 使用说明：`README.md`
