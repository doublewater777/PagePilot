#!/usr/bin/env python3
"""Builds the PagePilot 3.0 official website ('The Painted Study') across all 5 locales.

Outputs:
  - docs/index.html           (Bilingual zh-CN / en root with auto language detection, WeChat guide & ICP filing)
  - docs/zh-Hans/index.html   (Simplified Chinese — strictly CN-compliant: zero Public Library / OPDS)
  - docs/en/index.html        (English — includes Free Classics Library & OPDS)
  - docs/de/index.html        (German — includes Free Classics Library & OPDS)
  - docs/fr/index.html        (French — includes Free Classics Library & OPDS)
  - docs/es/index.html        (Spanish — includes Free Classics Library & OPDS)
  - docs/site.css             (Shared 3.0 Painted Study stylesheet for localized legal pages)
  - docs/sitemap.xml          (Updated lastmod)
"""
from __future__ import annotations

import html
import json
import re
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
DOCS = REPO / "docs"
APP_STORE_URL = "https://apps.apple.com/app/pagepilot/id6760964443"
SITE_URL = "https://pagepilot.doublewaterapps.com"

COPY = {
    "zh-Hans": {
        "html_lang": "zh-CN",
        "og_locale": "zh_CN",
        "label": "简体中文",
        "short": "中文",
        "title": "PagePilot 3.0 — 手绘书房里的隔空翻页阅读器 (iPhone · iPad · Mac · Apple Watch)",
        "meta_desc": "PagePilot 3.0 将整座书房搬进画布：支持 Apple Watch 表冠与轻点翻页、iPhone 遥控 iPad 与 Mac、音量键与蓝牙翻页器、EPUB/PDF/TXT/WebDAV 导入、墙面阅读挂历与书摘明信片。",
        "meta_kw": "PagePilot, Apple Watch 翻页, 手表翻页, iPad 遥控翻页, EPUB 阅读器, PDF 阅读器, TXT 阅读器, WebDAV 阅读器, Wi-Fi 传书, 阅读统计, 书摘明信片",
        "nav": {"desk": "手绘书房", "turn": "五种翻页", "journal": "阅读印记", "mac": "Mac 版", "pro": "Pro 会员", "cta": "下载 App"},
        "theme_light": "纸本浅色",
        "theme_dark": "夜读暖光",
        "eyebrow": "PAGEPILOT 3.0 · 全新油画手绘书房",
        "h1": "一间画出来的书房，<br>抬腕就能<span>安静翻页</span>。",
        "lead": "把 iPhone 或 iPad 放在最舒服的距离——窝在被窝、靠在沙发或架在书立上。轻轻转动 Apple Watch 表冠，或用手机盲按遥控，连手指都不用伸出被窝。",
        "store_btn": "在 App Store 免费下载",
        "platforms": "支持 iPhone · iPad · Mac · Apple Watch",
        "try_cue": "点按手表体验翻页",
        "demo_book": "《安静的开始》",
        "demo_pages": [
            ("第一章 · 暖光书桌", "房间安静得能听见翻页的声音。台灯把暖光洒在木书立上，下一段文字静静等着你，从不催促。<br><br>好的阅读往往就是这样开始的——世界在窗外按它的节奏走，书页给你留出呼吸的角落。"),
            ("第二章 · 隔空翻页", "当目光落到本页最后一句，手腕上的 Apple Watch 只需轻轻一转或一点，下一页便悄然展开。<br><br>把 iPad 架在床头或桌面，iPhone 也能化身可调暗的夜间全屏遥控器，跨设备同步翻页。"),
            ("第三章 · 墙上岁月", "读过的每一天都会在墙上的木轴挂历落下一枚蓝墨圆点；打动你的句子，一键装裱成温润的书摘明信片。<br><br>书库默认保存在本地，开启 Pro 后可通过私有 iCloud 在多端无缝接续。"),
        ],
        "demo_progress": "第 {n} / 3 页 · 书桌试读",
        "triptych_title": "每一页，都是一幅安静的油画",
        "triptych_sub": "告别冰冷的工具感。3.0 用手绘笔触重塑了书桌、床头遥控与墙面阅读挂历。",
        "c1_title": "暖光木书立与藏书架",
        "c1_desc": "正在读的那本书稳稳立在书桌中央，新书整齐排在木层板上；翻开即接着上次那一行继续。",
        "c2_title": "五种方式，解放双手",
        "c2_desc": "无论躺着读、架着读还是通勤单手握持，总有一种最顺手的翻页姿势。",
        "ways": [
            ("⌚️", "Apple Watch", "旋转表冠或轻点表盘，iPhone / iPad / Mac 皆可翻页"),
            ("📱", "iPhone 全屏遥控", "大触控区盲按滑动，夜间一键压暗屏幕遥控 iPad 与 Mac"),
            ("🔉", "音量键静默翻页", "后台听歌播客也不改音量，单手握持轻松上下翻"),
            ("⌨️", "蓝牙翻页器与键盘", "兼容指环翻页器、蓝牙遥控器与外接键盘自定义按键"),
            ("⏳", "自适应自动翻页", "跟随你的阅读速度自动翻篇，支持睡前定时停翻"),
        ],
        "c3_title": "墙面阅读挂历与书摘明信片",
        "c3_desc": "手绘挂历用深浅墨点记下每日连读节奏；划线笔记随时生成纸本与夜色风格的书摘明信片。",
        "arrival_eyebrow": "本地优先 · 全格式书库",
        "arrival_title": "你珍藏的好书，轻松放上书桌",
        "arrival_desc": "原生支持 EPUB、PDF、TXT、Markdown、CBZ 漫画与有声书。无需注册任何账号，所有书籍默认安全存放在设备本地。",
        "arrival_img": "card-parcel.jpg",
        "arrival_points": [
            ("系统文件与隔空投送", "从「文件」App 一次批量导入多本 EPUB、PDF 与 TXT 小说。"),
            ("网页长文一键转书", "复制任意深度长文链接，自动排版清洗为干净无广告的章节式 EPUB。"),
            ("WebDAV 云盘直连", "内置坚果云、群晖 NAS、Nextcloud、Alist 等连接，云端书库随取随读。"),
            ("局域网 Wi‑Fi 与设备互传", "电脑浏览器拖拽秒传，或通过 Bonjour 在 iPhone 与 iPad 间点对点传书。"),
        ],
        "mac_eyebrow": "MAC 原生双栏书房",
        "mac_title": "在大屏上并排展卷，用手机或手表隔空翻页",
        "mac_desc": "PagePilot 3.0 Mac 版采用左侧油画书桌、右侧精装书架的双栏布局。每本书可在独立窗口打开，支持键盘快捷键、触控板翻页，更可在同一 Wi‑Fi 下直接用 iPhone 或 Apple Watch 远程翻页。",
        "mac_img": "mac-study-zh.jpg",
        "pro_eyebrow": "纯粹买断或按需订阅",
        "pro_title": "基础体验永久免费，Pro 解锁全生态自由",
        "pro_sub": "无广告、无强制登录。提供月度、年度（含免费试用）与终身买断三种灵活方案，具体价格以 App Store 所在地区显示为准。",
        "free_head": "免费版 · 核心体验完备",
        "free_items": [
            "Apple Watch 遥控 iPhone 翻页永久免费",
            "书架可导入最多 5 本个人藏书（内置样书不占额度）与 10 条书摘",
            "音量键翻页、蓝牙翻页器、自动翻页与系统 TTS 语音朗读",
            "文件导入、网页转 EPUB、Wi‑Fi 拖拽传书与 WebDAV 云盘",
            "赠送 iPad / Mac 远程遥控翻页免费体验次数与今日阅读计时",
        ],
        "pro_head": "PagePilot Pro · 全场景解锁",
        "pro_items": [
            "无限量藏书导入与无限量高亮书摘、批注收藏",
            "私有 iCloud 云同步：书籍、阅读进度、书签与笔记跨 iPhone / iPad / Mac 自动接续",
            "无限次 Apple Watch 与 iPhone 全屏遥控器控制 iPad 及 Mac 翻页",
            "完整周 / 月 / 年阅读时长统计、阅读历史与完读速度预估",
        ],
        "cta_bottom_title": "今晚，在安静的书房翻开第一页",
        "cta_bottom_sub": "桌上已经为你备好了一本小书，下载即可直接体验隔空翻页。",
        "privacy": "隐私政策",
        "terms": "服务条款",
        "icp": True,
        "wechat_l1": "点击右上角菜单",
        "wechat_l2": "选择“在浏览器中打开”即可跳转 App Store 下载",
    },
    "en": {
        "html_lang": "en",
        "og_locale": "en_US",
        "label": "English",
        "short": "EN",
        "title": "PagePilot 3.0 — A Painted Study & Apple Watch Page Turner for iPhone, iPad & Mac",
        "meta_desc": "PagePilot 3.0 turns your ebook reader into a hand-painted study. Turn pages hands-free with Apple Watch or iPhone Remote on iPhone, iPad & Mac. Supports EPUB, PDF, TXT, WebDAV, OPDS & thousands of free classics.",
        "meta_kw": "PagePilot, Apple Watch page turner, iPad page turner, hands-free ebook reader, EPUB reader, PDF reader, TXT reader, OPDS reader, WebDAV ebook, quote postcard, reading tracker",
        "nav": {"desk": "Desk", "turn": "Page Turn", "journal": "Journal", "mac": "Mac", "pro": "Pro", "cta": "Get PagePilot"},
        "theme_light": "Paper",
        "theme_dark": "Night",
        "eyebrow": "PAGEPILOT 3.0 · THE PAINTED STUDY",
        "h1": "A Painted Study for<br><span>Hands-Free Reading</span>.",
        "lead": "Prop your iPhone or iPad on a pillow, stand, or desk and keep your hands warm under the blanket. Turn pages with a gentle roll of your Apple Watch Crown or a tap on your iPhone.",
        "store_btn": "Download on the App Store",
        "platforms": "Available on iPhone · iPad · Mac · Apple Watch",
        "try_cue": "Try page turn",
        "demo_book": "A Quiet Beginning",
        "demo_pages": [
            ("Chapter I · The Lit Desk", "The room was quiet enough to hear the soft turn of a page. Lamplight rested on the wooden stand, and the next paragraph waited without asking for attention.<br><br>Reading often begins this simply—one line leads to another while a book gives you a quiet corner to breathe."),
            ("Chapter II · Without Reaching", "When your eyes reach the final sentence, a small roll of the Digital Crown on your wrist brings the next page before you even think about reaching out.<br><br>Set your iPad across the table and your iPhone becomes a dimmable bedside remote too."),
            ("Chapter III · Days on the Wall", "Every day you read leaves a painted blue ink dot on your wooden wall calendar, and favorite passages turn into warm quote postcards in one tap.<br><br>Your library lives locally by default, with optional private iCloud Sync across iPhone, iPad, and Mac."),
        ],
        "demo_progress": "Page {n} of 3 · Interactive Preview",
        "triptych_title": "Every Screen Painted Like a Quiet Room",
        "triptych_sub": "Instead of cold utility chrome, PagePilot 3.0 welcomes you into a lamp-lit wooden study.",
        "c1_title": "Your Reading Desk & Shelf",
        "c1_desc": "The book you are reading stands front and center on the wooden easel, while your collection rests on oak shelf boards right below.",
        "c2_title": "5 Ways to Read Without Reaching",
        "c2_desc": "In bed, on a stand, on a treadmill, or one-handed on the train—pick the control that feels effortless.",
        "ways": [
            ("⌚️", "Apple Watch", "Roll the Digital Crown or tap your wrist to turn pages on iPhone, iPad, or Mac."),
            ("📱", "iPhone Remote", "Turn your iPhone into a dimmable blind-tap touchpad for a nearby iPad or Mac."),
            ("🔉", "Volume Buttons", "Silent hardware page turns that never disturb your background music or podcasts."),
            ("⌨️", "Bluetooth Clickers", "Works out of the box with page-turner rings, Bluetooth remotes, and keyboards."),
            ("⏳", "Adaptive Auto-Turn", "Matches your natural reading pace with an optional bedtime sleep timer."),
        ],
        "c3_title": "Wall Calendar & Quote Postcards",
        "c3_desc": "Watch your reading streak fill a painted wall scroll, and frame highlighted lines into shareable literary postcards.",
        "arrival_eyebrow": "FREE CLASSICS · LOCAL & CLOUD",
        "arrival_title": "Thousands of Free Classics, Plus Every Format You Own",
        "arrival_desc": "Browse curated public-domain classics ready to download in one tap, or bring your own EPUB, PDF, TXT, Markdown, CBZ comics, and audiobooks—no account required.",
        "arrival_img": "card-garden.jpg",
        "arrival_points": [
            ("Free Classics Library & OPDS", "Explore timeless public-domain literature and connect Calibre or open-access OPDS catalogs."),
            ("Web Articles to Clean EPUBs", "Paste any long-form essay URL to convert it into a distraction-free, chaptered ebook."),
            ("WebDAV & Cloud NAS", "Connect Nextcloud, Synology, Koofr, pCloud, or self-hosted WebDAV servers directly."),
            ("Files, Wi‑Fi & Device Transfer", "Batch-import from Files, drag-and-drop from any desktop browser, or beam books via Bonjour."),
        ],
        "mac_eyebrow": "NATIVE MAC STUDY",
        "mac_title": "Open Books Side by Side on Mac, Turn Pages from Your Wrist",
        "mac_desc": "PagePilot 3.0 on Mac pairs the lamp-lit desk painting with a roomy two-column bookshelf. Open multiple books in independent windows, use keyboard & trackpad shortcuts, or turn pages remotely from your iPhone and Apple Watch over Wi‑Fi.",
        "mac_img": "mac-study-en.jpg",
        "pro_eyebrow": "SIMPLE, HONEST EDITIONS",
        "pro_title": "Generous for Free. Limitless with Pro.",
        "pro_sub": "No ads, no account wall. Choose Monthly, Annual (with free trial), or a one-time Lifetime unlock in the App Store.",
        "free_head": "Free Forever",
        "free_items": [
            "Apple Watch page turning on iPhone—free forever",
            "Up to 5 personal books on your shelf (sample book excluded) & 10 highlights",
            "Free Classics Library, Files, Web-to-EPUB, Wi‑Fi Transfer, WebDAV & OPDS",
            "Volume button turns, Bluetooth clicker mapping, Auto-Turn & System TTS",
            "Complimentary trial remote turns on iPad & Mac plus daily reading timer",
        ],
        "pro_head": "PagePilot Pro",
        "pro_items": [
            "Unlimited books, highlights, and reading notes",
            "Private iCloud Sync for books, reading position & highlights across iPhone, iPad, and Mac",
            "Unlimited Apple Watch & iPhone Remote page turning for iPad and Mac",
            "Full weekly, monthly & yearly reading rhythm, session history, and finish-time pace estimates",
        ],
        "cta_bottom_title": "Step Into Your Quiet Reading Room Tonight",
        "cta_bottom_sub": "A short book is already waiting on the desk stand—open PagePilot and try a hands-free turn.",
        "privacy": "Privacy Policy",
        "terms": "Terms of Use",
        "icp": False,
        "wechat_l1": "Tap the top-right menu",
        "wechat_l2": "Choose “Open in Browser” to view on the App Store",
    },
    "de": {
        "html_lang": "de",
        "og_locale": "de_DE",
        "label": "Deutsch",
        "short": "DE",
        "title": "PagePilot 3.0 — Gemalter Lesetisch & Apple Watch Seitenwender für iPhone, iPad & Mac",
        "meta_desc": "PagePilot 3.0 verwandelt deinen E-Book-Reader in ein handgemaltes Lesezimmer. Blättere freihändig mit Apple Watch oder iPhone auf iPhone, iPad & Mac. Für EPUB, PDF, TXT, WebDAV, OPDS & Gratis-Klassiker.",
        "meta_kw": "PagePilot, Apple Watch umblättern, Seitenwender, freihändig lesen, EPUB Reader, PDF Reader, iPad Fernbedienung, OPDS, WebDAV, Lesestatistik",
        "nav": {"desk": "Lesetisch", "turn": "Umblättern", "journal": "Tagebuch", "mac": "Mac", "pro": "Pro", "cta": "Laden"},
        "theme_light": "Papier",
        "theme_dark": "Nacht",
        "eyebrow": "PAGEPILOT 3.0 · DAS GEMALTE LESEZIMMER",
        "h1": "Ein gemalter Lesetisch zum<br><span>freihändigen Lesen</span>.",
        "lead": "Stell dein iPhone oder iPad bequem auf und lass die Hände unter der Decke. Ein kurzes Drehen an der Digital Crown deiner Apple Watch oder ein Tippen auf dem iPhone blättert lautlos um.",
        "store_btn": "Laden im App Store",
        "platforms": "Für iPhone · iPad · Mac · Apple Watch",
        "try_cue": "Umblättern testen",
        "demo_book": "Ein stiller Anfang",
        "demo_pages": [
            ("Kapitel I · Der helle Tisch", "Im Zimmer war es still genug, um das leise Umblättern einer Seite zu hören. Warmes Lampenlicht lag auf dem Buchständer aus Holz.<br><br>Gutes Lesen beginnt oft genau so: Zeile für Zeile entsteht ein ruhiger Raum zum Durchatmen."),
            ("Kapitel II · Ohne Ausstrecken", "Wenn dein Blick den letzten Satz erreicht, genügt eine kleine Bewegung an der Apple Watch am Handgelenk – und die nächste Seite liegt bereit.<br><br>Auch dein iPhone wird im Handumdrehen zur abgedunkelten Fernbedienung für iPad und Mac."),
            ("Kapitel III · Tage an der Wand", "Jeder Lesetag hinterlässt einen gemalten blauen Punkt auf deinem Wandkalender, und Lieblingsstellen werden sofort zu Zitat-Postkarten.<br><br>Deine Bibliothek bleibt lokal auf deinem Gerät – optional synchronisiert über dein privates iCloud-Konto."),
        ],
        "demo_progress": "Seite {n} von 3 · Vorschau",
        "triptych_title": "Jeder Bildschirm wie ein ruhiges Ölgemälde",
        "triptych_sub": "Statt kühler Menüs empfängt dich PagePilot 3.0 an einem warm beleuchteten Lesetisch.",
        "c1_title": "Dein Lesetisch & Bücherregal",
        "c1_desc": "Dein aktuelles Buch steht griffbereit auf dem Holzständer, darunter ruht deine Sammlung auf warmen Regalbrettern.",
        "c2_title": "5 Wege zum freihändigen Umblättern",
        "c2_desc": "Im Bett, auf dem Ständer oder unterwegs mit einer Hand – wähle die Steuerung, die zu dir passt.",
        "ways": [
            ("⌚️", "Apple Watch", "Digital Crown drehen oder tippen – steuert iPhone, iPad und Mac."),
            ("📱", "iPhone-Fernbedienung", "Verwandelt dein iPhone in ein dimmbares Touchpad für iPad und Mac."),
            ("🔉", "Lautstärketasten", "Lautloses Umblättern, ohne laufende Musik oder Podcasts zu verändern."),
            ("⌨️", "Bluetooth-Seitenwender", "Kompatibel mit Bluetooth-Ringen, Klickern und externen Tastaturen."),
            ("⏳", "Adaptives Auto-Blättern", "Passt sich deinem Lesetempo an – inklusive Einschlaf-Timer."),
        ],
        "c3_title": "Wandkalender & Zitat-Postkarten",
        "c3_desc": "Verfolge deine Leseserie auf dem gemalten Wandkalender und teile markierte Sätze als stilvolle Postkarten.",
        "arrival_eyebrow": "GRATIS-KLASSIKER · LOKAL & CLOUD",
        "arrival_title": "Tausende freie Klassiker und alle deine Formate",
        "arrival_desc": "Lade gemeinfreie Weltliteratur mit einem Tippen oder importiere eigene EPUB-, PDF-, TXT-, Markdown-, CBZ- und Hörbuch-Dateien ohne Benutzerkonto.",
        "arrival_img": "card-garden.jpg",
        "arrival_points": [
            ("Freie Klassiker & OPDS", "Kuratierte Klassiker-Bibliothek sowie Anbindung an Calibre und offene OPDS-Kataloge."),
            ("Webartikel als EPUB", "Lange Artikel per Link in ein sauberes, kapitelweise gesetztes E-Book verwandeln."),
            ("WebDAV & NAS", "Direkter Zugriff auf Nextcloud, Synology, pCloud, Koofr und eigene WebDAV-Server."),
            ("Dateien & WLAN-Transfer", "Aus der Dateien-App, per Drag-and-Drop im Browser oder direkt zwischen Geräten senden."),
        ],
        "mac_eyebrow": "NATIVES LESEZIMMER AUF DEM MAC",
        "mac_title": "Bücher nebeneinander auf dem Mac, gesteuert vom Handgelenk",
        "mac_desc": "Auf dem Mac verbindet PagePilot 3.0 das Tischgemälde mit einem zweispaltigen Bücherregal. Öffne Bücher in eigenen Fenstern und blättere per Tastatur, Trackpad, iPhone oder Apple Watch um.",
        "mac_img": "mac-study-en.jpg",
        "pro_eyebrow": "KLAR & FAIR",
        "pro_title": "Großzügig kostenlos. Grenzenlos mit Pro.",
        "pro_sub": "Keine Werbung, kein Konto-Zwang. Monatlich, jährlich (mit Gratis-Testphase) oder als einmaliger Lifetime-Kauf im App Store.",
        "free_head": "Dauerhaft kostenlos",
        "free_items": [
            "Apple Watch Umblättern auf dem iPhone dauerhaft kostenlos",
            "Bis zu 5 eigene Bücher im Regal (Beispielbuch zählt nicht mit) & 10 Markierungen",
            "Gratis-Klassiker, Dateien, Web-zu-EPUB, WLAN-Transfer, WebDAV & OPDS",
            "Lautstärketasten, Bluetooth-Klicker, Auto-Blättern & System-Vorlesefunktion (TTS)",
            "Kostenlose Test-Blättervorgänge auf iPad & Mac sowie täglicher Lesetimer",
        ],
        "pro_head": "PagePilot Pro",
        "pro_items": [
            "Unbegrenzt viele Bücher, Markierungen und Notizen",
            "Privater iCloud-Sync für Bücher, Leseposition & Zitate auf iPhone, iPad und Mac",
            "Unbegrenztes Umblättern per Apple Watch & iPhone-Fernbedienung auf iPad und Mac",
            "Vollständige Wochen-, Monats- & Jahresstatistiken sowie Leseverlauf",
        ],
        "cta_bottom_title": "Mach es dir heute Abend im Lesezimmer gemütlich",
        "cta_bottom_sub": "Auf dem Lesetisch wartet bereits ein kurzes Buch zum Ausprobieren.",
        "privacy": "Datenschutz",
        "terms": "Nutzungsbedingungen",
        "icp": False,
        "wechat_l1": "Menü oben rechts öffnen",
        "wechat_l2": "„Im Browser öffnen“ wählen, um den App Store zu starten",
    },
    "fr": {
        "html_lang": "fr",
        "og_locale": "fr_FR",
        "label": "Français",
        "short": "FR",
        "title": "PagePilot 3.0 — Bureau peint & tourne-page Apple Watch pour iPhone, iPad et Mac",
        "meta_desc": "PagePilot 3.0 transforme votre liseuse en un bureau peint à la main. Tournez les pages mains libres avec l’Apple Watch ou l’iPhone sur iPhone, iPad et Mac. EPUB, PDF, TXT, WebDAV, OPDS et classiques gratuits.",
        "meta_kw": "PagePilot, tourne-page Apple Watch, liseuse mains libres, lecteur EPUB, lecteur PDF, télécommande iPad, OPDS, WebDAV, statistiques lecture",
        "nav": {"desk": "Bureau", "turn": "Tourne-page", "journal": "Journal", "mac": "Mac", "pro": "Pro", "cta": "Télécharger"},
        "theme_light": "Papier",
        "theme_dark": "Nuit",
        "eyebrow": "PAGEPILOT 3.0 · LE BUREAU PEINT",
        "h1": "Un bureau peint pour<br><span>lire mains libres</span>.",
        "lead": "Posez votre iPhone ou votre iPad à la distance idéale et gardez les mains au chaud. Une légère rotation de la Digital Crown sur votre Apple Watch ou un geste sur l’iPhone tourne la page.",
        "store_btn": "Télécharger dans l’App Store",
        "platforms": "Disponible sur iPhone · iPad · Mac · Apple Watch",
        "try_cue": "Essayer de tourner",
        "demo_book": "Un début paisible",
        "demo_pages": [
            ("Chapitre I · La lampe du bureau", "La pièce était assez silencieuse pour entendre le frôlement d’une page. La lumière chaude reposait sur le lutrin en bois, sans jamais presser votre lecture.<br><br>Lire commence souvent ainsi : une ligne appelle la suivante et ouvre une parenthèse de calme."),
            ("Chapitre II · Sans tendre le bras", "Arrivé au dernier mot, un simple mouvement sur votre Apple Watch fait apparaître la page suivante sans interrompre votre posture.<br><br>Sur un support, votre iPad ou votre Mac répond aussi à la télécommande plein écran tamisée de l’iPhone."),
            ("Chapitre III · Les jours au mur", "Chaque journée de lecture dépose un point d’encre bleue sur le calendrier mural peint, et vos passages favoris deviennent des cartes citations.<br><br>Vos livres restent stockés localement par défaut, avec synchronisation iCloud privée en option."),
        ],
        "demo_progress": "Page {n} sur 3 · Aperçu interactif",
        "triptych_title": "Chaque écran peint comme une pièce paisible",
        "triptych_sub": "Loin des interfaces froides, PagePilot 3.0 vous accueille dans un cabinet de lecture chaleureux.",
        "c1_title": "Votre lutrin et vos étagères",
        "c1_desc": "Votre lecture en cours trône sur le chevalet en bois, tandis que votre collection s’aligne sur les planches de la bibliothèque.",
        "c2_title": "5 façons de tourner les pages",
        "c2_desc": "Au lit, sur un pupitre ou d’une seule main dans les transports : choisissez le geste le plus naturel.",
        "ways": [
            ("⌚️", "Apple Watch", "Tournez la Digital Crown ou touchez le cadran pour iPhone, iPad et Mac."),
            ("📱", "Télécommande iPhone", "Un pavé tactile plein écran tamisable pour piloter votre iPad ou votre Mac."),
            ("🔉", "Boutons de volume", "Tournez les pages en silence sans modifier le volume de votre musique."),
            ("⌨️", "Bagues & télécommandes Bluetooth", "Compatible avec les déclencheurs Bluetooth et claviers sans fil."),
            ("⏳", "Défilement automatique adaptatif", "Suit votre vitesse de lecture avec minuteur de sommeil."),
        ],
        "c3_title": "Calendrier mural & cartes citations",
        "c3_desc": "Suivez votre régularité sur le calendrier suspendu au mur et partagez vos surlignages en cartes postales.",
        "arrival_eyebrow": "CLASSIQUES GRATUITS · LOCAL & CLOUD",
        "arrival_title": "Des milliers de classiques gratuits et tous vos formats",
        "arrival_desc": "Téléchargez des œuvres du domaine public en un geste ou importez vos fichiers EPUB, PDF, TXT, Markdown, CBZ et livres audio sans créer de compte.",
        "arrival_img": "card-garden.jpg",
        "arrival_points": [
            ("Bibliothèque classique & OPDS", "Grands classiques gratuits intégrés et connexion aux catalogues OPDS ou Calibre."),
            ("Articles web en EPUB", "Collez un lien pour transformer un long article en livre numérique propre et chapitré."),
            ("WebDAV & NAS", "Connexion directe à Nextcloud, Synology, pCloud, Koofr ou tout serveur WebDAV."),
            ("Fichiers & transfert Wi‑Fi", "Import depuis Fichiers, glisser-déposer via navigateur ou partage direct entre appareils."),
        ],
        "mac_eyebrow": "BUREAU NATIF SUR MAC",
        "mac_title": "Ouvrez vos livres côte à côte sur Mac, tournez depuis le poignet",
        "mac_desc": "Sur Mac, PagePilot 3.0 associe la peinture du bureau à une bibliothèque sur deux colonnes. Ouvrez plusieurs fenêtres de lecture et tournez les pages au clavier, au trackpad, à l’iPhone ou à l’Apple Watch.",
        "mac_img": "mac-study-en.jpg",
        "pro_eyebrow": "CLAIR ET TRANSPARENT",
        "pro_title": "Généreux gratuitement. Sans limites avec Pro.",
        "pro_sub": "Aucune publicité, aucun compte obligatoire. Abonnement mensuel, annuel (avec essai gratuit) ou achat unique à vie sur l’App Store.",
        "free_head": "Gratuit pour toujours",
        "free_items": [
            "Tourne-page Apple Watch sur iPhone gratuit à vie",
            "Jusqu’à 5 livres personnels (livre d’exemple exclu) et 10 surlignages",
            "Classiques gratuits, Fichiers, Web-vers-EPUB, transfert Wi‑Fi, WebDAV et OPDS",
            "Boutons de volume, télécommande Bluetooth, Auto-Turn et lecture vocale TTS",
            "Pages télécommandées d’essai sur iPad & Mac et compteur quotidien",
        ],
        "pro_head": "PagePilot Pro",
        "pro_items": [
            "Livres, surlignages et notes en quantité illimitée",
            "Synchronisation iCloud privée des livres, positions et citations sur iPhone, iPad et Mac",
            "Tourne-page Apple Watch & télécommande iPhone illimités sur iPad et Mac",
            "Statistiques hebdomadaires, mensuelles et annuelles complètes + historique des sessions",
        ],
        "cta_bottom_title": "Entrez dans votre bureau de lecture dès ce soir",
        "cta_bottom_sub": "Un court livre vous attend déjà sur le lutrin pour essayer votre premier changement de page.",
        "privacy": "Confidentialité",
        "terms": "Conditions d’utilisation",
        "icp": False,
        "wechat_l1": "Touchez le menu en haut à droite",
        "wechat_l2": "Choisissez « Ouvrir dans le navigateur » pour accéder à l’App Store",
    },
    "es": {
        "html_lang": "es",
        "og_locale": "es_ES",
        "label": "Español",
        "short": "ES",
        "title": "PagePilot 3.0 — Estudio pintado y pasapáginas con Apple Watch para iPhone, iPad y Mac",
        "meta_desc": "PagePilot 3.0 convierte tu lector de ebooks en un estudio pintado a mano. Pasa página sin manos con Apple Watch o iPhone en iPhone, iPad y Mac. EPUB, PDF, TXT, WebDAV, OPDS y clásicos gratis.",
        "meta_kw": "PagePilot, pasar páginas Apple Watch, lector EPUB, lector PDF, manos libres, mando iPad, OPDS, WebDAV, estadísticas de lectura",
        "nav": {"desk": "Estudio", "turn": "Pasar página", "journal": "Diario", "mac": "Mac", "pro": "Pro", "cta": "Descargar"},
        "theme_light": "Papel",
        "theme_dark": "Noche",
        "eyebrow": "PAGEPILOT 3.0 · EL ESTUDIO PINTADO",
        "h1": "Un estudio pintado para<br><span>leer sin usar las manos</span>.",
        "lead": "Coloca tu iPhone o iPad donde te resulte más cómodo y deja las manos bajo la manta. Un suave giro de la Digital Crown en tu Apple Watch o un toque en el iPhone pasa a la siguiente página.",
        "store_btn": "Consíguelo en el App Store",
        "platforms": "Disponible en iPhone · iPad · Mac · Apple Watch",
        "try_cue": "Prueba a pasar página",
        "demo_book": "Un comienzo tranquilo",
        "demo_pages": [
            ("Capítulo I · El atril iluminado", "La habitación estaba tan silenciosa que se oía el roce suave del papel. La luz cálida descansaba sobre el atril de madera esperando tu ritmo.<br><br>Leer suele empezar con esa sencillez: una línea lleva a la siguiente y abre un rincón propio."),
            ("Capítulo II · Sin estirar el brazo", "Al llegar a la última frase, un pequeño giro en tu Apple Watch trae la página siguiente antes siquiera de pensar en tocar la pantalla.<br><br>Y si lees en iPad o Mac, tu iPhone se convierte en un mando nocturno atenuable."),
            ("Capítulo III · Días en la pared", "Cada día de lectura pinta un punto azul en tu calendario de pared y tus citas favoritas se transforman en postales literarias.<br><br>Tu biblioteca vive en tu dispositivo por defecto, con sincronización privada por iCloud opcional."),
        ],
        "demo_progress": "Página {n} de 3 · Vista interactiva",
        "triptych_title": "Cada pantalla pintada como un rincón sereno",
        "triptych_sub": "En lugar de menús fríos, PagePilot 3.0 te recibe en un estudio de madera iluminado por una lámpara.",
        "c1_title": "Tu atril y estantería",
        "c1_desc": "El libro que estás leyendo descansa en el atril central mientras tu colección aguarda ordenada en baldas de madera.",
        "c2_title": "5 formas de pasar página sin manos",
        "c2_desc": "En la cama, en un soporte o con una sola mano: elige el gesto más natural para cada momento.",
        "ways": [
            ("⌚️", "Apple Watch", "Gira la Digital Crown o toca tu muñeca para iPhone, iPad y Mac."),
            ("📱", "Mando en iPhone", "Convierte el iPhone en un panel táctil atenuable para tu iPad o Mac."),
            ("🔉", "Botones de volumen", "Pasa página en silencio sin alterar el volumen de tu música."),
            ("⌨️", "Mandos y anillos Bluetooth", "Compatible con pasapáginas Bluetooth y teclados inalámbricos."),
            ("⏳", "Paso automático adaptativo", "Se adapta a tu velocidad de lectura con temporizador para dormir."),
        ],
        "c3_title": "Calendario de pared y postales de citas",
        "c3_desc": "Sigue tu racha diaria en el calendario colgado en la pared y comparte tus subrayados como postales.",
        "arrival_eyebrow": "CLÁSICOS GRATIS · LOCAL Y NUBE",
        "arrival_title": "Miles de clásicos gratuitos y todos tus formatos",
        "arrival_desc": "Descarga obras clásicas de dominio público con un toque o importa tus propios EPUB, PDF, TXT, Markdown, cómics CBZ y audiolibros sin cuenta.",
        "arrival_img": "card-garden.jpg",
        "arrival_points": [
            ("Biblioteca de clásicos y OPDS", "Grandes clásicos gratuitos integrados y conexión con Calibre o catálogos OPDS."),
            ("Artículos web a EPUB", "Pega cualquier enlace largo para convertirlo en un ebook limpio por capítulos."),
            ("WebDAV y NAS", "Conecta directamente con Nextcloud, Synology, pCloud, Koofr o tu servidor WebDAV."),
            ("Archivos y transferencia Wi‑Fi", "Importa desde Archivos, arrastra desde el navegador o envía entre dispositivos."),
        ],
        "mac_eyebrow": "ESTUDIO NATIVO EN MAC",
        "mac_title": "Abre libros en paralelo en tu Mac y pasa página desde la muñeca",
        "mac_desc": "En Mac, PagePilot 3.0 combina el lienzo del estudio con una estantería a dos columnas. Abre libros en ventanas independientes y controla las páginas con teclado, trackpad, iPhone o Apple Watch.",
        "mac_img": "mac-study-en.jpg",
        "pro_eyebrow": "CLARO Y HONESTO",
        "pro_title": "Generoso gratis. Ilimitado con Pro.",
        "pro_sub": "Sin anuncios ni cuentas obligatorias. Plan mensual, anual (con prueba gratuita) o compra única de por vida en el App Store.",
        "free_head": "Gratis para siempre",
        "free_items": [
            "Pasar páginas con Apple Watch en iPhone gratis para siempre",
            "Hasta 5 libros personales (el libro de muestra no cuenta) y 10 subrayados",
            "Clásicos gratis, Archivos, Web a EPUB, Wi‑Fi, WebDAV y OPDS",
            "Botones de volumen, mando Bluetooth, paso automático y voz TTS del sistema",
            "Pases remotos de prueba en iPad y Mac más contador diario de lectura",
        ],
        "pro_head": "PagePilot Pro",
        "pro_items": [
            "Libros, subrayados y notas sin límite",
            "Sincronización privada en iCloud para libros, progreso y citas entre iPhone, iPad y Mac",
            "Control remoto ilimitado con Apple Watch y iPhone para iPad y Mac",
            "Estadísticas completas por semana, mes y año + historial de sesiones",
        ],
        "cta_bottom_title": "Entra esta noche en tu estudio de lectura",
        "cta_bottom_sub": "Un breve libro ya te espera en el atril para probar tu primer paso de página sin manos.",
        "privacy": "Privacidad",
        "terms": "Términos de uso",
        "icp": False,
        "wechat_l1": "Toca el menú superior derecho",
        "wechat_l2": "Elige «Abrir en el navegador» para ir al App Store",
    },
}

