# ZeroOmega 防手滑兜底配置指南

## 为什么要加这层兜底？

Chrome Clash Isolator 在启动 Chrome 时已经通过 `--proxy-server="socks5://127.0.0.1:端口"` 实现了第 0 毫秒内核级代理锁定，并通过单开互斥锁禁止从桌面同时启动两个配置。

但有一个 Chrome 原生特性无法仅靠外部启动器阻止：如果你在已经打开的配置窗口里，**不小心点了 Chrome 右上角头像直接切换到另一个配置**，Chrome 会在同一个主进程里打开第二个配置，并让它**继承当前进程的 `--proxy-server` 参数（导致串 IP）**。

而在 Chrome 的代理优先级中，**扩展程序（`chrome.proxy` API）的优先级高于命令行 `--proxy-server`**。因此给每个配置装上开源 MV3 代理扩展 **Proxy SwitchyOmega 3 (ZeroOmega)** 并锁定各自专属本地端口后，即便某天手滑从头像菜单误点了别的配置，也会瞬间被 ZeroOmega 强行拉回它自己的端口，形成真正的双保险。

> **换机场以后需要重导 `.bak` 吗？**
> **完全不需要。** ZeroOmega 只锁定固定的本地端口 `127.0.0.1:17801`、`17802`…；换机场或换节点全部在 Clash Verge 界面里操作即可。

---

## 15 秒导入步骤（每个配置操作一次）

1. 通过桌面 **`Chrome Clash Isolator`** 启动其中一个配置（每次仅打开 1 个）。
2. 安装/启用 **Proxy SwitchyOmega 3 (ZeroOmega)**：
   - 如果运行 `install.ps1` 时选择了启用官方商店自动推送，打开配置后 Chrome 会自动拉取扩展，只需在右上角弹窗中点击 **「启用扩展程序」**；
   - 也可以直接前往 Chrome 应用商店手动安装：`https://chromewebstore.google.com/detail/proxy-switchyomega-3-zero/pfnededegaaopdmhkdmcofjmoldfiped`
3. 打开 ZeroOmega 的 **选项** 页面 → 左侧 **导入/导出** → **从备份文件恢复**。
4. 选择项目目录 `output\zeroomega-configs\` 下与该配置对应的 `.bak` 文件（也可以点击启动器右下角「打开 ZeroOmega 兜底配置目录」快速定位）。
5. **关键两步（缺一不可）**：
   - 点击页面左下角绿色按钮 **「应用选项」** 保存；
   - 点击 Chrome 右上角的 **ZeroOmega 图标**，选中导入的 **`Node-1780X-xxx`** 情景模式（图标变成实心彩色即激活生效）。
6. 关闭 Chrome 后回到启动器，该配置卡片上的徽章变为 **`兜底已锁 :1780X`** 即代表校验通过。
