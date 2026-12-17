# Chrome Clash Isolator

> **零重新登录、强制单开、原生 Google Chrome 多配置文件独立节点隔离工具（基于 Clash Verge Rev / Mihomo）**

简体中文 | [English](./README.en.md)

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%2F11-0078D6)](#环境要求)
[![Runtime](https://img.shields.io/badge/Runtime-PowerShell%205.1%2B%20%2F%20WPF-5391FE)](#快速开始)
[![Proxy Core](https://img.shields.io/badge/Proxy-Clash%20Verge%20Rev%20%2F%20Mihomo-16A34A)](#工作原理)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

---

## 解决什么痛点？

在同一台 Windows 电脑上维护多个原生 **Google Chrome 配置文件（Profile）** 时，常见的防关联/分流痛点有 4 个：

1. **不想换指纹浏览器挨个重登**：重新登录所有账号极易触发平台的新设备登录风控；本项目**原封不动复用你现有的原生 Chrome 配置目录与登录态**。
2. **原生 Chrome 单目录多开极易串 IP**：同一 `User Data` 目录下的多个 Profile 共享同一个浏览器主进程，同时多开时 `--proxy-server` 参数对后开窗口失效；纯插件方案则存在扩展未加载完或崩溃瞬间回退系统代理的风险。本项目采用**强制单开硬锁 + 第 0 毫秒内核级 `--proxy-server` + ZeroOmega 第二道兜底**。
3. **机场自带规则分流导致“同窗口双 IP”**：默认 `rule` 模式下，同一个 Chrome 窗口访问不同网站会被机场的“海外 AI / 国外媒体 / 绕过代理”分流到不同节点甚至直连。本项目通过 Mihomo `listeners` 将每个配置锁死在独立本地端口与专属 `select` 策略组。
4. **换机场后默认全挤在同一个 IP**：换新订阅后若忘了逐个重选节点，所有配置会默认落到第一个节点瞬间串 IP。本项目将所有专属策略组首位设为 **`REJECT`（Fail-Closed 断网保护）**，并内置**跨配置重复节点碰撞预警**。

---

## 核心特性

- **原生零依赖 WPF 图形界面**：无需 Python / Node / Electron，Windows 10/11 开箱即用，无黑框静默启动。
- **严格单开互斥保护**：每 2 秒自动监测 `chrome.exe`；只要有任何 Chrome 进程运行（包括从外部裸开），立即锁定全部启动入口并提供「安全关闭当前 Chrome」直到进程彻底归零。
- **Clash Verge 图形化管理节点 + 跨机场多订阅聚合**：
  - 自动为每个配置注入置顶策略组（`🌐 Chrome-*`）与独立本地端口（默认 `17801` 起），换任何新机场订阅后自动识别全部新节点，Chrome 与启动器零修改；
  - 内置 **「多机场聚合」** 面板：支持一键复用 Clash Verge 里已导入的其他本地订阅（免填链接）或添加外部订阅 URL，自动添加 `【机场名】 ` 前缀防重名并过滤无效信息节点，实现**不同 Chrome 配置同时选用不同机场的节点**；
  - **链式代理（`dialer-proxy`）自动兼容**：当聚合的副机场包含链式落地/家宽节点（无论前置是单个中转节点还是 `url-test` 测速组）时，自动生成预处理副本与 `hidden: true` 隐藏前置组，无需手动改 YAML，Clash Verge 界面零多余分组。
- **单配置灵活切换「全局」与「分流」**：
  - **100% 全局锁单节点（默认，最安全）**：该配置下所有流量无视机场规则，100% 走选定节点；
  - **国内直连 + 海外锁单节点**：中国大陆域名/IP 直连宽带，其余一切海外流量 100% 锁死在该配置的单一专属节点（同样屏蔽机场杂项分流组）。
- **一键扫描 / 预建 / 纳管新配置**：
  - 自动扫描本机已有未纳管 Chrome 配置一键纳管；
  - **防风控预建模式**：先预分配全新 `Profile N` 目录、空闲端口与策略组，选好节点再冷启动初始化，**连新账号的首次登录都 100% 走独立节点**。
- **防泄漏与防手滑双保险**：
  - 启动参数内置 `--proxy-server="socks5://127.0.0.1:端口"`、`--force-webrtc-ip-handling-policy=disable_non_proxied_udp`、`--disable-quic`；
  - 自动为每个配置生成带颜色区分的 **ZeroOmega** `.bak` 兜底文件，并在主界面实时精确校验每个配置是否已实际锁定到对应端口（防止在 Chrome 右上角手滑点头像误切配置时继承上一个配置的代理）。
- **自定义别名与备注**：给每个配置起易辨认的别名与多行备注（本地 JSON 持久化），并同步应用到运行状态栏与重复节点预警。
- **保留国内直连访客模式**：内置「访客模式（国内直连）」（`--guest --no-proxy-server`），同样受单开锁保护，方便临时访问国内网站不耗节点流量。
- **支持独享静态住宅 IP**：在 `Script.template.js` 顶部 `EXTRA_PROXIES` 填入独立 SOCKS5/HTTP 节点即可与机场节点同屏混管。

---

## 工作原理

```mermaid
flowchart LR
    U["用户点击启动器<br/>(Chrome Clash Isolator)"] --> G{"单开进程锁检查<br/>chrome.exe == 0 ?"}
    G -- "否（已有 Chrome 运行）" --> B["拦截启动<br/>提示先彻底关闭现有 Chrome"]
    G -- "是（进程已归零）" --> P{"端口与节点检查<br/>端口在线 & 非 REJECT ?"}
    P -- "未选节点/离线" --> R["拒绝启动（防裸连/防串 IP）"]
    P -- "通过" --> C["内核级冷启动原生 Chrome<br/>--profile-directory + --proxy-server"]
    C --> M["Mihomo 本地多端口 Listeners<br/>127.0.0.1:17801 / 17802 / ..."]
    M --> S1["策略组: 🌐 Chrome-Profile1<br/>(100% 全局 或 国内直连+海外锁单)"]
    M --> S2["策略组: 🌐 Chrome-Profile2<br/>(独立节点 IP)"]
    S1 --> N1["节点 A (独立出口 IP 1)"]
    S2 --> N2["节点 B (独立出口 IP 2)"]
```

---

## 环境要求

- **操作系统**：Windows 10 / Windows 11（内置 Windows PowerShell 5.1+ 与 .NET WPF）
- **浏览器**：Google Chrome（建议在 Chrome `设置 -> 系统` 中关闭 **「关闭 Google Chrome 后继续运行后台应用」**）
- **代理客户端**：[Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev)（内置 Mihomo 内核；建议开启全局 `Merge.yaml` 中的 `profile.store-selected: true` 以持久记住各策略组所选节点）
- **推荐浏览器扩展**：
  - [Proxy SwitchyOmega 3 (ZeroOmega)](https://chromewebstore.google.com/detail/proxy-switchyomega-3-zero/pfnededegaaopdmhkdmcofjmoldfiped)（防 Chrome 右上角头像手滑误切串 IP 的第二道兜底）
  - WebRTC Control（防 WebRTC 泄漏，与启动器参数形成双重保护）

---

## 快速开始

### 1. 下载并一键初始化

```powershell
git clone https://github.com/hina2333/chrome-clash-isolator.git
cd chrome-clash-isolator
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

`install.ps1` 会自动完成：
1. 自动探测本机 Chrome 与 Clash Verge Rev 安装路径，写入本地 `config/settings.json`（已被 `.gitignore` 忽略）；
2. 自动备份你原有的 Clash Verge `profiles\Script.js` 到 `backups/`，并部署通用脚本模板；
3. 检查 Chrome 后台常驻开关状态；
4. 可选配置 ZeroOmega 官方商店用户级自动推送（仅写 `HKCU`，无需管理员权限，**不会**触发 Chrome“由您的组织管理”提示）；
5. 在桌面生成 **`Chrome Clash Isolator`** 快捷方式。

### 2. 纳管你的 Chrome 配置文件

1. 双击桌面 **`Chrome Clash Isolator`** 打开启动器；
2. 点击右上角 **「扫描/纳管配置」**：
   - **已有配置**：直接对扫描出的本机 Chrome 配置点击 **「一键纳管」**；
   - **全新账号（最防风控）**：在「预建全新空白配置」输入名称并点击 **「一键预建并纳管」**；
3. 启动器会自动分配空闲端口（`17801`、`17802`…）、同步更新 Clash Verge 脚本并重载内核，同时在 `output/zeroomega-configs/` 生成对应的 `.bak` 文件。

### 3. 在 Clash Verge 选择各配置的专属节点

1. 点击启动器右上角 **「打开 Clash Verge 选节点」**，进入 **代理** 页面；
2. 顶部会自动出现各配置对应的 `🌐 Chrome-*` 策略组（默认首位为 `REJECT` 断网保护）；
3. 为每个配置分别点选**互不相同的节点**即可。回到启动器即可一键启动使用！

### 4. 配置 ZeroOmega 防手滑双保险（推荐）

详细 15 秒导入步骤见：[docs/ZEROOMEGA_GUIDE.md](./docs/ZEROOMEGA_GUIDE.md)。配置完成后，启动器卡片上的状态徽章会自动变为 **`兜底已锁 :1780X`**。

---

## 日常进阶用法

### 跨机场多订阅混选（不同配置用不同机场）
点击启动器右上角 **「多机场聚合」**：
1. **复用 Clash Verge 已有订阅（推荐）**：直接勾选 Clash Verge 中已导入的其他订阅点击「加入聚合」，免填订阅链接，自动加 `【机场名】 ` 前缀防重名；
2. **添加外部订阅链接**：填入简称与 `https://...` 订阅 URL，Mihomo 后台每 24 小时自动定时拉取更新；
3. 点击 **「应用并重载 Clash Verge」** 后，所有 `🌐 Chrome-*` 策略组即可同时挑选来自主机场、各副机场及独享静态 IP 的节点（含链式 `dialer-proxy` 落地家宽节点）。

> 如在 Clash Verge 中手动更新了包含 `dialer-proxy` 链式节点的本地副订阅，更新后顺手在启动器点一次「多机场聚合 → 应用并重载 Clash Verge」即可同步刷新预处理链式文件。

### 更换主机场订阅
只需在 Clash Verge 中导入并切换到新机场订阅：
1. 全局扩展脚本会自动读取新机场的全部有效节点并重建所有 `🌐 Chrome-*` 策略组（默认回落到 `REJECT` 防止串 IP）；
2. 到 Clash Verge 代理页面给各配置重新选好新节点即可；
3. **本启动器、Chrome 与 ZeroOmega 全部零修改。**

### 接入独享静态住宅 IP（SOCKS5 / HTTP）
编辑 Clash Verge 全局扩展脚本（`%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\profiles\Script.js`）顶部的 `EXTRA_PROXIES`：

```javascript
const EXTRA_PROXIES = [
  {
    name: "🏠 Residential-US-01",
    type: "socks5",
    server: "1.2.3.4",
    port: 1080,
    username: "your_user",
    password: "your_password",
    udp: true
  }
];
```

重载 Clash Verge 后，该独享节点会自动置顶出现在所有 `🌐 Chrome-*` 策略组中供点选。

### 从旧版本升级（如 v1.0.0 -> v1.1.0）

```powershell
git pull
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

升级过程会自动备份原有 `Script.js`，并保留你已有的 `config/managed-profiles.json`、`config/profile-notes.json`、`config/settings.json` 与 `EXTRA_PROXIES`。

### 安全卸载与回滚

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

卸载脚本会移除桌面快捷方式、从 `backups/` 恢复你原始的 Clash Verge `Script.js`，并可选移除 `HKCU` 的 ZeroOmega 推送项——**绝不触碰任何 Chrome 配置文件与账号数据**。

---

## 安全边界与免责声明（请务必阅读）

### 技术边界
- **本项目强项**：实现同一设备原生 Chrome 多配置的**严格独立出口 IP、防多开进程合并串 IP、防 DNS/WebRTC/QUIC 旁路泄漏、防手滑误切串号、换机场断网防串 IP**，同时保留原有登录态避免触发新设备登录风控。适合 Google、AI 服务、海外 SaaS 等个人日常多配置隔离场景。
- **本项目不解决**：同一台物理机上的原生 Chrome 仍共享相同的 **Canvas / WebGL / 显卡 / 字体 / 分辨率等硬件指纹**。如需应对极强硬件指纹关联风控，应使用专业指纹浏览器或独立隔离环境。
- **关于 TUN 模式**：如果 Clash Verge 同时开启了 TUN 模式，请留意本机其他进程流量走向；本项目设计在**系统代理模式（TUN 关闭）**下最干净直观。

### 免责与使用声明
- **不适用于商业化用途**：本项目仅面向**个人学习、研究与日常多配置网络隔离**，**不适用于**任何商业化运营、商业账号矩阵、批量养号或企业级生产安全场景。
- **不提供绝对安全保证**：本项目按「现状（AS-IS）」开源提供，**不提供任何形式的明示或默示担保，亦不承诺绝对安全、零 IP/信息泄漏、防关联或防封号**。平台风控受代理 IP 纯净度、硬件指纹、账号历史、支付与行为特征等多重因素影响，使用本项目及其引发的任何账号异常、封禁或直接/间接损失，均由使用者自行承担。
- **合规使用**：使用者应严格遵守所在国家与地区的法律法规，以及所访问网站或服务的用户协议（ToS），不得将本项目用于任何违法违规、规避安全审计或滥用平台资源的行为。

---

## 项目结构

```text
chrome-clash-isolator/
├── README.md                         # 中文文档
├── README.en.md                      # English documentation
├── CHANGELOG.md                      # 版本迭代变更记录
├── LICENSE                           # MIT 协议
├── .gitignore                        # 隔离所有本地配置、备注、备份与生成文件
├── install.ps1                       # 一键环境检测、初始化与平滑升级脚本
├── uninstall.ps1                     # 一键安全卸载与回滚脚本
├── src/
│   ├── ChromeNodeLauncher.ps1        # WPF 统一单开启动器主程序
│   └── Launch.vbs                    # 无黑框静默启动封装
├── clash-verge/
│   └── Script.template.js            # Clash Verge (Mihomo) 全局扩展脚本模板
├── config/
│   ├── settings.example.json         # 本机路径配置示例
│   ├── managed-profiles.example.json # 受控配置清单示例
│   ├── extra-providers.example.json  # 多机场跨订阅聚合示例
│   └── profile-notes.example.json    # 别名与备注示例
└── docs/
    └── ZEROOMEGA_GUIDE.md            # ZeroOmega 防手滑兜底配置指南
```

## 更新日志

查看完整版本变更记录：[CHANGELOG.md](./CHANGELOG.md)

## License

[MIT](./LICENSE)
