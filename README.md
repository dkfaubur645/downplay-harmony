# DownPlay HarmonyOS

HarmonyOS 原生视频下载与本地弹幕播放客户端，采用 ArkUI / ArkTS 与 NAPI C++ 音视频混流器（`libdownplaymux`）构建，面向 HarmonyOS 真机自用与本地离线播放。

配套 Windows 融合版仓库：[`wonderhate/downplay-fusion`](https://github.com/wonderhate/downplay-fusion)。

## 功能概览

- **多站点解析与下载**：支持 B 站、抖音、快手、小红书（含 `rednote.com` 重定向与 `rednotecdn.com` 媒体域名）、微博、X 等 6 站链接解析、画质选择与后台下载队列（不包含 YouTube 下载）。
- **B 站扫码登录与清晰度解锁**：内置扫码登录流程以获取更高画质（如 1080P / 4K）；小红书支持在内置 ArkWeb 网页登录后重试解析。
- **原生混流与离线播放**：集成 `entry/src/main/cpp`（`libdownplaymux`）处理音视频合流，支持本地离线播放与 B 站弹幕展示。
- **明暗主题与自适应布局**：跟随系统深浅色切换，适配单列与宽屏视图。

## 目录结构

- `AppScope/`：应用配置、颜色主题资源与 SVG 图标。
- `entry/src/main/ets/`：ArkTS 主逻辑（`Model.ets`、`Sources.ets`、`Queue.ets`、`Login.ets`、`Qr.ets`、`Player.ets`、`pages/Index.ets`）。
- `entry/src/main/cpp/`：NAPI C++ 原生混流器源码与类型声明（`libdownplaymux`）。
- `check.mjs`：离线契约与回归自检脚本。

## 下载与安装

前往 [Releases](https://github.com/wonderhate/downplay-harmony/releases/latest) 下载最新签名安装包（`DownPlay-Harmony-1.0.0-signed.hap`）。

- 应用独立运行，无需电脑端或自建后端。
- **未上架华为应用市场**，需在手机开启「开发者模式」后通过 `hdc` 或本地侧载安装：

```bash
hdc install -r DownPlay-Harmony-1.0.0-signed.hap
```

## 构建与校验

### 1. 运行离线校验

```bash
node check.mjs
```

预期输出：`DownPlay checks passed`。

### 2. 构建 HAP 安装包

使用 DevEco Studio 或 `hvigorw` 打开并构建本工程：

- 签名配置与证书文件（如 `*.p12`、`*.cer`、`*.p7b`、`*.csr` 及 `.sign/` 目录）仅保存在本地，已通过 `.gitignore` 严格排除，**不会也严禁提交到仓库**。
- 构建产物（`build/`、`*.hap`、`*.app`、`*.har`、`*.hsp`）与 IDE/CMake 缓存（`.hvigor/`、`.idea/`、`.cxx/`）同样已忽略。

## 许可证与上游署名（GPL-3.0）

本项目遵循 **GNU General Public License v3.0（GPL-3.0）** 发布，完整条款见根目录 [`LICENSE`](LICENSE)。

- 参考与致谢：
  - [`MoyerZhang-Claude/link-downloader`](https://github.com/MoyerZhang-Claude/link-downloader)（GPL-3.0）：界面设计风格与多站解析思路参考。
  - [`wonderhate/down-play`](https://github.com/wonderhate/down-play)（GPL-3.0）：DownPlay 品牌与弹幕播放理念来源。

本项目仅用于技术研究、学习与个人合法备份，请遵守相关平台规则及适用法律法规，严禁侵犯他人著作权或其他合法权益。
