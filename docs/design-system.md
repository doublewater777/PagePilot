# PagePilot Design System (设计系统)

PagePilot 3.0 起采用 **Painted Study（手绘书房）** 与 **Darkroom OLED（暗房纯黑遥控）** 双场景视觉体系，围绕四个核心设计关键词——**静谧、流畅、领航、纯粹**——构建全平台（iPhone / iPad / Mac Catalyst / Apple Watch）的统一体验。

---

## 1. 两大视觉场景

### 1.1 Painted Study（主界面：书房 / 书库 / 翻页 / 印记 / 付费墙）
以“亮着台灯的木书房”为基调，通过手绘画布（`PaintedReader`、`PaintedTab`、`PaintedPage`、`PaintedScene`，见 `Sources/Common/PaintedScreen.swift`）自然过渡到温暖的纸面内容区：
- **四主标签结构**：书房（Desk）、书库（Public Library，仅合规地区按 Storefront 白名单显示）、翻页（Page Turn）、印记（Journal），设置与 Pro 状态收纳在书房的设置抽屉（`MeView`）。
- **iPad 与宽屏自适应**：当容器宽度达到横屏宽幅阈值时，自动从上下堆叠切换为左右分栏（左侧画作、右侧纸面内容，内容最大宽度受 `PaintedLayout.pageWidth` 约束，避免文字在宽屏上无限拉宽）。
- **模式联动插画**：翻页标签页与翻页玩法指南顶部的画作根据当前交互模式（暗房盲按 vs 经典双按钮）平滑切换，并在暗房盲按画作的设备屏幕区域叠加透视对齐的矢量手势提示（`BlindPaintingScreenOverlay`：暖象牙色 `>` + 轻微向下运动轨迹箭头，完整遵循 `accessibilityReduceMotion`）。

### 1.2 Darkroom OLED（夜间遥控：Apple Watch & iPhone 遥控面板）
专为卧床/暗光阅读打造，消除刺眼白光与多余界面噪音：
- **纯黑 `#000000` 画布**：OLED 零发光背景，无常驻炫光圆环或进度条干扰；iPhone 端支持一键调至最低亮度（不遮挡退出入口，退出时自动恢复原亮度）。
- **低噪微反馈**：默认暗房盲按模式（轻点任意处 0ms 翻下一页，下滑/右滑回上一页）只在翻页瞬间给出方向脉冲与轻触觉反馈；连续静置 5 分钟进入「护签保护」（防翻身误触），12 分钟后交还系统自动锁屏。
- **经典双按钮随时切换**：支持界面内一键在「暗房盲按」与「经典双按钮」之间切换。

---

## 2. 色彩规范 (Color Palette)

色彩令牌定义于 `Sources/Common/AppColors.swift`：

### 2.1 纸面、墨色与高对比度适配
| 语义令牌 | 浅色模式 (Light) | 深色模式 (Dark) | 用途 |
| :--- | :--- | :--- | :--- |
| **`AppColors.paper`** (`AppLaunchBackground`) | 暖纸白（Asset Catalog） | 深书房暗色（Asset Catalog） | 主界面与纸面容器背景 |
| **`AppColors.cardBackground`** | `#FFFFFF` | `#1A1C20` | 纸面卡片与信息面板 |
| **`AppColors.primaryButtonFill`** | `#141518`（墨黑） | `white(0.94)`（纸白） | 主行动按钮填充（高对比度模式下退回纯黑/纯白） |
| **`AppColors.primaryButtonForeground`** | `#FFFFFF` | `white(0.08)` | 主行动按钮文字 |
| **`AppColors.primaryText` / `secondaryText`** | `.label` / `.secondaryLabel` | `.label` / `.secondaryLabel` | 正文与辅助说明 |

### 2.2 品牌强调色与阅读器主题
- **领航蓝（Action Fill / Accent）**：`#356BEF`（RGB `53, 107, 239`），与 `#1E4EBE` 组成 `AppColors.binding` / `AppColors.accentGradient` 书脊渐变，用于高亮交互、已连接设备指示与关键进度。
- **流畅绿（Accent Teal）**：浅色 `rgb(19, 107, 97)` / 深色 `rgb(87, 199, 176)`（高对比度自动切换黑/白），用于阅读连续打卡与正向状态。
- **阅读器内置主题**：
  - 纸张（Sepia）：背景 `#F4ECD8`，文字 `#433422`
  - 暗夜（Dark）：背景 `#121316`，文字 `#EBEDF2`

---

## 3. 字体与排版规范 (Typography)

- **展示大标题（`Font.serifTitle(size:weight:)`）**：
  - 简体中文使用内置精简宋体 **`PagePilotSong-ExtraBold`**（由 `scripts/make-title-font.py` 生成字形子集，新增中文大标题文案时需同步加入脚本字表并通过 `OnboardingFlowTests.testChineseTitlesUseTheBundledSongFace` 校验）。
  - 英文及拉丁语系使用系统衬线体 `.system(size:weight:design: .serif)`。
- **界面与数据字体**：SF Pro Display / SF Pro Text；阅读时长与倒计时使用等宽数字 `.monospacedDigit()`，防止数字跳动。
- **正文阅读字体**：由用户在阅读器内按书籍独立配置（宋体 / 仿宋 / 系统无衬线 / 衬线等）。
- **无障碍与动态字号**：遵循 Dynamic Type（关键纸面区域使用 `@ScaledMetric` 并设合理上限如 `.accessibility3`，保证无裁切、不遮挡操作按钮）。

---

## 4. 小组件与实时活动 (Widgets & Live Activity)

定义于 `ReadingLiveActivity/ReadingLiveActivityWidget.swift`：
- **Editorial Paper Widgets（编辑纸张风格小组件）**：包含今日阅读（`PagePilotTodayReadingWidget`）、继续阅读（`PagePilotShelfContinueWidget`）与书摘（`PagePilotQuoteWidget`），保持暖纸张留白、衬线书名与低噪视觉层级。
- **Quiet Ring Live Activity（静谧圆环实时活动）**：锁屏、灵动岛与 Apple Watch Smart Stack 统一采用安静克制的进度圆环与书名展示，不喧宾夺主。

---

## 5. 形状、动效与触觉反馈 (Shapes, Motion & Haptics)

- **连续圆角**：大卡片 `16pt`（`AppColors.cardCornerRadius`），按钮与胶囊控件 `12pt`–`14pt` 或 `.capsule`，均使用 `.continuous` 曲率。
- **物理阻尼动效**：状态切换优先使用弹性过渡（如 `.spring(response: 0.35, dampingFraction: 0.8)`）或克制淡入淡出（`0.22s–0.35s`）；所有持续微动效（如盲按向下滑动引导箭头）必须响应 `@Environment(\.accessibilityReduceMotion)`，开启「减弱动态效果」时自动退回静态清晰图标。
- **卷纸翻页**：分页 EPUB 卷纸翻页在卷页起手即刻渲染目标页内容（无需等待动画结束再切换）。
- **触觉反馈**：
  - Watch / iPhone 盲按翻页发出或进入回退预备态时提供清晰区分方向的轻触觉；
  - 书签护签激活与目标达成采用低干扰系统触觉提示。
