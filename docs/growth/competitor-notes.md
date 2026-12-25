# PagePilot 竞品定价与产品观察笔记

> 记录日期：2026-12-25

## 1. Top 3 直接阅读器竞品定价墙（美区 App Store）

| 竞品 | 定位 | 月订 / 年订 | 买断 | 免费限制 | 试用 |
|---|---|---|---|---|---|
| **BookFusion** | 跨端 EPUB/PDF 云同步阅读器 | $1.99–$9.99 / $18.99–$95.99（按 5/20/100 GB 三档） | 无 | 云同步上限 10 本、3 台设备、3 个书架、每月 5 篇网页文章 | 无独立限时试用 |
| **Yomu EBook Reader** | 苹果生态原生 iCloud 阅读器 | 无（纯买断） | $7.99（标准 Pro，含家庭共享）/ $12.99（支持版） | 书架上限 10 本、无 iCloud 同步、含广告 | 无独立限时试用 |
| **Voice Dream Reader** | 高客单价 EPUB/PDF + 朗读 | $4.99–$14.99 / $39.99–$79.99（macOS 另计） | 新用户无买断 | 免费版受限，完整导入与高级朗读需订阅 | 7 天免费试用 |

## 2. 细分竞品重点记录：**eMote**（高评分）

- **产品形态**：把 iPhone / iPad / Apple Watch 变成外部蓝牙墨水屏硬件（Kobo、Boox、支持远程翻页协议的新版 Kindle）的蓝牙遥控翻页器。
- **定价**：核心翻页功能免费 + 可选打赏（Tip Jar）。
- **高评分原因 & 值得借鉴的体验细节**：
  1. **Apple Watch 双指互点（Double Pinch / `handGestureShortcut(.primaryAction)`）**单手免触翻页。
  2. 蓝牙重连体验与睡眠唤醒后的快速恢复。
- **差异与后续评估**：
  - eMote 只能控外部蓝牙墨水屏硬件，受 iOS 沙盒限制同样无法控 Apple Books / 微信读书等第三方 iOS App；纯工具形态难做订阅 LTV。
  - **优先级**：不跟风做表冠灵敏度三档调节（非真实刚需）；后续可按需评估 Watch 双指互点翻页，「BLE 遥控 Kobo/Boox/Kindle」列为中长期备选。

## 3. App Store 搜索转化基线（2026-11-24 ~ 2026-12-23）

- **全搜索来源**：展示 `85,464`（独立 `69,858`）→ 产品页浏览 `2,435`（CTR `2.85%`）→ 首次下载 `565`（展示→下载 `0.66%`；浏览→下载 `23.20%`）。
- **分设备核心发现**：
  - **iPhone**：展示 `44,373` → 浏览 `1,956`（CTR `4.41%`）→ 首次下载 `450`（`1.01%`）
  - **iPad**：展示 `14,678` → 浏览 `372`（CTR `2.53%`）→ 首次下载 `105`（`0.72%`）
  - **Desktop（Mac）**：展示 `26,395`（占 31%）→ 浏览 `107`（CTR `0.41%`）→ 首次下载 `10`（`0.04%`）——主要分母稀释项。
- **结论**：非 `PagePilot.ai` 同名站点错配（中美欧 CTR 一致），首要杠杆是按端拆分评估 + 用 PPO 优化 iPhone/iPad 搜索列表前 3 张截图与副标题，拉高展示→点击率。

## 4. 线上商店截图体检待办（下周 3.0.3 / PPO 一并处理）

1. **首屏顺序重排（PPO 测试）**：把「手绘静谧书房（EPUB · PDF · TXT）」从图 2 提到图 1，「Apple Watch 隔空翻页」放图 2，「PDF 护眼高亮 + iCloud 同步」放图 3。
2. **Mac 截图修复**：将 Mac 双栏书房提到图 1；修复旧图 1 底部白底溢出穿帮与文案误写 `flip iPhone & iPad` / Watch 显示 `iPad · 73%` 的问题。
3. **iPhone 细节修复**：修复英文图 1 绿色书签压住 `Hands-Free Awake` 末尾字母；修复图 2 书架进度文字被底部 TabBar 裁切半截；同步更新 3.0.3 新版暗房盲按与暖纸明信片素材。



