<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hero-zh-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="assets/hero-zh-light.svg" />
    <img alt="ClashVergeHUD — 专为 Clash Verge Rev 打造的 macOS &amp; Windows 双端悬浮监控与热改分流工具" src="assets/hero-zh-dark.svg" width="100%" />
  </picture>
</p>

<p align="center">
  <a href="https://github.com/awlu9547/clash-verge-hud/actions/workflows/ci.yml"><img alt="CI 检查" src="https://img.shields.io/github/actions/workflow/status/awlu9547/clash-verge-hud/ci.yml?branch=main&style=flat-square&label=checks&labelColor=111827&color=0d9488" /></a>
  <a href="https://github.com/awlu9547/clash-verge-hud/releases"><img alt="最新版本" src="https://img.shields.io/github/v/release/awlu9547/clash-verge-hud?style=flat-square&label=release&labelColor=111827&color=2563eb" /></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B%20%E6%B6%B2%E6%80%81%E7%8E%BB%E7%92%83-334155?style=flat-square&labelColor=111827" />
  <img alt="Windows 10/11" src="https://img.shields.io/badge/Windows-10%2F11%20Tauri%20v2-334155?style=flat-square&labelColor=111827" />
  <img alt="Swift 6 &amp; Rust" src="https://img.shields.io/badge/Swift%206%20%C2%B7%20Rust-%E6%9C%AC%E5%9C%B0%E4%BC%98%E5%85%88-334155?style=flat-square&labelColor=111827" />
  <a href="LICENSE"><img alt="MIT 许可" src="https://img.shields.io/badge/license-MIT-334155?style=flat-square&labelColor=111827" /></a>
  <a href="README.md"><img alt="English" src="https://img.shields.io/badge/lang-English-4f46e5?style=flat-square&labelColor=111827" /></a>
</p>

<p align="center">
  <a href="#为什么做-clashvergehud">解决什么痛点</a> &nbsp;&middot;&nbsp;
  <a href="#界面实拍">界面实拍</a> &nbsp;&middot;&nbsp;
  <a href="#快速开始">快速开始</a> &nbsp;&middot;&nbsp;
  <a href="#原理解析">原理解析</a> &nbsp;&middot;&nbsp;
  <a href="#进阶专属出口与高危守卫">专属出口与 AI 守卫</a> &nbsp;&middot;&nbsp;
  <a href="#隐私与安全承诺">隐私安全</a> &nbsp;&middot;&nbsp;
  <a href="#从源码构建">从源码构建</a>
</p>

---

**ClashVergeHUD** 是一款专为 [Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev) 打造的轻量级、本地优先 **macOS & Windows 双端**伴侣应用。它平时只是一颗停靠在屏幕边缘的 `84×30` 磨砂小胶囊，鼠标轻悬展开名片卡，点击滑出完整主抽屉 —— 让你一眼看清 **每个软件、每个域名究竟走了哪条线路**，并能 **毫秒级无重启热改分流**。

- **普通用户开箱即用**：默认清爽的 **代理 / 直连** 双泳道，自动探测 macOS Unix Socket 与 Windows Named Pipe、读取订阅剩余流量并自动识别主策略组。
- **改分流不重启内核、不断总网**：通过本机回环规则集（`127.0.0.1:17899`）实时热重载 Mihomo，二次核验生效条数，并支持 30 步一键撤销。
- **双端原生质感**：
  - **macOS**：纯 Swift 6 + AppKit/SwiftUI（macOS 26+ 自动启用硬件 `NSGlassEffectView` 液态玻璃，macOS 15 平滑回退 `NSVisualEffectView`），120Hz 贴边动效、零第三方依赖。
  - **Windows**：Tauri v2（Rust + 轻量 WebView2 前端），Win11 Mica/Acrylic 磨砂（Win10 自动平滑回退半透明底板）、DPI 缩放适配、系统托盘与 HKCU 免管理员开机自启。
  - 双端均支持全屏自动隐身（`⌥⇧G` / `Alt+Shift+G`）及 **简体中文 / English** 实时切换。

---

## 为什么做 ClashVergeHUD

