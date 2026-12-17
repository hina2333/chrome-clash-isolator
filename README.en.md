# Chrome Clash Isolator

> **Zero re-login, strict single-profile lock, per-profile proxy node isolator for native Google Chrome profiles powered by Clash Verge Rev / Mihomo.**

[简体中文](./README.md) | English

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%2F11-0078D6)](#requirements)
[![Runtime](https://img.shields.io/badge/Runtime-PowerShell%205.1%2B%20%2F%20WPF-5391FE)](#quick-start)
[![Proxy Core](https://img.shields.io/badge/Proxy-Clash%20Verge%20Rev%20%2F%20Mihomo-16A34A)](#how-it-works)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

---

## Why This Exists

Managing multiple native **Google Chrome profiles** on a single Windows PC with distinct proxy IPs comes with four classic traps:

1. **Avoid risky re-logins**: Migrating accounts to an antidetect browser requires fresh logins that often trigger security/fraud checks. This tool **keeps your existing native Chrome profiles and sessions 100% intact**.
2. **Chrome's singleton process merges flags**: Profiles inside the same `User Data` directory share one master browser process — opening a second profile causes `--proxy-server` flags to be silently ignored. Relying on extensions alone risks startup leaks or fallback to system proxy. This tool enforces **strict single-profile execution + 0ms kernel-level `--proxy-server` + ZeroOmega extension failsafe**.
3. **Rule-based proxy routing leaks or splits IPs**: Standard Clash `rule` mode routes domains across multiple rule groups or `DIRECT`, creating mixed exit IPs inside one browser window. Mihomo `listeners` lock each profile to its own local port (`17801`, `17802`, ...) and dedicated `select` proxy group.
4. **Switching proxy subscriptions risks IP collisions**: After switching subscriptions, unassigned groups silently fall back to node #1, putting every profile on the same IP. Every managed group defaults to **`REJECT` (fail-closed)** until explicitly assigned, paired with **cross-profile duplicate-node collision detection**.

---

## Key Features

- **Zero-dependency Windows WPF GUI**: Pure Windows PowerShell 5.1+ / .NET WPF with silent VBS launcher — no Node, Python, or Electron needed.
- **Strict Single-Open Lock**: Continuously monitors `chrome.exe`; locks all launch buttons while any Chrome instance is active and provides a graceful "Close Active Chrome Safely" action until process count reaches `0`.
- **Visual Node Management & Cross-Subscription Aggregation**:
  - Dynamically injects pinned `🌐 Chrome-*` select groups and local `mixed` listeners via Clash Verge's Global Extend Script. Switching subscriptions requires **zero changes** to Chrome, ZeroOmega, or the launcher.
  - Built-in **Multi-Subscription Aggregation** dialog: aggregate multiple subscriptions simultaneously (either reuse Clash Verge's local subscriptions without copying URLs, or add external HTTP subscription URLs), with automatic `【Prefix】 ` naming and info-node filtering so different Chrome profiles can use nodes from completely different providers at the same time.
  - **Automatic `dialer-proxy` Chain Resolution**: if an aggregated local subscription uses proxy chaining (`dialer-proxy` referencing either a single transit node or a `url-test` group), the launcher automatically preprocesses a derived provider copy and registers `hidden: true` helper groups so chained residential/landing nodes work out of the box without cluttering Clash Verge's UI.
- **Per-Profile Traffic Mode Toggle**:
  - **Global Lock (`global`, default)**: 100% of traffic exits strictly via the assigned node.
  - **Split Lock (`rule`)**: Mainland China domains/IPs go `DIRECT`; all other traffic is locked strictly to that profile's single assigned node via Mihomo `sub-rules`.
- **One-Click Scan, Enroll & Pre-Create**:
  - Automatically scans `Local State` to enroll existing unmanaged Chrome profiles;
  - **Pre-create clean profiles**: Allocates a new `Profile N`, free port, Clash group, and ZeroOmega `.bak` *before* Chrome ever creates the profile — ensuring even the very first account login happens strictly through the dedicated node IP.
- **ZeroOmega Port-Lock Verification**: Generates color-coded ZeroOmega `.bak` backups per profile and verifies in real time that each profile's extension is actively locked to its exact expected port (`127.0.0.1:1780X`), protecting against accidental in-Chrome profile avatar switches.
- **Custom Aliases & Notes**: Save human-friendly aliases and multi-line notes locally (`config/profile-notes.json`).
- **Direct Guest Mode**: Built-in `Guest Mode (--guest --no-proxy-server)` for domestic browsing without consuming proxy traffic, still governed by the single-open lock.
- **Dedicated Static/Residential Proxy Support**: Add standalone SOCKS5/HTTP proxies via `EXTRA_PROXIES` in Clash Verge's script.

---

## Requirements

- **OS**: Windows 10 / 11 (built-in PowerShell 5.1+ & WPF)
- **Browser**: Google Chrome (disable `Settings -> System -> Continue running background apps when Google Chrome is closed`)
- **Proxy Client**: [Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev) (Mihomo core; enable `profile.store-selected: true` in Global Merge to persist selections)
- **Recommended Extensions**: [Proxy SwitchyOmega 3 (ZeroOmega)](https://chromewebstore.google.com/detail/proxy-switchyomega-3-zero/pfnededegaaopdmhkdmcofjmoldfiped) and WebRTC Control

---

## Quick Start

```powershell
git clone https://github.com/hina2333/chrome-clash-isolator.git
cd chrome-clash-isolator
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

1. Run `install.ps1` to auto-detect Chrome & Clash Verge paths, back up your original `Script.js`, deploy the script template, optionally stage ZeroOmega via `HKCU`, and create the desktop shortcut.
2. Launch **`Chrome Clash Isolator`** from your Desktop and click **「扫描/纳管配置」** to enroll existing Chrome profiles or pre-create fresh ones.
3. Open **Clash Verge -> Proxies** and assign a distinct node to each pinned `🌐 Chrome-*` group (default is `REJECT` fail-closed).
4. Optionally import each generated `.bak` file in `output/zeroomega-configs/` into ZeroOmega (see [docs/ZEROOMEGA_GUIDE.md](./docs/ZEROOMEGA_GUIDE.md)).

To upgrade from an earlier release (e.g., `v1.0.0` -> `v1.1.0`), run `git pull` followed by `install.ps1` (your existing profiles, notes, and `EXTRA_PROXIES` are preserved automatically). See [CHANGELOG.md](./CHANGELOG.md) for release history.

To cleanly revert everything (without touching any Chrome profile data):

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

---

## Security Scope & Disclaimer

### Technical Boundaries
- **What it protects**: Strict per-profile exit IP isolation, single-profile process enforcement, DNS/WebRTC/QUIC leak hardening, fail-closed protection on subscription changes, and duplicate-node warnings.
- **What it does NOT spoof**: Hardware/browser fingerprints (Canvas, WebGL, GPU, fonts, screen resolution) remain identical across native Chrome profiles on the same machine. For ultra-strict anti-fingerprint platforms, use a dedicated antidetect browser or isolated VMs.

### Disclaimer
- **Not Intended for Commercial Use**: This project is designed solely for **personal study, research, and daily multi-profile network isolation**. It is **not suitable or intended for commercial operations, multi-account farms, or enterprise production security environments**.
- **No Absolute Security Guarantee**: This software is provided **"AS IS"**, without warranty of any kind. It **does not guarantee absolute security, zero leaks, anti-detection, or protection against account suspension/bans**. Platform risk controls depend on many external factors (proxy IP reputation, hardware fingerprints, billing, and user behavior). You assume all risks and responsibilities arising from its use.
- **Compliance**: Users must comply with all applicable local laws and regulations as well as the Terms of Service (ToS) of any websites or platforms accessed. Do not use this project for unlawful or abusive purposes.

## License

[MIT](./LICENSE)
