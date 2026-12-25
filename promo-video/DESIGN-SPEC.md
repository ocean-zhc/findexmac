# Findex（寻迹）4K 宣传片设计规范（DESIGN-SPEC）

## 1. 产品简报
- **产品**：Findex（寻迹），面向 macOS（Apple Silicon 优先）的本地多模态极速文件搜索工具。
- **双引擎架构**：EmbeddingGemma 2（740M 参数，8-bit Metal 本地推理，768 维多模态语义向量）+ Rust Disk Index（`getattrlistbulk` + `FSEvents`，M4 实测 `0.12 ms` 文件名搜索、`0.33 ms` 首页 grep、`184,210` 文件级实时索引），通过 RRF（`k=60`）融合排序。
- **核心产品面**：主搜索窗（统一顶栏 + 9 分类栏 + 筛选气泡 + PreviewDetail 预览 + 索引状态气泡）、`⇧⌘Space` 全局悬浮快捷面板、菜单栏模块托盘、设置页，支持 Liquid Glass 深色与浅色双主题。
- **目标用途**：作为 Findex 官网（`website/`）首屏 `#demo` 的 4K 宣传片，替代原实时 iframe 演示；同时导出无 BGM 纯 SFX 版便于二次剪辑。
- **规格**：1920×1080 逻辑画布，渲染时通过 `--scale=2` 直出真 **4K（3840×2160 @ 30fps）**，总时长 **1060 帧（35.33 秒）**。

## 2. 需求-执行对照表
| 需求 | 执行方案 |
|---|---|
| `video-shotcraft` 自主自由创作 | 按本规范自主完成 Stage 0 至 Stage 7 全流程，独立审片子代理验收 |
| 4K 宣传片 | 逻辑 1080p（兼容 `PageCam2D` 与 `workbench/`）+ `--scale=2` 真 `3840×2160` 渲染 + `2x`/`4x` 真实 UI 纹理 |
| 官网替换首屏演示 | `website/src/components/HeroDemo.tsx` 以 Night Glass `<video>` 播放器 + 7 章节条替代 `#demo` iframe；下方 Feature Splits 真实截图保留 |
| 真实产品画面 | 采集自 `website/public/live-app/`（由 `core/shell/frontend/` 构建），不改动 `core/` 与 `indexer/` 源码 |
| BGM + 纯 SFX 双版 | `bgm` inputProp 控制，同源输出 `findex-promo-4k.mp4` 与 `findex-promo-4k-nobgm.mp4` |
| Freesound 现找 SFX | 通过 `sfx-source.py` 下载到 `public/audio/sfx/`，保留 manifest 与 credits |
| 禁用 U+2014 破折号 | 全部文案、字幕、规范与界面文本均使用逗号、冒号、中点 `·` 或句号 |

## 3. 数据卫生策略（D1–D5）
采集服务在内存中清洗 `website/public/live-app/assets/index-*.js` 的 4 处 mock 测试字符串（不修改源文件）：
- `docker easyconnect` → `compute_rrf_score`
- `nobgm` → `Liquid Glass`
- `person` → `Q4 architecture`
- `07SiYuan/...network-asset-...png` → `/Users/demo/Design/Liquid-Glass-Tokens.fig`（名称 `Liquid-Glass-Tokens.fig`，目录 `~/Design`）

全片只使用干净的公开展示数据：`Q4-Architecture-Review.pdf`（p. 4）、`session.rs`（第 142 行 `compute_rrf_score`）、`Screen Shot Liquid Glass UI.png`、`demo-keynote-clip.mp4`（`0:42`）、`Liquid-Glass-Tokens.fig`，以及基准数据 `184,210 个文件名 · 19,850 个文本文件 · 0.12 ms`。