| 日常使用 Clash Verge Rev 的痛点 | ClashVergeHUD 的解法 |
|---|---|
| 想看剩余流量或当前节点，必须切出笨重的完整主窗口 | 常驻贴边 `84×30` 微胶囊（`⌥⇧G` / `Alt+Shift+G`），全屏看片自动隐身，悬停 `100ms` 展开名片卡 |
| 原始连接日志密密麻麻，分不清到底哪个软件走了代理还是直连 | 自动按桌面软件与浏览器站点归组，过滤内部中转隧道连接，直观展示命中的规则来源 |
| 想给某个域名或软件改分流，手动改 YAML 重载会踢断所有现有连接 | 点击 **改分流** 写入本机回环规则集并热重载内核，只精准断开该目标旧连接，其余软件不断网 |
| 还没打开的网站，不知道访问后会走代理还是直连 | 内置 **未连接域名试算**，粘贴任意网址/域名/IP 立即推演命中规则与完整代理链路，并支持一键预设 |
| 想测速或换低延迟节点要点好几层菜单 | 抽屉内嵌 **节点快切面板**，按你的订阅动态提取地区标签、并发测延迟，一键切到最快节点 |
| 用静态/住宅 IP 保护高危 AI 或工作账号，但担心偷偷走偏到机场节点 | 可选开启 **专属出口 / 静态 IP** 第三泳道，提供走偏实时告警、可选自动拉回、静默断连体检与续费周期提醒 |

---

## 界面实拍

### 三态液态玻璃 HUD 与节点快切测速

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/showcase-zh-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/showcase-zh-light.png" />
    <img alt="ClashVergeHUD 三态液态玻璃界面与节点测速快切" src="assets/screenshots/showcase-zh-dark.png" width="100%" />
  </picture>
</p>

### 未连接域名试算与置顶热改规则

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/simulator-zh-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/simulator-zh-light.png" />
    <img alt="ClashVergeHUD 未连接域名试算与置顶规则总览" src="assets/screenshots/simulator-zh-dark.png" width="100%" />
  </picture>
</p>

> 以上 macOS 界面图均通过内置 `--demo` 脱敏演示模式直接以原生 SwiftUI 2x Retina 渲染，零真实隐私数据。

<details>
<summary><strong>Windows 10/11（Tauri v2）界面预览</strong></summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/win-showcase-zh-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/win-showcase-zh-light.png" />
    <img alt="ClashVergeHUD Windows 三态界面与节点测速快切" src="assets/screenshots/win-showcase-zh-dark.png" width="100%" />
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/win-simulator-zh-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/win-simulator-zh-light.png" />
    <img alt="ClashVergeHUD Windows 未连接域名试算与置顶规则总览" src="assets/screenshots/win-simulator-zh-dark.png" width="100%" />
  </picture>
</p>

> 以上 Windows 界面图由 `windows/dist` 在 `--demo` 模式下以 2x 精度渲染，零真实隐私数据。

</details>

---

## 快速开始

### macOS

**环境要求**：macOS 15.0+（Apple Silicon 与 Intel 均支持；macOS 26+ 自动启用硬件液态玻璃），本地运行 **Clash Verge Rev**（Service 或 Sidecar 模式）。

#### 方式一：下载预编译 Release