CSS_STYLES = """
:root, html[data-theme="light"], body[data-theme="light"] {
    color-scheme: light;
    --bg: #F7F2E8;
    --bg-elevated: #FCF9F2;
    --surface-tint: #EFE6D6;
    --border: #DFD2BE;
    --border-strong: #C9B79C;
    --text: #22170F;
    --muted: #625241;
    --subtle: #8C7862;
    --accent: #2855D0;
    --accent-soft: rgba(40, 85, 208, 0.11);
    --brass: #9A682C;
    --brass-soft: rgba(154, 104, 44, 0.12);
    --cta-bg: #23180F;
    --cta-fg: #FAF5EC;
    --cta-hover: #38271A;
    --nav-bg: rgba(247, 242, 232, 0.88);
    --card-shadow: 0 14px 36px rgba(46, 29, 12, 0.07);
    --hero-shadow: 0 24px 60px rgba(34, 20, 8, 0.18);
}

html[data-theme="dark"], body[data-theme="dark"] {
    color-scheme: dark;
    --bg: #140E09;
    --bg-elevated: #1D150E;
    --surface-tint: #281D14;
    --border: rgba(221, 173, 115, 0.20);
    --border-strong: rgba(221, 173, 115, 0.36);
    --text: #FAF4E8;
    --muted: #C6B49E;
    --subtle: #96826B;
    --accent: #5C88FF;
    --accent-soft: rgba(92, 136, 255, 0.16);
    --brass: #E0AB68;
    --brass-soft: rgba(224, 171, 104, 0.14);
    --cta-bg: #F3E9D8;
    --cta-fg: #1C130B;
    --cta-hover: #FFF9EE;
    --nav-bg: rgba(20, 14, 9, 0.86);
    --card-shadow: 0 18px 42px rgba(0, 0, 0, 0.42);
    --hero-shadow: 0 28px 68px rgba(0, 0, 0, 0.62);
}

* { box-sizing: border-box; margin: 0; padding: 0; }
html { scroll-behavior: smooth; background-color: var(--bg); }
body {
    font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Inter", "Segoe UI", sans-serif;
    background-color: var(--bg);
    color: var(--text);
    line-height: 1.62;
    -webkit-font-smoothing: antialiased;
}
body.theme-anim {
    transition: background-color 0.24s ease, color 0.24s ease;
}

.serif {
    font-family: "Literata", "New York", "Songti SC", "STSong", "Noto Serif CJK SC", Georgia, serif;
}

.container {
    max-width: 1220px;
    margin: 0 auto;
    padding: 0 28px;
}

/* Top Glass Navigation */
header.site-nav {
    position: sticky;
    top: 0;
    z-index: 900;
    background: var(--nav-bg);
    backdrop-filter: blur(16px);
    -webkit-backdrop-filter: blur(16px);
    border-bottom: 1px solid var(--border);
}
.nav-inner {
    height: 72px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 18px;
}
.brand-link {
    display: inline-flex;
    align-items: center;
    gap: 11px;
    text-decoration: none;
    color: var(--text);
    white-space: nowrap;
    flex-shrink: 0;
}
.brand-icon {
    width: 36px;
    height: 36px;
    border-radius: 9px;
    box-shadow: 0 3px 10px rgba(0,0,0,0.16);
}
.brand-name {
    font-size: 1.3rem;
    font-weight: 700;
    letter-spacing: -0.02em;
}
.brand-ver {
    font-size: 1.05rem;
    font-weight: 500;
    color: var(--brass);
    margin-left: 2px;
}
.nav-links {
    display: flex;
    align-items: center;
    gap: 26px;
}
.nav-links a {
    text-decoration: none;
    color: var(--muted);
    font-size: 0.94rem;
    font-weight: 500;
    transition: color 0.18s ease;
}
.nav-links a:hover { color: var(--text); }

.nav-actions {
    display: flex;
    align-items: center;
    gap: 10px;
    flex-shrink: 0;
}
.lang-select {
    appearance: none;
    -webkit-appearance: none;
    background: var(--bg-elevated);
    color: var(--text);
    border: 1px solid var(--border);
    border-radius: 999px;
    padding: 7px 28px 7px 13px;
    font-size: 0.85rem;
    font-weight: 600;
    cursor: pointer;
    white-space: nowrap;
    flex-shrink: 0;
    background-image: linear-gradient(45deg, transparent 50%, var(--muted) 50%), linear-gradient(135deg, var(--muted) 50%, transparent 50%);
    background-position: calc(100% - 14px) 52%, calc(100% - 9px) 52%;
    background-size: 5px 5px, 5px 5px;
    background-repeat: no-repeat;
}
.theme-btn {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    background: var(--bg-elevated);
    color: var(--text);
    border: 1px solid var(--border);
    border-radius: 999px;
    padding: 7px 13px;
    font-size: 0.84rem;
    font-weight: 600;
    cursor: pointer;
    white-space: nowrap;
    flex-shrink: 0;
}
.theme-btn:hover, .lang-select:hover { border-color: var(--border-strong); }
.nav-cta {
    display: inline-flex;
    align-items: center;
    padding: 8px 18px;
    border-radius: 999px;
    background: var(--cta-bg);
    color: var(--cta-fg);
    text-decoration: none;
    font-size: 0.88rem;
    font-weight: 650;
    white-space: nowrap;
    flex-shrink: 0;
    transition: transform 0.18s ease;
}
.nav-cta:hover { background: var(--cta-hover); transform: translateY(-1px); }

/* Hero Section */
.hero-section {
    padding: 48px 0 56px;
    border-bottom: 1px solid var(--border);
}
.hero-grid {
    display: grid;
    grid-template-columns: minmax(300px, 0.86fr) minmax(380px, 1.24fr);
    gap: 42px;
    align-items: center;
}
.eyebrow {
    display: inline-flex;
    align-items: center;
    gap: 8px;
    font-size: 0.76rem;
    font-weight: 700;
    letter-spacing: 0.12em;
    text-transform: uppercase;
    color: var(--brass);
    margin-bottom: 16px;
}
.eyebrow::after {
    content: "";
    display: inline-block;
    width: 34px;
    height: 1px;
    background: var(--border-strong);
}
.hero-copy h1 {
    font-size: clamp(2.3rem, 4.1vw, 3.55rem);
    line-height: 1.14;
    letter-spacing: -0.025em;
    font-weight: 700;
    margin-bottom: 20px;
    text-wrap: balance;
}
html[lang="zh-CN"] .hero-copy h1 {
    font-size: clamp(2.05rem, 3.25vw, 2.95rem);
    line-height: 1.24;
    letter-spacing: -0.01em;
    text-wrap: initial;
}
.hero-copy h1 span {
    color: var(--brass);
}
html[data-theme="light"] .hero-copy h1 span, body[data-theme="light"] .hero-copy h1 span {
    color: #8B4E1E;
}
.hero-lead {
    font-size: 1.08rem;
    color: var(--muted);
    max-width: 490px;
    margin-bottom: 28px;
}
.store-cta {
    display: inline-flex;
    align-items: center;
    gap: 11px;
    padding: 14px 24px;
    border-radius: 15px;
    background: var(--cta-bg);
    color: var(--cta-fg);
    text-decoration: none;
    font-weight: 650;
    font-size: 1rem;
    box-shadow: 0 10px 24px rgba(0, 0, 0, 0.14);
    transition: transform 0.18s ease;
}
.store-cta:hover {
    background: var(--cta-hover);
    transform: translateY(-2px);
}
.store-cta svg { width: 20px; height: 20px; fill: currentColor; flex-shrink: 0; }
.platforms-note {
    margin-top: 14px;
    font-size: 0.84rem;
    color: var(--subtle);
}

/* Painted Study Interactive Stage */
.study-stage {
    position: relative;
    border-radius: 24px;
    overflow: hidden;
    border: 1px solid var(--border-strong);
    box-shadow: var(--hero-shadow);
    aspect-ratio: 16 / 10.5;
    background: #1B120B;
}
.study-stage > img.stage-bg {
    width: 100%;
    height: 100%;
    object-fit: cover;
    object-position: left center;
    display: block;
    filter: brightness(0.95);
}
.stage-vignette {
    position: absolute;
    inset: 0;
    background: linear-gradient(90deg, rgba(18,11,6,0.04) 0%, rgba(18,11,6,0.18) 54%, rgba(16,10,6,0.62) 100%);
    pointer-events: none;
}

/* Interactive iPhone + Watch Overlay on Stage */
.interactive-rig {
    position: absolute;
    right: 4.2%;
    bottom: 6%;
    top: 7.5%;
    display: flex;
    align-items: flex-end;
    gap: 0;
    z-index: 4;
}
.rig-phone {
    height: 100%;
    aspect-ratio: 9 / 18.6;
    background: #171412;
    border-radius: 26px;
    padding: 7px;
    box-shadow: 0 20px 44px rgba(0,0,0,0.58), inset 0 0 0 1.5px rgba(255,255,255,0.22);
    display: flex;
    flex-direction: column;
}
.rig-screen {
    flex: 1;
    background: #F8F2E6;
    color: #261C14;
    border-radius: 20px;
    padding: 12px 14px 10px;
    display: flex;
    flex-direction: column;
    justify-content: space-between;
    position: relative;
    overflow: hidden;
}
.rig-island {
    width: 48px;
    height: 12px;
    background: #12100E;
    border-radius: 99px;
    margin: 0 auto 6px;
}
.rig-book-kicker {
    text-align: center;
    font-size: 0.63rem;
    color: #8A7660;
    letter-spacing: 0.04em;
    margin-bottom: 4px;
}
.rig-pages {
    position: relative;
    flex: 1;
    overflow: hidden;
}
.rig-page {
    position: absolute;
    inset: 0;
    opacity: 0;
    transform: translateX(14px);
    transition: opacity 0.28s ease, transform 0.28s ease;
    pointer-events: none;
    display: flex;
    flex-direction: column;
    justify-content: flex-start;
}
.rig-page.active {
    opacity: 1;
    transform: translateX(0);
    pointer-events: auto;
}
.rig-page h4 {
    font-size: 0.82rem;
    font-weight: 700;
    color: #241911;
    text-align: center;
    margin-bottom: 7px;
}
.rig-page p {
    font-size: 0.68rem;
    line-height: 1.52;
    color: #3A2D22;
}
.rig-footer {
    font-size: 0.6rem;
    color: #8C7863;
    text-align: center;
    padding-top: 5px;
    border-top: 1px solid rgba(120, 95, 68, 0.14);
}

/* Clickable Apple Watch Companion */
.rig-watch-wrap {
    position: relative;
    margin-right: -14px;
    margin-bottom: 6px;
    z-index: 6;
    display: flex;
    flex-direction: column;
    align-items: center;
}
.try-cue {
    position: absolute;
    right: 108%;
    bottom: 34%;
    white-space: nowrap;
    color: #FBF3E4;
    font-size: 0.82rem;
    font-style: italic;
    text-shadow: 0 2px 8px rgba(0,0,0,0.75);
    display: flex;
    align-items: center;
    gap: 5px;
    pointer-events: none;
}
.watch-band {
    width: 48px;
    height: 16px;
    background: linear-gradient(90deg, #2D4229, #3F5A38, #2A3D26);
    border-radius: 5px;
}
.watch-body {
    width: 96px;
    height: 112px;
    background: linear-gradient(145deg, #3A3835, #181715);
    border-radius: 26px;
    padding: 5px;
    box-shadow: 0 14px 30px rgba(0,0,0,0.62), inset 0 0 0 1.5px rgba(255,255,255,0.25);
    position: relative;
}
.watch-crown-btn {
    position: absolute;
    right: -5px;
    top: 26px;
    width: 5px;
    height: 22px;
    border-radius: 3px;
    background: linear-gradient(180deg, #8E887F, #4A4640);
    border: none;
    cursor: pointer;
}
.watch-face {
    width: 100%;
    height: 100%;
    background: #0D0F14;
    border-radius: 21px;
    padding: 8px 7px;
    display: flex;
    flex-direction: column;
    justify-content: space-between;
    color: #F3F5F9;
}
.watch-top {
    display: flex;
    justify-content: space-between;
    align-items: center;
    font-size: 0.54rem;
    color: #A8B3C7;
}
.watch-dot {
    display: inline-block;
    width: 5px;
    height: 5px;
    border-radius: 50%;
    background: #35C759;
    margin-right: 3px;
}
.watch-controls {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 6px;
    margin: auto 0;
}
.w-btn {
    border: none;
    cursor: pointer;
    height: 36px;
    border-radius: 999px;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    font-weight: 700;
    font-size: 0.9rem;
    transition: transform 0.12s ease, filter 0.12s ease;
}
.w-btn:active { transform: scale(0.92); }
.w-btn.prev {
    width: 34px;
    background: #232834;
    color: #DCE3F0;
}
.w-btn.next {
    flex: 1;
    background: linear-gradient(180deg, #3C72F5, #2554CC);
    color: #FFFFFF;
    box-shadow: 0 4px 12px rgba(45, 102, 240, 0.45);
}
.watch-hint {
    text-align: center;
    font-size: 0.48rem;
    color: #7D879B;
}

/* Section Headers */
.section-block {
    padding: 76px 0;
    border-bottom: 1px solid var(--border);
}
.section-head {
    max-width: 780px;
    margin-bottom: 40px;
}
.section-head h2 {
    font-size: clamp(1.85rem, 3.05vw, 2.5rem);
    line-height: 1.2;
    letter-spacing: -0.02em;
    margin-bottom: 10px;
    text-wrap: balance;
}
.section-head p {
    color: var(--muted);
    font-size: 1.04rem;
}

/* 3-Column Painted Triptych Bento */
.triptych-grid {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: 22px;
    align-items: stretch;
}
.study-card {
    background: var(--bg-elevated);
    border: 1px solid var(--border);
    border-radius: 22px;
    padding: 24px;
    box-shadow: var(--card-shadow);
    display: flex;
    flex-direction: column;
    gap: 18px;
}
.study-card h3 {
    font-size: 1.35rem;
    line-height: 1.24;
    margin-bottom: 6px;
}
.study-card p {
    font-size: 0.93rem;
    color: var(--muted);
}
.card-painting {
    width: 100%;
    flex: 1;
    min-height: 220px;
    object-fit: cover;
    border-radius: 15px;
    border: 1px solid var(--border);
    display: block;
}

/* 5 Ways Compact List inside Middle Card */
.ways-list {
    display: flex;
    flex-direction: column;
    justify-content: space-between;
    flex: 1;
    gap: 8px;
}
.way-pill {
    display: flex;
    align-items: center;
    gap: 11px;
    padding: 9px 12px;
    border-radius: 13px;
    background: var(--surface-tint);
    border: 1px solid var(--border);
}
.way-icon {
    font-size: 1.05rem;
    line-height: 1.2;
    flex-shrink: 0;
}
.way-text strong {
    display: block;
    font-size: 0.86rem;
    color: var(--text);
}
.way-text span {
    display: block;
    font-size: 0.76rem;
    color: var(--muted);
    line-height: 1.36;
}

/* Split Feature Showcases (Books Arrival & Mac) */
.split-showcase {
    display: grid;
    grid-template-columns: 1.02fr 0.98fr;
    gap: 44px;
    align-items: center;
}
.split-showcase.reverse {
    grid-template-columns: 0.98fr 1.02fr;
}
.showcase-img {
    width: 100%;
    border-radius: 22px;
    border: 1px solid var(--border-strong);
    box-shadow: var(--card-shadow);
    display: block;
}
.points-grid {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 16px;
    margin-top: 26px;
}
.point-box {
    padding: 16px 18px;
    border-radius: 16px;
    background: var(--bg-elevated);
    border: 1px solid var(--border);
}
.point-box h4 {
    font-size: 0.96rem;
    margin-bottom: 5px;
}
.point-box p {
    font-size: 0.85rem;
    color: var(--muted);
    line-height: 1.5;
}

/* Free vs Pro Section */
.editions-grid {
    display: grid;
    grid-template-columns: 1fr 1.08fr;
    gap: 24px;
    align-items: stretch;
}
.edition-card {
    background: var(--bg-elevated);
    border: 1px solid var(--border);
    border-radius: 24px;
    padding: 32px;
    box-shadow: var(--card-shadow);
}
.edition-card.pro {
    border: 1.5px solid var(--brass);
    position: relative;
}
.edition-card h3 {
    font-size: 1.45rem;
    margin-bottom: 18px;
    display: flex;
    align-items: center;
    justify-content: space-between;
}
.pro-tag {
    font-family: -apple-system, BlinkMacSystemFont, sans-serif;
    font-size: 0.74rem;
    font-weight: 700;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    padding: 4px 11px;
    border-radius: 999px;
    background: var(--brass-soft);
    color: var(--brass);
}
.edition-list {
    list-style: none;
    display: flex;
    flex-direction: column;
    gap: 13px;
}
.edition-list li {
    display: flex;
    align-items: flex-start;
    gap: 10px;
    font-size: 0.95rem;
    color: var(--text);
}
.check-mark {
    color: var(--brass);
    font-weight: 700;
    flex-shrink: 0;
}

/* Bottom CTA */
.bottom-cta {
    padding: 78px 0;
    text-align: center;
}
.bottom-cta h2 {
    font-size: clamp(1.9rem, 3.4vw, 2.75rem);
    margin-bottom: 12px;
}
.bottom-cta p {
    color: var(--muted);
    font-size: 1.05rem;
    margin-bottom: 28px;
}

/* Footer */
footer.site-footer {
    border-top: 1px solid var(--border);
    padding: 34px 0 48px;
    font-size: 0.88rem;
    color: var(--muted);
}
.footer-inner {
    display: flex;
    align-items: center;
    justify-content: space-between;
    flex-wrap: wrap;
    gap: 16px;
}
.footer-links {
    display: flex;
    flex-wrap: wrap;
    gap: 20px;
}
.footer-links a, .footer-copy a {
    color: var(--muted);
    text-decoration: none;
}
.footer-links a:hover, .footer-copy a:hover {
    color: var(--text);
    text-decoration: underline;
}

/* WeChat Overlay */
.wechat-overlay {
    position: fixed;
    inset: 0;
    background: rgba(16, 11, 7, 0.94);
    backdrop-filter: blur(10px);
    z-index: 10000;
    display: none;
    flex-direction: column;
    align-items: flex-end;
    padding: 28px;
    color: #FAF4E8;
}
.wechat-box {
    width: 100%;
    text-align: center;
    margin-top: 32px;
    font-size: 1.1rem;
}

/* Bilingual root toggle support */
body[data-lang="en"] .lang-zh { display: none !important; }
body[data-lang="zh"] .lang-en { display: none !important; }

/* Responsive */
@media (max-width: 1024px) {
    .hero-grid, .split-showcase, .split-showcase.reverse, .editions-grid {
        grid-template-columns: 1fr;
    }
    .triptych-grid {
        grid-template-columns: 1fr;
    }
    .nav-links { display: none; }
}
@media (max-width: 640px) {
    .container { padding: 0 16px; }
    .nav-inner { height: 62px; gap: 8px; }
    .nav-actions { gap: 6px; }
    .brand-icon { width: 31px; height: 31px; border-radius: 8px; }
    .brand-name { font-size: 1.12rem; }
    .brand-ver { display: none; }
    .lang-select { padding: 6px 22px 6px 10px; font-size: 0.78rem; background-position: calc(100% - 11px) 52%, calc(100% - 6px) 52%; }
    #themeLabel { display: none; }
    .theme-btn { width: 34px; height: 34px; padding: 0; justify-content: center; font-size: 0.92rem; }
    .nav-cta { padding: 7px 12px; font-size: 0.8rem; }
    .hero-section { padding: 26px 0 38px; }
    html[lang="zh-CN"] .hero-copy h1 { font-size: 1.9rem; }
    .study-stage { aspect-ratio: 4 / 3.75; }
    .try-cue { display: none; }
    .rig-watch-wrap { transform: scale(0.84); transform-origin: bottom right; }
    .rig-screen { padding: 10px 11px 8px; }
    .rig-page h4 { font-size: 0.73rem; margin-bottom: 5px; }
    .rig-page p { font-size: 0.61rem; line-height: 1.44; }
    .rig-footer { font-size: 0.53rem; white-space: nowrap; }
    .points-grid { grid-template-columns: 1fr; }
    .card-painting { aspect-ratio: 16 / 10; min-height: 0; }
}
"""

