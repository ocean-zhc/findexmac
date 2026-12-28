# Findex（寻迹）项目规则

## 仓库结构
- `core/`：macOS 桌面主应用（Swift Package `FindexCore`，含 `FindexKit` / `FindexApp` / `findex-engine`）与 Liquid Glass Tauri 壳（`core/shell/`），构建脚本为 `core/build.sh` 与 `core/scripts/package-macos-shell.sh`，产物输出至 `core/build.noindex/`。
- `indexer/`：配套 Rust 全盘文件名与正文 Trigram 检索引擎（`findex-index`）。

## 工作与安全约定
- macOS 源码可用构建仅使用 ad-hoc 签名，不做 Developer ID 签名与公证；严禁将本地签名标识、证书信息或临时构建产物提交到 Git。
- UI 改造遵循原生 macOS 视觉与交互规范；修改构建或打包脚本后，在 `core/` 内验证编译与产物路径。
- 默认分支为 `main`；未经明确要求，不擅自推送远端或发布新 tag。