1. 前往 [GitHub Releases](https://github.com/awlu9547/clash-verge-hud/releases/latest) 下载 `ClashVergeHUD-v1.1.0-macos-universal.zip` 与 `SHA256SUMS.txt`。
2. 核对 SHA-256 校验值（建议），解压后将 `ClashVergeHUD.app` 拖入 `/Applications`。
3. 由于社区版采用本地自签名（尚未申请付费 Apple Developer ID 公证），首次打开前执行一次清除隔离属性命令即可：

```bash
shasum -a 256 ClashVergeHUD-v1.1.0-macos-universal.zip
xattr -cr /Applications/ClashVergeHUD.app
open /Applications/ClashVergeHUD.app
```

#### 方式二：一行命令从源码构建安装（无 Gatekeeper 弹窗）

只需已安装 Xcode Command Line Tools（`xcode-select --install`）：

```bash
git clone https://github.com/awlu9547/clash-verge-hud.git && cd clash-verge-hud && ./scripts/build-app.sh --install --run
```

### Windows

**环境要求**：Windows 10/11（x64）、Microsoft Edge WebView2 运行时（Win11 自带），以及本地运行 **Clash Verge Rev v2.x**（Service 或 Sidecar 模式）。

#### 安装版 vs 便携版

前往 [GitHub Releases](https://github.com/awlu9547/clash-verge-hud/releases/latest) 按需下载，并同步下载 `SHA256SUMS.txt`：

| 版本 | 文件名 | 适用场景 |
|---|---|---|
| **NSIS 安装版** | `ClashVergeHUD-v1.1.0-windows-x64-setup.exe` | 推荐日常使用：免管理员 per-user 安装，带开始菜单快捷方式与干净卸载 |
| **便携版 Zip** | `ClashVergeHUD-v1.1.0-windows-x64-portable.zip` | 解压即用，零安装痕迹 |

#### 校验 SHA-256 与 SmartScreen 放行说明

Windows 发布包目前暂未购买代码签名证书（计划在 v1.1.0 稳定后申请开源签名）。运行前建议先用 PowerShell 对照 `SHA256SUMS.txt` 校验文件完整性：

```powershell
Get-FileHash .\ClashVergeHUD-v1.1.0-windows-x64-setup.exe -Algorithm SHA256
# 便携版校验：
Get-FileHash .\ClashVergeHUD-v1.1.0-windows-x64-portable.zip -Algorithm SHA256
```

首次双击打开若出现 Windows Defender SmartScreen 提示「Windows 已保护你的电脑」，点击 **更多信息** → **仍要运行** 即可。

### 首次使用上手

- **开箱自动连接**：启动后自动连接本机 Clash Verge Rev 接口（**macOS**：Unix Socket；**Windows**：优先读取 `clash-verge.yaml` 中的 `external-controller-pipe`，兜底 `\\.\pipe\verge-mihomo`），立即显示 **代理 / 直连** 实时连接、订阅剩余流量、网速与当前节点。
- **开启一键热改分流**：切到 **规则** 标签点击 **启用改分流** → **确认挂载**。工具会自动备份当前配置脚本（或 Clash Verge Rev 内置全局 `profiles/Script.js`），通过本地 JS 沙箱（macOS 用 `JavaScriptCore`，Windows 用内嵌 `boa_engine`）试运行校验后再写入，随后**在 Clash Verge Rev 里重载一次当前配置**即可激活；日后随时可点 **还原原脚本** 恢复。
- **快捷键与语言切换**：随时按 `⌥⇧G`（macOS）或 `Alt+Shift+G`（Windows）呼出/收起主抽屉；界面默认跟随系统语言，也可在 **设置** 中实时切换 **跟随系统 / English / 简体中文**。

---

## 原理解析

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/architecture-zh-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="assets/architecture-zh-light.svg" />
    <img alt="ClashVergeHUD 核心架构：实时观测、链路试算、毫秒热改、核验断连" src="assets/architecture-zh-dark.svg" width="100%" />
  </picture>
</p>

1. **免密钥直连本地 IPC**：
   - **macOS**：直接连接本机 Clash Verge Rev 的 Mihomo Unix Socket（自动探测 `/var/run/clash-verge-service/users/<uid>/verge-mihomo.sock`、Sidecar 路径，或设置中的自定义路径）。
   - **Windows**：自动读取 `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml` 中的 `external-controller-pipe`（兜底 `\\.\pipe\verge-mihomo`，亦可选本地 TCP `external-controller` + 仅内存隔离保存的 `secret`）。
2. **本地精确链路试算**：完整对齐 Clash 分流优先级 —— 依次判定本地回环直连（`localhost` / `127.0.0.0/8` / `::1`）、TUN 路由排除列表（含局域网网段）、HUD 置顶覆盖规则（`DOMAIN` / `DOMAIN-SUFFIX` / `IP-CIDR` / `PROCESS-NAME` / Go RE2 转义的 `PROCESS-PATH-REGEX`）以及内核实时 `/rules` 与 `/proxies` 链条。
3. **本机回环规则集热改**：仅在 `127.0.0.1`（默认端口 `17899`）提供动态生成的 classical 规则集 YAML，通过增强脚本将最高优先级 `RULE-SET` 注入规则表顶部。改分流时仅更新 YAML 并调用 `PUT /providers/rules/<name>` 热重载，无需重启内核，也不改写你的订阅源文件。
4. **原子二次核验 + 竞态补杀断旧连**：重载后必须核对内核实际加载的 `ruleCount` 与预期一致才提示成功（不一致立即自动回滚），随后精准断开目标域名/进程的旧连接（含重载后二次扫描补杀），让新分流策略瞬间生效。

---

## 进阶专属出口与高危守卫

绝大多数用户使用默认的 **代理 / 直连** 双泳道即可。如果你额外购买了独立静态 IP / 住宅代理节点（例如用于避免 ChatGPT、Claude、Gemini 账号因共享节点触发风控），可以在 **设置** 中开启 **专属出口 / 静态 IP**：

- **第三专属泳道**：直接从你的 Clash Verge 配置（含自定义 `proxies` 节点）勾选一个或多个专属节点，并自定义泳道简称（如 `静态 IP`）。
- **高危 AI 走偏守卫（v1.1.0 防漏加固）**：
  - 实时监测自定义高危域名/软件，边缘胶囊支持走偏/IP漂移/防护降级/静态断连红警，且高危红警可在全屏应用上方强行现身。
  - 可选 **自动拉回**：含重载后竞态补杀、批量原子回滚，以及同高危父域 ≥2 子域自动升级 `DOMAIN-SUFFIX`（内置公共后缀白名单，防止误伤 `.co.jp` / `.vercel.app` 等公共后缀）。
  - 失败自动执行 `15s → 60s → 300s` 短退避重试，连续 3 次失败常驻红灯告警，并可选强硬断连止血（Fail-Closed）。
  - 可选 **真实出口 IP 漂移检测**（通过本地 HTTP/SOCKS5 代理端点复核真实出口）。
- **双次确认静默体检**：定时检测专属出口可达性，兼容休眠唤醒防误报；连续两次探测失败时自动浮现一键切换中转节点按钮。
- **30 天续费周期提醒**：可选填写周期起算日，临近续费自动提前提醒并在跨周期后自动顺延。

---

## 隐私与安全承诺

- **本地优先、零遥测**：双端均零统计上报、零崩溃收集、零联网检查更新。
- **网络边界完全透明**：日常监控、规则试算与热改分流均严格局限在本机 IPC（Unix Socket / Named Pipe）与 `127.0.0.1:17899` 回环内（绝不监听局域网，也不会触发 Windows 防火墙入站弹窗）。仅在用户主动触发或开启时产生外联：手动刷新余量向你自己的订阅地址发 `HEAD` 请求（读取 `subscription-userinfo`），节点测速由本地 Mihomo 请求标准 `generate_204`，开启出口 IP 漂移检测则经本地代理复核。订阅链接与控制密钥绝不写日志，也绝不发往第三方。
- **无损挂载与一键还原**：首次挂载增强脚本前必先在备份目录（macOS：`~/Library/Application Support/ClashVergeHUD/backups/`；Windows：`%APPDATA%\ClashVergeHUD\backups\`）保留时间戳备份，并在本地沙箱（`JavaScriptCore` / `boa_engine`）校验通过后才落盘；支持一键彻底恢复原脚本。
- **CI 隐私门禁**：每次提交均由 [`scripts/check-privacy.sh`](scripts/check-privacy.sh) 自动扫描，严防本机用户路径、真实公网 IP 或敏感凭据误入代码库。

完整安全说明与漏洞上报方式见 [SECURITY.md](SECURITY.md)。

---

## 从源码构建

### macOS（Swift 6）

```bash
# 运行完整单元测试
swift test

# 运行隐私扫描与文档/SVG 校验门禁
bash scripts/check-privacy.sh
python3 scripts/validate.py

# 启动零隐私演示模式预览界面（无需运行 Clash Verge）
swift build
.build/debug/ClashVergeHUD --demo --lang zh --stage drawer
.build/debug/ClashVergeHUD --demo --lang en --stage nodes

# 打包通用架构（arm64 + x86_64）macOS .app
./scripts/build-app.sh --universal
```

### Windows（Tauri v2 · Rust + Node 22）

```powershell
cd windows
npm ci
npm run typecheck
npm test
npm run build

# 运行 Rust 核心引擎单测与检查
cd src-tauri
cargo test
cargo clippy --all-targets

# 打包 NSIS 安装包与可执行程序
cd ..
npx tauri build
```

无需安装 Rust 或 Clash Verge 也可直接在浏览器预览 Windows UI 演示态：

```bash
cd windows && npm run dev
# 打开 http://localhost:1420/?demo=1&lang=zh&stage=drawer&mode=3lane&appearance=dark
```

### 常用演示模式参数（`--demo`）

| 参数 | 可选值 | 说明 |
|---|---|---|
| `--demo` | — | 启动纯内存演示模式（零磁盘写入、零 Socket 连接、零网络请求） |
| `--lang` | `zh`, `en`, `system` | 临时指定本次演示界面语言 |
| `--stage` | `pill`, `peek`, `drawer`, `nodes`, `sim`, `rules`, `settings` | 启动后直接展示指定界面状态 |
| `--mode` | `2lane`, `3lane` | 切换双泳道或三泳道专属出口演示态（`--demo` 默认 `3lane`，实机运行默认 `2lane`） |
| `--appearance` | `dark`, `light` | 强制指定深色或浅色外观 |
| `--snapshot <dir>` | 目录路径 | 离屏导出 6 个核心 HUD 状态（`pill`/`peek`/`drawer`/`nodes`/`sim`/`rules`）的 2x Retina 截图后退出 |

---

## 常见问题

<details>
<summary><strong>Clash Verge Rev 正在运行，但 HUD 显示“未连接到 Clash 内核”？</strong></summary>

1. 确认 Clash Verge Rev 内核处于运行状态（Service 模式或 Sidecar 模式）。
2. 在终端检查你电脑上实际存在的 Socket 路径：
   ```bash
   ls -la /var/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock /tmp/verge/verge-mihomo.sock /tmp/verge-mihomo.sock 2>/dev/null
   ```
3. 打开 **设置**，拉到底部找到 **Mihomo Socket 路径（留空自动探测）**，填入实际路径并点击 **保存** 即可。

</details>

<details>
<summary><strong>开启“一键热改分流”会不会弄坏我原来的 Clash Verge 配置或增强脚本？</strong></summary>

不会。ClashVergeHUD 仅通过明确的 `// BEGIN CLASH_VERGE_HUD` / `// END CLASH_VERGE_HUD` 边界注释块追加置顶规则集，写入前会在备份目录（macOS：`~/Library/Application Support/ClashVergeHUD/backups/`；Windows：`%APPDATA%\ClashVergeHUD\backups\`）保留原脚本备份，并用本地沙箱（`JavaScriptCore` / `boa_engine`）试运行校验通过才落盘。随时可在 **规则** 标签点击 **还原原脚本** 彻底恢复（在 Clash Verge Rev 重载一次配置即完成还原）。

</details>

<details>
<summary><strong>Windows 版 Clash Verge Rev 正在运行，但 HUD 显示“未连接到 Clash 内核”？</strong></summary>

1. 确认 Clash Verge Rev v2.x 内核处于运行状态（Service 模式或 Sidecar 模式）。
2. ClashVergeHUD 默认自动读取 `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml` 中的 `external-controller-pipe`，兜底探测 `\\.\pipe\verge-mihomo`。
3. 如使用自定义 Named Pipe 或本地 TCP `external-controller` + `secret`，可在 **设置** 中手动填入并保存。

</details>

<details>
<summary><strong>首次打开时 macOS Gatekeeper 或 Windows SmartScreen 提示风险？</strong></summary>

目前社区发布包暂未购买付费 Apple 公证或 Windows 代码签名证书。建议先对照 `SHA256SUMS.txt` 校验文件完整性；随后 macOS 在终端执行一次 `xattr -cr /Applications/ClashVergeHUD.app`（或用 `./scripts/build-app.sh --install --run` 本机源码编译），Windows 在 SmartScreen 弹窗中点击 **更多信息** → **仍要运行** 即可。

</details>

---

## 免责声明与许可协议

ClashVergeHUD 为独立开源的第三方伴侣工具，与 Clash Verge Rev 或 Mihomo 官方**无任何从属或背书关系**。

本项目基于 [MIT 许可协议](LICENSE) 开源 &copy; 2026 [evan](https://github.com/awlu9547)。