APPLE_SVG = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M18.71 19.5C17.88 20.74 17 21.95 15.66 21.97C14.32 22 13.89 21.18 12.37 21.18C10.84 21.18 10.37 21.95 9.1 22C7.79 22.05 6.8 20.68 5.96 19.48C4.25 17 2.94 12.45 4.7 9.39C5.57 7.87 7.13 6.91 8.82 6.88C10.1 6.86 11.32 7.75 12.11 7.75C12.89 7.75 14.37 6.68 15.92 6.84C16.57 6.87 18.39 7.1 19.56 8.82C19.47 8.88 17.39 10.1 17.41 12.63C17.44 15.65 20.06 16.66 20.1 16.67C20.08 16.74 19.67 18.11 18.71 19.5M15.97 4.17C16.63 3.37 17.07 2.28 16.95 1C15.85 1.04 14.51 1.73 13.73 2.64C13.07 3.41 12.49 4.52 12.64 5.78C13.87 5.87 15.12 5.17 15.97 4.17Z"/></svg>'


def e(s: str) -> str:
    return html.escape(s, quote=True)


def hreflang_tags() -> str:
    return "\n".join([
        f'    <link rel="alternate" hreflang="zh-CN" href="{SITE_URL}/zh-Hans/">',
        f'    <link rel="alternate" hreflang="en" href="{SITE_URL}/en/">',
        f'    <link rel="alternate" hreflang="de" href="{SITE_URL}/de/">',
        f'    <link rel="alternate" hreflang="fr" href="{SITE_URL}/fr/">',
        f'    <link rel="alternate" hreflang="es" href="{SITE_URL}/es/">',
        f'    <link rel="alternate" hreflang="x-default" href="{SITE_URL}/">',
    ])