## 4. 视觉系统（Deep Liquid Glass / Night Glass）
- **舞台底色渐变**：`#0f1422`（Findex 真机深色画布）→ `#0b0d18` → `#06070d`（衔接官网 `#0C0B14`）
- **主强调色**：`#0a84ff`（macOS Liquid Glass 蓝，聚焦环 / ripple / 关键标注）
- **辅助品牌光**：`#a897f3` / `#6b56dc`（官网 Night Glass 紫靛色，占画面光斑 ≤ 10%）
- **浅色对照面**：`#f2f5fb`（真机浅色 Liquid Glass 画布，仅用于 S06 明暗扫切）
- **文字色阶**：主文字 `#f2f5ff`、次级文字 `#a9b4d0`、弱提示 `#7a87a6`
- **字体**：
  - Display / 正文：`-apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", sans-serif`
  - 等宽代码 / 数字：`"SF Mono", "JetBrains Mono", Menlo, monospace`
- **动效能量轴**：中低频精准工程感。主缓动 `cubic-bezier(0.16, 1, 0.3, 1)`，无手持抖动（Q3），无批量扫光（Q4），所有粒子/噪点采用确定性伪随机函数（无 `Math.random()` / `Date.now()`）。
- **字号底线（Q11，1080p 逻辑画布，4K 输出时乘 2）**：主标题 `84–116px`，叙事字幕 `56–60px`，辅助标签 / URL `32–42px`。

## 5. 分镜与时间线表（单一事实源 `SHOTS`，30fps，共 1060f / 35.33s）
| 镜号 | 组件 | 帧区间 | 时长 | 镜头卡文法 | 核心内容与字幕 |
|---|---|---|---|---|---|
| S01 | `S01HeroPill` | `0..135` | 4.50s | `glass-pill-dictation-typing` + `letterspace-materialize` | Findex 图标与 `Findex 寻迹` 字距收拢显影（稳停 ≥ 90f）；中央 Liquid Glass 胶囊展示 `⇧⌘Space` 与键入 `compute_rrf_score`；底部 `58px` 字幕与 `34px` 双引擎副标。 |
| S02 | `S02Spotlight` | `135..275` | 4.67s | `spotlight-hero-card` | 真实 `findex-results-dark.png` 满幅开场（稳停 22f），2.5D `PageCam2D` 平滑推镜偏转（`rotY: 14°`, `zoom: 1.48`），背景虚化压暗 78%，`card-session-4x.png` 沿 Z 轴浮起 + 单次 `Sheen` + `RRF k=60 · 第 142 行定义`；底部 `56px` 字幕，落定稳停 36f。 |
| S03 | `S03TitleSpeed` | `275..350` | 2.50s | `paper-title-card`（暗色改皮 + `DigitRoll`） | 深蓝黑径向光场，逐词压印：`语义理解，` / `与 0.12 ms 全盘极速并轨。`（`0.12 ms` 高亮 `#a897f3`），下划线展开，`DigitRoll` 滚出 `184,210` + `个全盘文件实时索引 · 零云端上传`（`34px`），落定稳停 37f。 |
| S04 | `S04TypeFilter` | `350..470` | 4.00s | `type-and-filter` + `FlashCut` | 空底板（透明文字保留原生玻璃渐变）+ 5 张真实行裁片；镜头贴近搜索框（`zoom: 1.72`），蓝光环亮起，键入 `compute_rrf`，呼吸拉开全景 `zoom: 1.0`，非目标行退场，`session.rs` 带纵向 `SpeedBlur` 滑至首行；指针弧线点击（双圈 ripple），推进交棒叠 10f 冷白蓝 `FlashCut`。 |
| S05 | `S05DetailEmbed` | `470..615` | 4.83s | `row-embed` | 真实暗色主窗底板，依次将真实裁片（右侧 `PreviewDetail`、完整未裁切筛选气泡、左侧下方 `DiskIndex` 索引状态气泡）带柔和接触影落位并稳停 39f；底部 `56px` 字幕 `预览、筛选与 18 万级索引，同屏即达`。 |
| S06 | `S06ThemeSweep` | `615..735` | 4.00s | `theme-switch-moves` (`theme-sweep-toggle`) | 单一 `Stage` 叠放同构浅色与深色结果页；同源推导斜切光带与 `clipPath` 零错位扫切入深色；完成后紧贴裁切的 `findex-tray-dark.png` 托盘滑入停靠稳停 30f；底部 `56px` 字幕 `Liquid Glass，明暗随心切换`。 |
| S07 | `S07Converge` | `735..875` | 4.67s | `bezier-source-converge-merge`（暗色改皮） | 4 张 `510px` 模态源卡（文件名 `32px` ≥ Q11）自四角沿二次贝塞尔轨迹汇入中央 `findex-icon.png`；汇合瞬间单圈光环扩散，显现 `EmbeddingGemma 2 · Rust Disk Index`（`64px`）与 `Apple Metal 本地运行 · 隐私不离本机`（`36px`），稳停 ≥ 34f。 |
| S08 | `S08LaunchFinale` | `875..1060` | 6.17s | `outro-group-photo-launch`（暗色改皮） | 暗色 Night Glass 舞台 + `Dust`；主窗、悬浮面板、菜单栏托盘、设置页 4 块真实表面带方向性 `SpeedBlur` 从四面飞入稳停展示，随后微压暗景深，中央升起 `findex-icon.png`（`108×108`）+ `Findex 寻迹`（`98px`）+ `Mac 上的本地多模态极速搜索`（`44px`）+ `findex.app · Apple Silicon`（`34px`），**末尾全稳停 ≥ 43f**。 |

