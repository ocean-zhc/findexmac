<p align="center">
  <img src="docs/findex-icon.png" width="84" alt="Findex 图标" />
</p>

<h1 align="center">Findex（寻迹）</h1>

<p align="center">
  <strong>100% 免费开源本地文件搜索应用（macOS）</strong>，结合 EmbeddingGemma 2 多模态语义与 Rust 0.12 ms 全盘索引，支持照片、截图 OCR、PDF、音视频与代码离线检索。
</p>

<p align="center">
  <a href="https://findexmac.com/"><strong>macOS 官网：findexmac.com</strong></a> ·
  <a href="https://findexmac.com/win"><strong>Windows 官网：findexmac.com/win</strong></a> ·
  <a href="https://github.com/ocean-zhc/findexwin">Windows 开源仓库</a> ·
  <a href="LICENSE">MIT License</a>
</p>

<p align="center">
  <strong>永久免费 · MIT 开源 · 无试用期、无付费墙、无激活码 · 完全本地离线</strong>（原付费结账与授权校验已永久锁定关闭）
</p>

<p align="center">
  <img src="docs/window-results-dark.png" width="800" alt="Findex macOS Liquid Glass 深色搜索窗口，融合文件名、正文与多模态语义结果" />
</p>

## 官网与开源仓库

- **macOS 官网**：[https://findexmac.com/](https://findexmac.com/)
- **Windows 官网**：[https://findexmac.com/win](https://findexmac.com/win)
- **macOS 仓库**：[https://github.com/ocean-zhc/findexmac](https://github.com/ocean-zhc/findexmac)
- **Windows 仓库**：[https://github.com/ocean-zhc/findexwin](https://github.com/ocean-zhc/findexwin)
- **开源协议**：[MIT License](LICENSE)（所有功能永久免费开放，不设试用期限，无需注册账号或输入密钥）

## 核心能力

- **双引擎融合检索**：本地 8-bit Metal 推理的 EmbeddingGemma 2（740M 参数，768 维跨模态向量）结合 Rust `findex-index` 全盘索引（`getattrlistbulk` + `FSEvents`，文件名匹配约 0.12 ms、正文索引毫秒响应），通过 RRF（`k=60`）合并排序。
- **多模态与精确查找并轨**：可用自然语言检索照片画面、截图（Apple Vision OCR）、PDF 页面、音频播客与视频片段，也支持文件名拼写容错、正则、符号定义、Git 状态与查询语法过滤。
- **原生 macOS 体验**：支持 `⇧⌘Space` 全局悬浮搜索面板、主搜索窗、菜单栏状态托盘与 Liquid Glass 深浅双主题；支持快速预览与定位跳转（PDF 页码、音视频时间点、代码行号）。
- **完全离线与隐私优先**：索引、OCR、多模态向量推理与检索全部在本机完成，不上传文件内容，无付费校验联网，默认禁用后台自动更新。

## 仓库结构

| 目录 / 文件 | 说明 |
| --- | --- |
| `core/` | Swift 多模态语义引擎（`FindexKit` / `findex-engine`）、原生 macOS 界面（`FindexApp`）与 Liquid Glass Tauri 壳（`core/shell/`），含构建与打包脚本。 |
| `indexer/` | Rust 全盘文件名与正文 Trigram 检索引擎（`findex-index` CLI、守护进程与 MCP 接口）。 |
| `promo-video/` | 基于 Remotion 的 4K 产品宣传片工程与分镜规范（`DESIGN-SPEC.md`）。 |
| `AGENTS.md` / `CLAUDE.md` | 仓库级协作与安全约定。 |

## macOS 安装说明（未公证 / 无开发者签名）

开源构建的 macOS `.dmg` 仅做 Apple Silicon 运行所需的本地 ad-hoc 签名，**未进行 Apple Developer ID 签名与公证**。首次从下载的 DMG 拖入 `/Applications` 后，若系统弹出“已损坏”或“无法验证开发者”，请在终端执行一次以下命令清除隔离属性：

```bash
xattr -cr /Applications/Findex.app
```

## 本地构建与开发

### 1. 桌面应用（Liquid Glass Tauri DMG，未公证）

- **环境要求**：macOS 14+（推荐 Apple Silicon）、Xcode / Command Line Tools、Rust + Cargo、Node.js + pnpm、CMake。
- **一键构建并打包 DMG**：产物输出至 `core/build.noindex/release/Findex-<version>-<arch>.dmg`（ad-hoc 签名，未公证）：

```bash
./core/scripts/package-macos-shell.sh
```

- **仅构建 Swift 原生应用**：产物输出至 `core/build.noindex/Findex.app`。首次构建会自动拉取 `llama.cpp` 并应用 `core/scripts/llama.cpp-no-logits.patch`。

```bash
./core/build.sh
```

### 2. Rust 全盘检索引擎 `indexer/`

```bash
cargo build --manifest-path indexer/Cargo.toml --release --locked
```

国内环境可通过 `FINDEX_CARGO_MIRROR=rsproxy` 使用镜像，详见 [core/scripts/build-indexer.sh](core/scripts/build-indexer.sh)。

### 3. 4K 宣传片 `promo-video/`

```bash
cd promo-video && npm install
npm run studio       # 预览 Studio
npm run build:4k     # 渲染 4K 成品（输出至 promo-video/out/，已忽略不入库）
```

## 隐私与本地敏感配置

| 路径 | 说明 |
| --- | --- |
| `core/Vendor/`、`core/.dev/` | `llama.cpp` 源码编译产物与 EmbeddingGemma 2 本地模型（首次构建或运行时自动准备）。 |
| `core/build.noindex/`、`indexer/target/`、`promo-video/out/` | 本地构建、打包与视频渲染产物，均已加入 `.gitignore`。 |

## 请我喝杯咖啡 ☕

Findex 坚持以 MIT 协议完全免费开源，所有功能永久免费、无试用期、无付费墙。如果它帮你找回过重要文件、省下了不少时间，欢迎点个 **Star ⭐**，或者自愿请作者喝杯咖啡，支持 macOS 与 Windows 双端持续维护与迭代：

<table>
  <tr>
    <td align="center">
      <img src="docs/donate-wechat.jpg" width="220" alt="微信赞赏码（zseawin）" /><br />
      <strong>微信赞赏（WeChat Pay）</strong>
    </td>
    <td align="center">
      <img src="docs/donate-alipay.jpg" width="220" alt="支付宝赞赏码（ocean）" /><br />
      <strong>支付宝（Alipay）</strong>
    </td>
  </tr>
</table>

> 完全自愿 · 无论是否赞赏，都享有完全一致的全部功能。

## 许可证与致谢

本项目以 [MIT License](LICENSE) 开源，永久免费使用。

- 本地多模态向量推理使用 [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp) 与 Google DeepMind 的 EmbeddingGemma 2（Apache 2.0）。
- 完整第三方许可证声明见 [core/Resources/Acknowledgements.txt](core/Resources/Acknowledgements.txt)。