def render_single_locale_page(loc_key: str, is_root: bool = False) -> str:
    c = COPY[loc_key]
    prefix = "" if is_root else "../"
    canonical = f"{SITE_URL}/" if is_root else f"{SITE_URL}/{loc_key}/"
    alt_locales = [v["og_locale"] for k, v in COPY.items() if k != loc_key]
    og_alts = "\n".join(f'    <meta property="og:locale:alternate" content="{al}">' for al in alt_locales)

    lang_options = []
    for k, v in COPY.items():
        target = f"{prefix}{k}/"
        sel = " selected" if k == loc_key else ""
        lang_options.append(f'<option value="{target}"{sel}>{e(v["label"])}</option>')

    demo_pages_html = []
    for idx, (ptitle, pbody) in enumerate(c["demo_pages"], 1):
        act = " active" if idx == 1 else ""
        demo_pages_html.append(
            f'<div class="rig-page{act}" data-page="{idx}">'
            f'<h4 class="serif">{e(ptitle)}</h4>'
            f'<p class="serif">{pbody}</p>'
            f'</div>'
        )

    ways_html = "\n".join(
        f'<div class="way-pill"><span class="way-icon" aria-hidden="true">{ic}</span>'
        f'<div class="way-text"><strong>{e(wt)}</strong><span>{e(wd)}</span></div></div>'
        for ic, wt, wd in c["ways"]
    )

    points_html = "\n".join(
        f'<div class="point-box"><h4 class="serif">{e(pt)}</h4><p>{e(pd)}</p></div>'
        for pt, pd in c["arrival_points"]
    )

    free_li = "\n".join(f'<li><span class="check-mark">✓</span><span>{e(it)}</span></li>' for it in c["free_items"])
    pro_li = "\n".join(f'<li><span class="check-mark">✦</span><span>{e(it)}</span></li>' for it in c["pro_items"])

    icp_html = ' · <a href="https://beian.miit.gov.cn/" target="_blank" rel="noopener noreferrer">浙ICP备2026041359号-1A</a>' if c["icp"] else ""

    ld_json = json.dumps({
        "@context": "https://schema.org",
        "@type": "SoftwareApplication",
        "name": "PagePilot",
        "softwareVersion": "3.0.0",
        "url": canonical,
        "inLanguage": c["html_lang"],
        "operatingSystem": "iOS, iPadOS, macOS, watchOS",
        "applicationCategory": "BooksApplication",
        "isAccessibleForFree": True,
        "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
        "downloadUrl": APP_STORE_URL,
        "installUrl": APP_STORE_URL,
        "description": c["meta_desc"],
        "image": f"{SITE_URL}/social-card.png",
        "publisher": {"@type": "Person", "name": "Yang Pan"},
    }, ensure_ascii=False, indent=2)

    progress_template = e(c["demo_progress"])
    initial_progress = progress_template.replace("{n}", "1")

    return f"""<!DOCTYPE html>
<html lang="{c['html_lang']}">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>{e(c['title'])}</title>
    <meta name="description" content="{e(c['meta_desc'])}">
    <meta name="keywords" content="{e(c['meta_kw'])}">
    <meta name="robots" content="index, follow">
    <link rel="canonical" href="{canonical}">
{hreflang_tags()}

    <meta property="og:type" content="website">
    <meta property="og:url" content="{canonical}">
    <meta property="og:locale" content="{c['og_locale']}">
{og_alts}
    <meta property="og:title" content="{e(c['title'])}">
    <meta property="og:description" content="{e(c['meta_desc'])}">
    <meta property="og:image" content="{SITE_URL}/social-card.png">
    <meta property="og:image:secure_url" content="{SITE_URL}/social-card.png">
    <meta property="og:image:width" content="1200">
    <meta property="og:image:height" content="630">
    <meta property="og:site_name" content="PagePilot">
    <meta name="twitter:card" content="summary_large_image">
    <meta name="twitter:site" content="@PanYang0203">
    <meta name="twitter:title" content="{e(c['title'])}">
    <meta name="twitter:description" content="{e(c['meta_desc'])}">
    <meta name="twitter:image" content="{SITE_URL}/social-card.png">
    <link rel="icon" type="image/png" href="{prefix}icon.png">
    <link rel="preconnect" href="https://fonts.googleapis.com">
    <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
    <link href="https://fonts.googleapis.com/css2?family=Literata:opsz,wght@7..72,500;7..72,700&display=swap" rel="stylesheet">
    <style>{CSS_STYLES}</style>
    <script>
        (function() {{
            try {{
                var s = localStorage.getItem('pagepilot-theme');
                var t = (s === 'dark' || s === 'light') ? s : (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
                document.documentElement.setAttribute('data-theme', t);
            }} catch (e) {{
                document.documentElement.setAttribute('data-theme', 'light');
            }}
        }})();
    </script>
    <script type="application/ld+json">
{ld_json}
    </script>
</head>
<body>
    <header class="site-nav">
        <div class="container nav-inner">
            <a href="./" class="brand-link">
                <img src="{prefix}icon.png" alt="PagePilot" class="brand-icon">
                <span class="brand-name serif">PagePilot <span class="brand-ver">3.0</span></span>
            </a>
            <nav class="nav-links" aria-label="Primary">
                <a href="#study">{e(c['nav']['desk'])}</a>
                <a href="#study">{e(c['nav']['turn'])}</a>
                <a href="#arrival">{e(c['nav']['journal'])}</a>
                <a href="#mac">{e(c['nav']['mac'])}</a>
                <a href="#pro">{e(c['nav']['pro'])}</a>
            </nav>
            <div class="nav-actions">
                <select class="lang-select" aria-label="Language" onchange="if(this.value)window.location.href=this.value">
                    {"".join(lang_options)}
                </select>
                <button type="button" class="theme-btn" id="themeBtn" onclick="toggleTheme()" aria-label="Toggle theme">
                    <span id="themeIcon">☾</span>
                    <span id="themeLabel" data-light="{e(c['theme_light'])}" data-dark="{e(c['theme_dark'])}">{e(c['theme_dark'])}</span>
                </button>
                <a href="{APP_STORE_URL}" class="nav-cta btn-download" target="_blank" rel="noopener noreferrer">{e(c['nav']['cta'])}</a>
            </div>
        </div>
    </header>

    <main>
        <section class="hero-section">
            <div class="container hero-grid">
                <div class="hero-copy">
                    <div class="eyebrow">{e(c['eyebrow'])}</div>
                    <h1 class="serif">{c['h1']}</h1>
                    <p class="hero-lead">{e(c['lead'])}</p>
                    <a href="{APP_STORE_URL}" class="store-cta btn-download" target="_blank" rel="noopener noreferrer">
                        {APPLE_SVG}
                        <span>{e(c['store_btn'])}</span>
                    </a>
                    <p class="platforms-note">{e(c['platforms'])}</p>
                </div>

                <div class="study-stage">
                    <img src="{prefix}assets/hero-study.jpg" alt="PagePilot 3.0 Painted Study" class="stage-bg">
                    <div class="stage-vignette"></div>
                    <div class="interactive-rig">
                        <div class="rig-watch-wrap">
                            <div class="try-cue serif"><span>{e(c['try_cue'])}</span> <span>→</span></div>
                            <div class="watch-band"></div>
                            <div class="watch-body">
                                <button type="button" class="watch-crown-btn" onclick="stepDemo(1)" aria-label="Digital Crown"></button>
                                <div class="watch-face">
                                    <div class="watch-top">
                                        <span><i class="watch-dot"></i>PagePilot</span>
                                        <span>9:41</span>
                                    </div>
                                    <div class="watch-controls">
                                        <button type="button" class="w-btn prev" onclick="stepDemo(-1)" aria-label="Previous page">‹</button>
                                        <button type="button" class="w-btn next" onclick="stepDemo(1)" aria-label="Next page">›</button>
                                    </div>
                                    <div class="watch-hint">Digital Crown</div>
                                </div>
                            </div>
                            <div class="watch-band"></div>
                        </div>

                        <div class="rig-phone">
                            <div class="rig-screen">
                                <div>
                                    <div class="rig-island"></div>
                                    <div class="rig-book-kicker">{e(c['demo_book'])}</div>
                                </div>
                                <div class="rig-pages" id="demoPages">
                                    {"".join(demo_pages_html)}
                                </div>
                                <div class="rig-footer" id="demoFooter" data-tpl="{progress_template}">{initial_progress}</div>
                            </div>
                        </div>
                    </div>
                </div>
            </div>
        </section>

        <section class="section-block" id="study">
            <div class="container">
                <div class="section-head">
                    <h2 class="serif">{e(c['triptych_title'])}</h2>
                    <p>{e(c['triptych_sub'])}</p>
                </div>
                <div class="triptych-grid">
                    <article class="study-card">
                        <div>
                            <h3 class="serif">{e(c['c1_title'])}</h3>
                            <p>{e(c['c1_desc'])}</p>
                        </div>
                        <img src="{prefix}assets/card-desk.jpg" alt="{e(c['c1_title'])}" class="card-painting" loading="lazy">
                    </article>

                    <article class="study-card">
                        <div>
                            <h3 class="serif">{e(c['c2_title'])}</h3>
                            <p>{e(c['c2_desc'])}</p>
                        </div>
                        <div class="ways-list">
                            {ways_html}
                        </div>
                    </article>

                    <article class="study-card">
                        <div>
                            <h3 class="serif">{e(c['c3_title'])}</h3>
                            <p>{e(c['c3_desc'])}</p>
                        </div>
                        <img src="{prefix}assets/card-journal.jpg" alt="{e(c['c3_title'])}" class="card-painting" style="object-position: 24% center;" loading="lazy">
                    </article>
                </div>
            </div>
        </section>

        <section class="section-block" id="arrival">
            <div class="container split-showcase">
                <div>
                    <div class="eyebrow">{e(c['arrival_eyebrow'])}</div>
                    <h2 class="serif" style="font-size:clamp(1.8rem,3vw,2.45rem);line-height:1.18;margin-bottom:14px;">{e(c['arrival_title'])}</h2>
                    <p style="color:var(--muted);font-size:1.02rem;">{e(c['arrival_desc'])}</p>
                    <div class="points-grid">
                        {points_html}
                    </div>
                </div>
                <div>
                    <img src="{prefix}assets/{c['arrival_img']}" alt="{e(c['arrival_title'])}" class="showcase-img" loading="lazy">
                </div>
            </div>
        </section>

        <section class="section-block" id="mac">
            <div class="container split-showcase reverse">
                <div>
                    <img src="{prefix}assets/{c['mac_img']}" alt="PagePilot 3.0 on Mac" class="showcase-img" loading="lazy">
                </div>
                <div>
                    <div class="eyebrow">{e(c['mac_eyebrow'])}</div>
                    <h2 class="serif" style="font-size:clamp(1.8rem,3vw,2.45rem);line-height:1.18;margin-bottom:14px;">{e(c['mac_title'])}</h2>
                    <p style="color:var(--muted);font-size:1.02rem;margin-bottom:24px;">{e(c['mac_desc'])}</p>
                    <a href="{APP_STORE_URL}" class="store-cta btn-download" target="_blank" rel="noopener noreferrer">
                        {APPLE_SVG}
                        <span>{e(c['store_btn'])}</span>
                    </a>
                </div>
            </div>
        </section>

        <section class="section-block" id="pro">
            <div class="container">
                <div class="section-head">
                    <div class="eyebrow">{e(c['pro_eyebrow'])}</div>
                    <h2 class="serif">{e(c['pro_title'])}</h2>
                    <p>{e(c['pro_sub'])}</p>
                </div>
                <div class="editions-grid">
                    <div class="edition-card">
                        <h3 class="serif">{e(c['free_head'])}</h3>
                        <ul class="edition-list">
                            {free_li}
                        </ul>
                    </div>
                    <div class="edition-card pro">
                        <h3 class="serif"><span>{e(c['pro_head'])}</span><span class="pro-tag">PRO</span></h3>
                        <ul class="edition-list">
                            {pro_li}
                        </ul>
                    </div>
                </div>
            </div>
        </section>

        <section class="bottom-cta">
            <div class="container">
                <h2 class="serif">{e(c['cta_bottom_title'])}</h2>
                <p>{e(c['cta_bottom_sub'])}</p>
                <a href="{APP_STORE_URL}" class="store-cta btn-download" target="_blank" rel="noopener noreferrer">
                    {APPLE_SVG}
                    <span>{e(c['store_btn'])}</span>
                </a>
            </div>
        </section>
    </main>

    <footer class="site-footer">
        <div class="container footer-inner">
            <div class="footer-copy">&copy; 2026 PagePilot. All rights reserved.{icp_html}</div>
            <div class="footer-links">
                <a href="privacy.html">{e(c['privacy'])}</a>
                <a href="terms.html">{e(c['terms'])}</a>
                <a href="mailto:return_panyang@163.com">return_panyang@163.com</a>
            </div>
        </div>
    </footer>

    <div id="wechat-overlay" class="wechat-overlay" onclick="this.style.display='none'">
        <div class="wechat-box">
            <p style="margin-bottom:10px;">{e(c['wechat_l1'])} <strong>•••</strong></p>
            <p>{e(c['wechat_l2'])}</p>
        </div>
    </div>

    <script>
        let demoPage = 1;
        function stepDemo(delta) {{
            const pages = document.querySelectorAll('#demoPages .rig-page');
            if (!pages.length) return;
            demoPage = ((demoPage - 1 + delta + pages.length) % pages.length) + 1;
            pages.forEach(p => p.classList.toggle('active', Number(p.dataset.page) === demoPage));
            const footer = document.getElementById('demoFooter');
            if (footer && footer.dataset.tpl) {{
                footer.textContent = footer.dataset.tpl.replace('{{n}}', String(demoPage));
            }}
            const cue = document.querySelector('.try-cue');
            if (cue) cue.style.opacity = '0.35';
        }}

        function applyTheme(theme) {{
            document.documentElement.setAttribute('data-theme', theme);
            document.body.setAttribute('data-theme', theme);
            const icon = document.getElementById('themeIcon');
            const label = document.getElementById('themeLabel');
            if (icon && label) {{
                if (theme === 'dark') {{
                    icon.textContent = '☀';
                    label.textContent = label.dataset.light;
                }} else {{
                    icon.textContent = '☾';
                    label.textContent = label.dataset.dark;
                }}
            }}
        }}

        function toggleTheme() {{
            document.body.classList.add('theme-anim');
            const cur = document.documentElement.getAttribute('data-theme') || document.body.getAttribute('data-theme');
            const next = cur === 'dark' ? 'light' : 'dark';
            localStorage.setItem('pagepilot-theme', next);
            applyTheme(next);
        }}

        (function init() {{
            const initial = document.documentElement.getAttribute('data-theme') || 'light';
            applyTheme(initial);
            if (/MicroMessenger/i.test(navigator.userAgent)) {{
                document.querySelectorAll('.btn-download').forEach(btn => {{
                    btn.addEventListener('click', e => {{
                        e.preventDefault();
                        document.getElementById('wechat-overlay').style.display = 'flex';
                    }});
                }});
            }}
        }})();
    </script>
</body>
</html>
"""