## 6. 官网章节映射（`HeroDemo.tsx`）
| 章节 | 时间点 | 对应镜头 |
|---|---|---|
| 唤起 | `0.0s` | S01 |
| 多模态焦点 | `4.5s` | S02 |
| 实时过滤 | `11.7s` | S04 |
| 预览与筛选 | `15.7s` | S05 |
| 明暗切换 | `20.5s` | S06 |
| 本地融合 | `24.5s` | S07 |
| 全貌收官 | `29.2s` | S08 |

## 7. 音频设计脚本（Stage 6 实采与校准）
- **BGM**：`house-vibez.mp3`（Lily J，Mixkit Stock Music Free License，免署名可商用），前 15f 淡入、主体音量 `0.18`、末尾 45f 淡出至 `0`。无 BGM 版通过 `{"bgm": false}` 完全剔除。
- **SFX（Freesound 现找，CC0 优先）**：
  - 键入轻击（S01、S04）
  - 柔和 UI 点击（S04 点击确认、S06 切主题）
  - 空气感短 whoosh（S02 推镜、S06 横扫、S08 四面飞入）
  - 克制低频落座 thud（S05 气泡落槽、S08 表面落位）
  - 通透汇合 chime / swell（S07 汇聚瞬间、S08 品牌定格）
  - 转场闪光轻 accent（S04 → S05 `FlashCut`）
- **声画对齐**：全部 SFX 由 `SHOTS.<key>.from + localCueF` 减去文件真实 `PEAK_F` 与实测 `OUTPUT_AUDIO_OFFSET_F` 计算落点，渲后交叉相关验证残差 ≤ `0.5f`。

## 8. 自检清单（Q1–Q11 / R1–R4）
- **R1**：S01 与 S08 品牌字标均稳停 ≥ 30f；S08 尾帧静置 48f。
- **R2**：无连续重复镜头文法，各镜动作有明显节奏与景别交替。
- **R3**：全部文案精简短促，无整段说明堆砌。
- **R4 / Q3**：零镜头抖动、零逐拍整画缩放脉冲。
- **Q1 / Q2**：全部 `PageCam2D` / `zoom` 采用布局级缩放与 `2x`/`4x` 纹理，保障 4K 锐度。
- **Q4**：全片仅在 S02 主角浮起时使用单次 `Sheen`，禁止批量扫光。
- **Q11**：字幕 `56–60px`、辅助文字与 URL `32–42px`（4K 下有效高度翻倍）。
