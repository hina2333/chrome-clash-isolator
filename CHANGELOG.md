# Changelog

All notable changes to **Chrome Clash Isolator** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
- **Multi-Airport Aggregation Dialog UX**: Display the currently active Clash Verge primary subscription pinned at the top of Section 1 with a highlighted badge (`当前主订阅（已默认包含）`) instead of hiding it, preventing confusion over why the active subscription is omitted from the secondary aggregation list, and added `TextTrimming="CharacterEllipsis"` on subscription rows.

## [1.1.0] - 2026-12-17

### Added
- **Cross-Subscription Multi-Airport Aggregation (`多机场聚合`)**:
  - Reuse other local subscriptions already imported in Clash Verge Rev (`type: file`) without exposing subscription URLs in scripts.
  - Support adding external HTTP subscription URLs (`type: http`) with automatic 24-hour background refresh.
  - Automatic customizable node prefix (`【Airport】 `) and info-node `exclude-filter` so different Chrome profiles can pick nodes from different subscriptions simultaneously without name collisions.
  - Added `config/extra-providers.example.json` and ignored `config/extra-providers.json` in `.gitignore`.
- **Automatic `dialer-proxy` Chain Resolution**:
  - Automatically detects `dialer-proxy` proxy chains inside aggregated local subscriptions (supporting both single transit nodes and `url-test` / `select` transit groups).
  - Generates a preprocessed provider file under `proxy_providers/` (leaving the original subscription untouched) and registers `hidden: true` helper groups via `EXTRA_HELPER_GROUPS_AUTO` so chained landing/residential nodes work cleanly with zero UI clutter.
- **Seamless `v1.0.0 -> v1.1.0` Script Upgrade**:
  - Both `install.ps1` and `ChromeNodeLauncher.ps1` automatically detect older `Script.js` files missing v1.1 sync markers, create a backup, and upgrade while preserving existing `CHROME_PROFILES` and `EXTRA_PROXIES`.

### Fixed
- **Robust YAML Proxy-Name Parser**: Upgraded `Read-ProxyNamesFromYamlFile` to parse block-style YAML where `type:` precedes `name:`, inline flow-style `{ ... }` entries, quoted names with brackets/special characters, and inline comments—preventing false `REJECT` warnings on cross-subscription nodes.
- **Header Subtitle Clipping**: Improved main window width (`930px`) and added `TextTrimming="CharacterEllipsis"` on the header status bar.

## [1.0.0] - 2026-12-14

### Added
- Initial public release of **Chrome Clash Isolator**.
- Strict single-profile enforcement (`chrome.exe == 0`) with graceful close helper and 0ms kernel-level `--proxy-server` + WebRTC/QUIC leak hardening.
- Clash Verge Rev (Mihomo) Global Extend Script template with pinned `🌐 Chrome-*` groups, local `17801+` listeners, `REJECT` fail-closed default, and per-profile `global` / `rule` mode switching.
- One-click scan/enroll existing Chrome profiles, anti-risk-control blank profile pre-creation, custom aliases & notes persistence, ZeroOmega `.bak` generation with live port-lock verification, and direct domestic Guest Mode.
- One-click `install.ps1` / `uninstall.ps1` scripts and bilingual READMEs.