def render_root_page() -> str:
    """Root docs/index.html: Chinese-compliant default (with ICP filing) + automatic redirect/dropdown to /en/, /de/, /fr/, /es/."""
    base = render_single_locale_page("zh-Hans", is_root=True)
    # Inject gentle first-visit non-Chinese browser routing to /en/, /de/, /fr/, /es/ while keeping manual override & bots untouched
    router_js = """
            if (!sessionStorage.getItem('pp-lang-routed') && !/bot|crawl|spider/i.test(navigator.userAgent)) {
                sessionStorage.setItem('pp-lang-routed', '1');
                const navLang = (navigator.language || '').toLowerCase();
                if (navLang && !navLang.startsWith('zh')) {
                    if (navLang.startsWith('de')) window.location.replace('./de/');
                    else if (navLang.startsWith('fr')) window.location.replace('./fr/');
                    else if (navLang.startsWith('es')) window.location.replace('./es/');
                    else window.location.replace('./en/');
                }
            }
"""
    return base.replace("(function init() {", "(function init() {" + router_js, 1)


def update_legal_styles():
    # Update docs/site.css (used by docs/{en,zh-Hans,de,fr,es}/{privacy,terms}.html) to the warm 3.0 Painted Study palette
    site_css = """
:root {
  color-scheme: light;
  --bg: #F7F2E8;
  --card: #FCF9F2;
  --card-border: #DFD2BE;
  --text: #22170F;
  --muted: #5F5041;
  --accent: #2855D0;
  --accent-2: #9A682C;
}
@media (prefers-color-scheme: dark) {
  :root {
    color-scheme: dark;
    --bg: #140E09;
    --card: #1D150E;
    --card-border: rgba(221, 173, 115, 0.22);
    --text: #FAF4E8;
    --muted: #C6B49E;
    --accent: #6A92FF;
    --accent-2: #E0AB68;
  }
}
* { box-sizing: border-box; }
html { scroll-behavior: smooth; }
body {
  margin: 0;
  min-height: 100vh;
  font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Segoe UI", sans-serif;
  color: var(--text);
  background: var(--bg);
  line-height: 1.68;
}
a { color: var(--accent); }
.site-shell { width: min(100% - 32px, 920px); margin: 0 auto; }
.site-header { padding: 28px 0 12px; display: flex; align-items: center; justify-content: space-between; gap: 18px; }
.brand { color: var(--text); text-decoration: none; font-size: 1.25rem; font-weight: 750; font-family: "Literata", "New York", "Songti SC", Georgia, serif; }
.lang-nav { display: flex; flex-wrap: wrap; gap: 8px; justify-content: flex-end; }
.lang-nav a { padding: 5px 11px; border: 1px solid var(--card-border); border-radius: 999px; text-decoration: none; color: var(--muted); font-size: .85rem; background: var(--card); }
.lang-nav a[aria-current="page"] { color: var(--text); border-color: var(--accent-2); font-weight: 600; }
.legal { margin: 28px auto 72px; padding: clamp(24px, 5vw, 48px); background: var(--card); border: 1px solid var(--card-border); border-radius: 22px; box-shadow: 0 12px 32px rgba(34,20,8,0.06); }
.legal h1 { font-family: "Literata", "New York", "Songti SC", Georgia, serif; font-size: clamp(1.9rem, 4.5vw, 2.8rem); margin-top: 0; }
.legal h2 { font-family: "Literata", "New York", "Songti SC", Georgia, serif; margin-top: 32px; padding-bottom: 8px; border-bottom: 1px solid var(--card-border); font-size: 1.32rem; }
.legal p, .legal li { color: var(--muted); }
.legal li { margin: 8px 0; }
.meta { color: var(--muted); font-size: .95rem; }
footer { border-top: 1px solid var(--card-border); padding: 26px 0 42px; color: var(--muted); font-size: .9rem; }
.footer-links { display: flex; flex-wrap: wrap; gap: 16px; }
@media (max-width: 600px) {
  .site-header { align-items: flex-start; flex-direction: column; }
  .lang-nav { justify-content: flex-start; }
}
""".lstrip()
    (DOCS / "site.css").write_text(site_css, encoding="utf-8")

    # Warm up inline palette in root docs/privacy.html and docs/terms.html too
    for legal_name in ["privacy.html", "terms.html"]:
        p = DOCS / legal_name
        if not p.exists():
            continue
        txt = p.read_text(encoding="utf-8")
        txt = re.sub(
            r":root\s*\{[^}]+\}\s*@media\s*\(prefers-color-scheme:\s*dark\)\s*\{\s*:root\s*\{[^}]+\}\s*\}",
            """:root {
            --bg-color: #F7F2E8;
            --text-color: #22170F;
            --card-bg: #FCF9F2;
            --primary-color: #2855D0;
            --secondary-text: #5F5041;
            --border-color: #DFD2BE;
            --button-bg: #EFE6D6;
            --button-border: #C9B79C;
        }
        @media (prefers-color-scheme: dark) {
            :root {
                --bg-color: #140E09;
                --text-color: #FAF4E8;
                --card-bg: #1D150E;
                --primary-color: #6A92FF;
                --secondary-text: #C6B49E;
                --border-color: rgba(221, 173, 115, 0.22);
                --button-bg: #281D14;
                --button-border: rgba(221, 173, 115, 0.36);
            }
        }""",
            txt,
            count=1,
            flags=re.S,
        )
        p.write_text(txt, encoding="utf-8")

    # Update sitemap.xml lastmod
    sm = DOCS / "sitemap.xml"
    if sm.exists():
        sm.write_text(re.sub(r"<lastmod>[^<]+</lastmod>", "<lastmod>2026-12-16</lastmod>", sm.read_text(encoding="utf-8")), encoding="utf-8")


def main():
    (DOCS / "index.html").write_text(render_root_page(), encoding="utf-8")
    for loc in COPY:
        out_dir = DOCS / loc
        out_dir.mkdir(parents=True, exist_ok=True)
        (out_dir / "index.html").write_text(render_single_locale_page(loc, is_root=False), encoding="utf-8")
        print(f"Wrote docs/{loc}/index.html")
    update_legal_styles()
    # China compliance assertion on root & zh-Hans
    for cn_file in [DOCS / "index.html", DOCS / "zh-Hans" / "index.html"]:
        t = cn_file.read_text(encoding="utf-8")
        for forbidden in ["公开书库", "公版", "OPDS", "Gutenberg", "1.0.24", "最多 10 本"]:
            assert forbidden not in t, f"Forbidden term {forbidden!r} found in {cn_file}"
    print("All 6 website entry points + legal styles + sitemap built & CN-compliance verified!")


if __name__ == "__main__":
    main()