---

## 2026-12-25 竞品与长尾词深挖（ShipFast Radar 实时 SERP + Apple Ads 官方 SP）

### 一、五大高性价比蓝海长尾（PagePilot 3.0.3 现有能力 100% 直接覆盖！）

| 市场 | 长尾关键词 | 官方 SP / 实时难度 | 头部竞品与定价（实测） | PagePilot 覆盖度 | 建议打法 |
|---|---|---|---|---|---|
| US | `epub to audiobook` | 难度 **17 (Easy)** | Top 4 仅 0–1 条评论；#5 ElevenReader ($99/yr) | **100% 已覆盖**（刚上线自定义 OpenAI/Fish/Kokoro TTS） | **最高优先级**！进美区副标题/关键词 + 建 CPP |
| US | `pdf reader highlight` | 难度 **18 (Easy)** | #1 0 评 ($39.99/yr)，#2 Highlights 1635 评 ($29.99/yr) | **100% 已覆盖**（PDF 划线 + 扫描件 OCR + MD/CSV/JSON 导出） | 放进美区关键词 + 截图突出 PDF 标注与导出 |
| US | `page turner` | 难度 **22 (Easy)** | #1 Pageturner 仅 32 评 ($7.99)，#6 eMote 20 评 | **100% 已覆盖**（Watch/iPhone/蓝牙/音量键全方式） | 核心差异化护城河词，继续巩固 Top 3 |
| US | `text to speech reader` / `read aloud pdf` | `text to speech` 官方 **SP=58(US)/52(GB)/49(DE)**；长尾难度 **34–36** | Speechify ($139.99/yr)，#2 仅 3 评，#3 Narrata 0 评 ($29.99/yr) | **100% 已覆盖**（EPUB/PDF/TXT 朗读 + 自定义 AI TTS） | 重点覆盖 `text to speech`, `read aloud`, `audio`, `pdf` 组合 |
| CN | `webdav阅读器` / `epub阅读器` | 难度 **26 / 35 (Easy)** | `webdav阅读器` Top5 仅 9–412 评；对比 `电子书阅读器` 难度 79 | **100% 已覆盖**（已支持 WebDAV + 本地 EPUB/PDF/TXT） | 中文区关键词必放 `webdav`, `epub阅读器`, `本地离线` |

### 二、头部竞品定价锚点（实测 L5 IAP）
- **US TTS / 听书赛道**：Speechify `$139.99–$159.99/yr`、ElevenReader `$99/yr`、Voice Dream `$79.99/yr`、NaturalReader `$9.99–$20.90/mo`、Narrata `$29.99/yr`
- **US Reading Tracker 赛道**（难度 81 堡垒，仅做长尾带量不硬刚）：Margins `$59.99/yr`、Fable `$49.99/yr`、StoryGraph `$49.99/yr`、Bookly `$29.99/yr`
- **CN 本地阅读器赛道**（`本地阅读器` 难度 66、`txt阅读器` 难度 64）：极简阅读器 `¥68` 买断（1.79 万评）、山丘阅读 `¥88` 买断（3.46 万评）、格物阅读 `¥168` 终身 / `¥3.8/月`

### 三、下一版可直接抄用的关键词字段建议（100 字符内无重复）
- **en-US Keywords 建议**：`epub,pdf,txt,audiobook,read aloud,text to speech,tts,page turner,highlight,notes,obsidian,webdav,watch`
- **zh-Hans Keywords 建议**：`epub阅读器,webdav阅读器,本地阅读器,txt,pdf,听书,自定义tts,语音朗读,隔空翻页,手表翻页,书摘导出,离线电子书`
