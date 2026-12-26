#!/usr/bin/env python3
"""PagePilot 3.0 Custom Product Pages (CPP) Expansion Generator.

Generates 4 additional conversion-tailored 5-slide screenshot sets in the 3.0
"Painted Study" aesthetic across all 5 locales (zh-Hans, en-US, de-DE, fr-FR, es-ES)
and 3 iOS display types:
  - APP_IPHONE_65         (1242x2688)
  - APP_IPHONE_67         (1290x2796)
  - APP_IPAD_PRO_3GEN_129 (2048x2732)

New 3.0 Campaigns (strictly trademark-free for Guideline 5.2.5, zero "Free"
claims for Guideline 2.3.7, and zero public-catalog/OPDS mentions in zh-Hans):
  1. formats  -> EPUB, PDF & WebDAV Library
  2. turner   -> Wireless Page Turner & Clicker
  3. eyecare  -> Bedtime & Eye-Care Paper Reader
  4. quotes   -> Quote Postcards & Reading Notes
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import re
import shutil
import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import generate_store_screenshots_3 as store  # noqa: E402

CPP_DEVICES = ["APP_IPHONE_65", "APP_IPHONE_67", "APP_IPAD_PRO_3GEN_129"]

FORBIDDEN_TRADEMARKS = re.compile(
    r"\b(apple\s*watch|apple|ipad|iphone|macbook|imac|kindle|icloud)\b",
    re.IGNORECASE,
)
FORBIDDEN_FREE_CLAIMS = re.compile(
    r"(?<!hands-)(?<!touch-)\b(free|gratis|gratuits?|kostenlos)\b|免费",
    re.IGNORECASE,
)

CAMPAIGNS = {
    "formats": {
        "name": "EPUB, PDF & WebDAV Library",
        "out_dir": REPO / "screenshots" / "export" / "cpp-formats-3.0",
        "promotional_text": {
            "en-US": "Bring your entire personal library into a warm painted study: native EPUB, PDF, MOBI, AZW3, TXT, Calibre, WebDAV, Wi-Fi transfer, and web-to-book import with zero ads.",
            "zh-Hans": "把你的私人藏书摆进暖光手绘书房：原生支持 EPUB、PDF、MOBI、AZW3、TXT、Calibre、网页一键转书、Wi-Fi 无线传书与 WebDAV 云盘，无广告不逼登录。",
            "de-DE": "Bringe deine persönliche Bibliothek in ein warmes Lesezimmer: EPUB, PDF, MOBI, AZW3, TXT, Calibre, WebDAV, WLAN-Transfer und Web-zu-Buch – ganz ohne Werbung.",
            "fr-FR": "Réunissez votre bibliothèque dans un bureau peint chaleureux : EPUB, PDF, MOBI, AZW3, TXT, Calibre, WebDAV, transfert Wi-Fi et articles web, sans pub.",
            "es-ES": "Reúne tu biblioteca personal en un estudio pintado: EPUB, PDF, MOBI, AZW3, TXT, Calibre, WebDAV, envío Wi-Fi y artículos web sin anuncios.",
        },
        "search_keywords": {
            "zh-Hans": ["电子书", "pdf", "txt", "mobi", "azw3", "小说", "本地看书", "wifi传书", "webdav", "书架"],
            "en-US": ["txt", "pdf", "mobi", "azw3", "calibre", "opds"],
            "de-DE": ["pdf", "txt", "mobi", "azw3", "ebook", "opds"],
            "fr-FR": ["pdf", "txt", "mobi", "azw3", "ebook", "opds"],
            "es-ES": ["pdf", "txt", "mobi", "azw3", "ebook", "opds", "calibre"],
        },
        "slides": [
            ("01", lambda loc: "local_import", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {}),
            ("02", lambda loc: "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 52%"), {}),
            ("03", lambda loc: "paper_themes", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {"night": True}),
            ("04", lambda loc: "watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"night": True, "watch_stats": True}),
            ("05", lambda loc: "quote_postcard", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {}),
        ],
        "copy": {
            "zh-Hans": {
                "01": ("全格式本地书库 · WEBDAV", "EPUB / PDF / MOBI / AZW3 全支持", "支持本地导入、Calibre、网页转书、Wi-Fi 传书与 WebDAV 网盘"),
                "02": ("3.0 手绘暖光书房", "每一本私人藏书，都有精装质感", "橡木书立展示当前在读书，无广告不打扰、打开即续读"),
                "03": ("四套护眼纸感主题", "晨纸、羊皮、墨水与深夜模式", "考究衬线排印与柔和卷页，白天黑夜都能久看不累"),
                "04": ("抬腕隔空翻页 · 解放双手", "把手放进被窝，转表冠就能翻", "支持手表、蓝牙翻页器、音量键与定时自动翻页"),
                "05": ("书摘卡片盒 · 暖纸明信片", "好句子随手批注，一键出图", "划线与随笔本地妥善留存，生成暖纸质感书摘明信片"),
            },
            "en-US": {
                "01": ("EVERY FORMAT · CALIBRE & WEBDAV", "EPUB, PDF, MOBI & AZW3 Ready", "Import local files, Calibre, WebDAV, OPDS & Wi-Fi transfer."),
                "02": ("3.0 PAINTED STUDY DESK", "Your Personal Library, Framed Calmly", "Oak bookstands keep your current read ready with zero clutter."),
                "03": ("FOUR CALIBRATED PAPER THEMES", "Warm Paper by Day, Midnight at Night", "Editorial serif typography with gentle curl and live chapter ETA."),
                "04": ("WIRELESS HANDS-FREE READING", "Keep Your Hands Warm While Reading", "Flip pages from your wrist, Bluetooth clicker, volume keys or Auto-Turn."),
                "05": ("HIGHLIGHTS & QUOTE POSTCARDS", "Save Lines Worth Keeping Forever", "Collect notes by book and export warm-paper quote postcards."),
            },
            "de-DE": {
                "01": ("ALLE FORMATE · WEBDAV & OPDS", "EPUB, PDF & TXT auf einem Tisch", "Lokale Dateien, WebDAV, OPDS-Kataloge und schneller WLAN-Transfer."),
                "02": ("3.0 GEMALTER LESETISCH", "Deine Privatbibliothek voller Ruhe", "Holzständer halten dein aktuelles Buch griffbereit – ohne Werbung."),
                "03": ("VIER PAPIERTHEMEN", "Warmes Papier am Tag, OLED nachts", "Feine Buch-Typografie mit sanftem Umblättern und Restlesezeit."),
                "04": ("KABELLOS FREIHÄNDIG LESEN", "Blättern, ohne den Bildschirm zu berühren", "Steuerung am Handgelenk, per Bluetooth-Clicker, Lautstärke oder Auto."),
                "05": ("NOTIZEN & ZITAT-POSTKARTEN", "Bewahre deine besten Buchstellen", "Markierungen sammeln und als stilvolle Papier-Postkarte teilen."),
            },
            "fr-FR": {
                "01": ("TOUS FORMATS · WEBDAV & OPDS", "EPUB, PDF et TXT sur un seul bureau", "Fichiers locaux, WebDAV, catalogues OPDS et transfert Wi-Fi direct."),
                "02": ("BUREAU PEINT 3.0", "Votre bibliothèque, belle et sereine", "Lutrin en chêne pour votre livre en cours, sans publicité ni bruit."),
                "03": ("QUATRE PAPIERS CALIBRÉS", "Papier chaud le jour, Nuit OLED le soir", "Typographie éditoriale soignée avec temps restant du chapitre."),
                "04": ("LECTURE SANS FIL MAINS LIBRES", "Tournez les pages sans lever la main", "Commande au poignet, bague Bluetooth, volume ou défilement auto."),
                "05": ("NOTES & CARTES CITATION", "Gardez les passages qui comptent", "Archivez vos surlignages et partagez des cartes citation sur papier chaud."),
            },
            "es-ES": {
                "01": ("TODOS LOS FORMATOS · WEBDAV", "EPUB, PDF y TXT en un solo estudio", "Archivos locales, WebDAV, Calibre OPDS y envío Wi-Fi al instante."),
                "02": ("ESTUDIO PINTADO 3.0", "Tu biblioteca personal sin distracciones", "Atril de madera para tu lectura actual, sin anuncios ni cuentas."),
                "03": ("CUATRO TEMAS DE PAPEL", "Papel cálido de día y Noche OLED", "Tipografía editorial cuidada con giro suave y tiempo restante."),
                "04": ("LECTURA SIN MANOS NI CABLES", "Pasa página sin tocar la pantalla", "Control desde la muñeca, mando Bluetooth, volumen o giro automático."),
                "05": ("NOTAS Y POSTALES DE CITA", "Conserva tus mejores subrayados", "Reúne notas por libro y comparte postales cálidas de papel."),
            },
        },
    },
    "turner": {
        "name": "Wireless Page Turner & Clicker",
        "out_dir": REPO / "screenshots" / "export" / "cpp-turner-3.0",
        "promotional_text": {
            "en-US": "Read completely hands-free: flip pages with wrist controls, Bluetooth page turner rings, volume buttons, pace-matched Auto-Turn, or natural voice read-aloud.",
            "zh-Hans": "把双手彻底放回被窝：支持手表表冠、蓝牙翻页器、机身音量键、盲操大屏遥控、定速自动翻页与自然语音朗读，怎么舒服怎么翻。",
            "de-DE": "Lies komplett freihändig: Blättere per Handgelenk, Bluetooth-Seitenwender, Lautstärketasten, automatischem Lesetempo oder natürlicher Vorlesestimme.",
            "fr-FR": "Lisez vraiment mains libres : tournez les pages au poignet, par bague Bluetooth, touches de volume, défilement automatique ou lecture vocale naturelle.",
            "es-ES": "Lee totalmente manos libres: pasa páginas desde la muñeca, con anillo Bluetooth, botones de volumen, giro automático o lectura en voz alta.",
        },
        "search_keywords": {
            "zh-Hans": ["翻页器", "蓝牙", "音量键", "解放双手", "朗读", "有声书"],
            "en-US": ["hands-free", "turner", "bluetooth", "remote", "volume", "clicker"],
            "de-DE": ["freihändig", "fernbedienung", "seitenwender", "bluetooth"],
            "fr-FR": ["mains libres", "télécommande", "bluetooth"],
            "es-ES": ["manos libres", "mando", "bluetooth"],
        },
        "slides": [
            ("01", lambda loc: "all_ways_turn", ("chatgpt", "event_details_9x16.png", "warm", "center 56%"), {}),
            ("02", lambda loc: "reader_remote", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {}),
            ("03", lambda loc: "watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"night": True, "watch_stats": True}),
            ("04", lambda loc: "paper_themes", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {"night": True}),
            ("05", lambda loc: "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {}),
        ],
        "copy": {
            "zh-Hans": {
                "01": ("全外设翻页 · 解放双手", "蓝牙翻页器、音量键与自动翻页", "兼容蓝牙翻页戒、耳机、定时自动翻页与自然语音朗读"),
                "02": ("无线大屏遥控器", "平板放支架，随手盲按就能翻", "大面积触控盲操按键，单手轻点不看屏幕也能稳稳翻页"),
                "03": ("手表表冠 · 毫秒级响应", "冬天手缩被窝，抬腕即翻页", "底层重构低延迟无线连接，转一下表冠立刻翻到下一页"),
                "04": ("深夜护眼 · 防误触常亮", "床头暗光阅读，柔和不刺眼", "四套护眼纸感搭配常亮防误触，躺着看书更安心"),
                "05": ("3.0 手绘书房 · 全格式阅读", "EPUB、PDF、TXT 开箱即读", "支持本地导入、Wi-Fi 传书与 WebDAV，打造安静个人书桌"),
            },
            "en-US": {
                "01": ("EVERY HANDS-FREE WAY", "Bluetooth Clickers, Volume & Auto-Turn", "Works with page-turn rings, volume keys, Auto-Turn & natural voice."),
                "02": ("WIRELESS BLIND-TAP REMOTE", "Prop Your Screen, Flip Without Looking", "Oversized tactile remote controls built for relaxed stand reading."),
                "03": ("WRIST CROWN & TAP CONTROL", "Turn Pages Warm Under the Blankets", "Ultra-fast wireless wrist engine with zero screen taps needed."),
                "04": ("BEDTIME OLED & PAPER THEMES", "Gentle on Your Eyes Late at Night", "Four calibrated paper themes with Hands-Free screen lock."),
                "05": ("3.0 PAINTED STUDY DESK", "Your Books Waiting on a Quiet Desk", "Native EPUB, PDF & TXT with WebDAV, Wi-Fi Transfer & OPDS."),
            },
            "de-DE": {
                "01": ("ALLE FREIHAND-WEGE", "Bluetooth-Clicker, Lautstärke & Auto", "Kompatibel mit Seitenwender-Ringen, Tasten, Auto-Turn & Vorlesen."),
                "02": ("BLINDE FERNBEDIENUNG", "Bildschirm aufstellen, entspannt steuern", "Große Tastflächen zum Umblättern ohne hinzuschauen."),
                "03": ("STEUERUNG AM HANDGELENK", "Unter der Decke kabellos blättern", "Blitzschnelle Funkverbindung für müheloses Weiterblättern."),
                "04": ("AUGENSCHONEND BEI NACHT", "Warmes Papier & dunkler OLED-Modus", "Vier abgestimmte Papierthemen mit praktischer Bildschirmsperre."),
                "05": ("3.0 GEMALTES LESEZIMMER", "EPUB, PDF & TXT stilvoll lesen", "Lokaler Import, WLAN-Transfer, WebDAV und OPDS inklusive."),
            },
            "fr-FR": {
                "01": ("TOUTES LES VOIES MAINS LIBRES", "Bague Bluetooth, volume & défilement", "Compatible bagues tourne-page, touches volume, Auto-Turn et voix."),
                "02": ("TÉLÉCOMMANDE SANS REGARDER", "Posez l’écran, tournez à distance", "Grands boutons tactiles pensés pour lire sur support sans effort."),
                "03": ("COMMANDE AU POIGNET", "Tournez les pages sous la couette", "Liaison sans fil ultra-réactive pour enchaîner les chapitres."),
                "04": ("MODE NUIT & PAPIERS DOUX", "Confort visuel jusque tard le soir", "Quatre thèmes papier calibrés et maintien de l’écran actif."),
                "05": ("BUREAU PEINT 3.0", "EPUB, PDF et TXT dans un lieu calme", "Import local, WebDAV, transfert Wi-Fi et catalogues OPDS."),
            },
            "es-ES": {
                "01": ("TODAS LAS FORMAS SIN MANOS", "Mando Bluetooth, volumen y Auto-Turn", "Compatible con anillos pasa-página, botones de volumen y voz."),
                "02": ("MANDO TÁCTIL SIN MIRAR", "Apoya tu pantalla y pasa a distancia", "Botones amplios para leer en atril sin tocar el libro."),
                "03": ("CONTROL EN TU MUÑECA", "Pasa página sin sacar las manos", "Conexión inalámbrica instantánea para leer arropado en cama."),
                "04": ("MODO NOCHE Y PAPEL CÁLIDO", "Cuida tu vista antes de dormir", "Cuatro temas de papel calibrados con bloqueo de pantalla activo."),
                "05": ("ESTUDIO PINTADO 3.0", "EPUB, PDF y TXT listos al instante", "Importación local, WebDAV, envío Wi-Fi y catálogos OPDS."),
            },
        },
    },
    "eyecare": {
        "name": "Bedtime & Eye-Care Paper Reader",
        "out_dir": REPO / "screenshots" / "export" / "cpp-eyecare-3.0",
        "promotional_text": {
            "en-US": "Wind down before sleep with four eye-friendly paper themes — Morning Paper, Warm Sepia, E-Ink, and OLED Midnight — gentle page curl, and hands-free bedtime turning.",
            "zh-Hans": "为睡前与久读打造的护眼仿真阅读器：晨纸、羊皮、墨水屏、深夜黑四套调校纸感，搭配柔和仿真卷页与被窝隔空翻页，晚安读几页更放松。",
            "de-DE": "Entspannt lesen vor dem Einschlafen: vier augenschonende Papierthemen (Papier, Sepia, E-Ink & Nacht-OLED), sanftes Umblättern und freihändige Steuerung.",
            "fr-FR": "Lisez sereinement avant de dormir grâce à quatre papiers reposants (Papier, Sépia, Encre E et Nuit OLED), un tourné de page doux et la lecture mains libres.",
            "es-ES": "Relájate antes de dormir con cuatro temas de papel para cuidar la vista (Papel, Sepia, Tinta E y Noche OLED), paso de página suave y control sin manos.",
        },
        "search_keywords": {
            "zh-Hans": ["护眼", "仿真", "睡前"],
            "en-US": ["books"],
            "de-DE": ["bücher"],
            "fr-FR": ["liseuse", "livres"],
            "es-ES": ["libros"],
        },
        "slides": [
            ("01", lambda loc: "paper_themes", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {"night": True}),
            ("02", lambda loc: "watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"night": True, "watch_stats": True}),
            ("03", lambda loc: "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {}),
            ("04", lambda loc: "wall_journal", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {}),
            ("05", lambda loc: "quote_postcard", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 52%"), {}),
        ],
        "copy": {
            "zh-Hans": {
                "01": ("四套护眼纸感 · 仿真卷页", "白天温润纸感，深夜柔和护眼", "晨纸、羊皮、墨水屏与深夜纯黑，柔和卷页久读不累"),
                "02": ("睡前被窝伴读 · 隔空翻页", "关灯钻进被窝，不必伸手冻胳膊", "支持手表翻页、定时自动翻页与睡眠定时自动停"),
                "03": ("3.0 暖光台灯手绘书房", "打开就像坐进安静的夜读书桌", "精装书封面稳立木书立，无推送打扰、静心读完这一章"),
                "04": ("手绘墨点挂历 · 温和打卡", "记录每一个安静入睡前的读书夜", "不焦虑的连读挂历，看着墨点一天天连成阅读习惯"),
                "05": ("深夜书摘 · 暖纸明信片", "留住睡前打动你的那一句好话", "随手划线写下感悟，一键导出精装暖纸明信片"),
            },
            "en-US": {
                "01": ("FOUR EYE-CARE PAPER THEMES", "Warm Paper by Day, OLED Midnight", "Switch Morning Paper, Sepia, E-Ink & Midnight with gentle curl."),
                "02": ("COZY BEDTIME HANDS-FREE", "Read Under the Blankets in the Dark", "Flip pages from your wrist or set a gentle sleep timer."),
                "03": ("3.0 LAMPLIT PAINTED STUDY", "A Quiet Desk With Zero Distractions", "Your current book rests on an oak stand, ready to resume."),
                "04": ("CALM WALL READING CALENDAR", "Build a Peaceful Bedtime Ritual", "Hand-painted ink dots mark every evening you spent reading."),
                "05": ("NIGHT NOTES & POSTCARDS", "Keep the Lines That Stay With You", "Save bedtime highlights and share warm-paper quote cards."),
            },
            "de-DE": {
                "01": ("VIER AUGENSCHONENDE PAPIERE", "Warmes Papier & dunkler Nachtmodus", "Papier, Sepia, E-Ink und OLED-Nacht mit sanftem Umblättern."),
                "02": ("GEMÜTLICHES ABENDLESEN", "Im Bett lesen ohne kalte Hände", "Kabellos am Handgelenk blättern oder sanften Sleep-Timer nutzen."),
                "03": ("3.0 GEMALTES LESEZIMMER", "Dein ruhiger Schreibtisch im Lampenlicht", "Dein Buch wartet auf dem Holzständer – ganz ohne Ablenkung."),
                "04": ("RUHIGER WANDKALENDER", "Ein entspanntes Abendritual aufbauen", "Handgemalte Tintenpunkte feiern jeden Abend mit deinem Buch."),
                "05": ("ABENDNOTIZEN & POSTKARTEN", "Sätze bewahren, die nachklingen", "Markierungen sammeln und als edle Papier-Postkarte speichern."),
            },
            "fr-FR": {
                "01": ("QUATRE PAPIERS REPOSANTS", "Papier chaud le jour, Nuit OLED", "Papier, Sépia, Encre E et Nuit avec tourné de page tout en douceur."),
                "02": ("LECTURE DU SOIR MAINS LIBRES", "Lisez bien au chaud sous la couette", "Tournez les pages au poignet ou programmez un minuteur sommeil."),
                "03": ("BUREAU PEINT À LA LAMPE 3.0", "Un refuge calme loin des écrans vifs", "Votre livre repose sur son lutrin, prêt à reprendre la lecture."),
                "04": ("CALENDRIER MURAL APAISÉ", "Installez un rituel du soir serein", "Des points d’encre tracent chaque soirée passée à lire."),
                "05": ("CITATIONS DU SOIR EN CARTES", "Gardez les phrases qui apaisent", "Conservez vos passages favoris en cartes sur papier chaleureux."),
            },
            "es-ES": {
                "01": ("CUATRO PAPELES PARA TU VISTA", "Papel cálido de día y Noche OLED", "Papel, Sepia, Tinta E y Noche con paso de página suave."),
                "02": ("LECTURA NOCTURNA SIN MANOS", "Lee arropado sin tocar la pantalla", "Pasa páginas desde la muñeca o activa el temporizador de sueño."),
                "03": ("ESTUDIO PINTADO CON LÁMPARA", "Un refugio tranquilo antes de dormir", "Tu libro espera en el atril de madera, lejos del ruido diario."),
                "04": ("CALENDARIO MURAL SERENO", "Crea un hábito nocturno sin presión", "Puntos de tinta pintados a mano marcan cada noche de lectura."),
                "05": ("NOTAS Y POSTALES DE CITA", "Guarda las frases que te acompañan", "Subraya con calma y exporta postales de papel editorial."),
            },
        },
    },
    "quotes": {
        "name": "Quote Postcards & Reading Notes",
        "out_dir": REPO / "screenshots" / "export" / "cpp-quotes-3.0",
        "promotional_text": {
            "en-US": "Collect highlights, write quiet margin notes, and turn unforgettable lines into warm-paper Quote Postcards — alongside a hand-painted reading journal and timeless classics.",
            "zh-Hans": "把读过的动人句子装进专属书摘盒：彩色划线、随手批注，一键导出暖纸质感「书摘明信片」，搭配手绘阅读挂历与时长统计，留住每一次阅读印记。",
            "de-DE": "Sammle Markierungen, halte Gedanken fest und verwandle Lieblingssätze in edle Zitat-Postkarten auf warmem Papier – samt handgemaltem Lesejournal.",
            "fr-FR": "Rassemblez vos citations, ajoutez vos notes de lecture et créez de superbes cartes citation sur papier chaud, avec votre journal mural peint à la main.",
            "es-ES": "Reúne subrayados, escribe notas de lectura y convierte tus frases favoritas en postales cálidas de papel, junto a un diario pintado a mano y clásicos eternos.",
        },
        "search_keywords": {
            "zh-Hans": ["书摘", "笔记"],
            "en-US": ["quote", "classic"],
            "de-DE": ["zitate", "klassiker"],
            "fr-FR": ["classiques"],
            "es-ES": ["citas", "clásicos"],
        },
        "slides": [
            ("01", lambda loc: "quote_postcard", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {}),
            ("02", lambda loc: "wall_journal", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {}),
            ("03", lambda loc: "stats_desk", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {}),
            ("04", lambda loc: "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {}),
            ("05", lambda loc: "local_import" if loc == "zh-Hans" else "free_library", None, {}),
        ],
        "copy": {
            "zh-Hans": {
                "01": ("书摘卡片盒 · 暖纸明信片", "把打动你的金句，做成明信片", "多色划线与批注自动归档，一键导出精装纸感书摘卡"),
                "02": ("3.0 手绘阅读挂历", "读过的日子，全都挂在书房墙上", "每天读完点亮一滴墨印，记录真实、温暖的阅读轨迹"),
                "03": ("阅读统计 · 每一本的投入", "读了多久、读完几本清清楚楚", "按日周月年回看阅读节律，沉淀属于自己的读书档案"),
                "04": ("手绘书桌 · 沉浸读完每一本", "专注眼前这本，不被消息打扰", "暖色木书立展示实时进度，翻开即续读上次段落"),
                "05": ("全格式导入 · 随时随地记笔记", "EPUB、PDF、TXT 与网页转书", "支持本地导入、Wi-Fi 传书与 WebDAV，所有笔记跨端同步"),
            },
            "en-US": {
                "01": ("WARM-PAPER QUOTE POSTCARDS", "Turn Favorite Lines into Postcards", "Save highlights with margin notes and share editorial quote cards."),
                "02": ("3.0 PAINTED WALL CALENDAR", "Every Reading Day on Your Wall", "Hand-painted ink dots track your streak with quiet satisfaction."),
                "03": ("READING RHYTHM & INSIGHTS", "See Your Reading Life Unfold", "Day, week, month & year charts alongside per-book reading time."),
                "04": ("PAINTED STUDY DESK", "A Calm Desk for Deep Reading", "Keep your current book on a wooden stand with zero clutter."),
                "05": ("WORLD CLASSICS & PERSONAL FILES", "Timeless Classics, EPUB & PDF", "Browse curated world classics or import EPUB, PDF, TXT & OPDS."),
            },
            "de-DE": {
                "01": ("EDLE ZITAT-POSTKARTEN", "Lieblingssätze als Postkarte teilen", "Markierungen mit eigenen Notizen sammeln und stilvoll exportieren."),
                "02": ("3.0 GEMALTER WANDKALENDER", "Jeder Lesetag an deiner Wand", "Handgemalte Tintenpunkte halten deine Leseserie liebevoll fest."),
                "03": ("LESERHYTHMUS & STATISTIK", "Deine Lesezeit klar im Überblick", "Tages-, Wochen-, Monats- und Jahresübersicht pro Buch."),
                "04": ("GEMALTER LESETISCH", "Ruhe für tiefes, konzentriertes Lesen", "Dein aktuelles Buch ruht griffbereit auf dem Holzständer."),
                "05": ("WELTKLASSIKER & EIGENE BÜCHER", "Zeitlose Klassiker, EPUB & PDF", "Entdecke Weltklassiker oder importiere EPUB, PDF, TXT & OPDS."),
            },
            "fr-FR": {
                "01": ("CARTES CITATION SUR PAPIER", "Vos plus belles phrases en cartes", "Surlignez, annotez et partagez des cartes citation éditoriales."),
                "02": ("CALENDRIER MURAL PEINT 3.0", "Chaque jour de lecture au mur", "Des points d’encre peints à la main célèbrent votre régularité."),
                "03": ("RYTHME & TEMPS DE LECTURE", "Suivez le fil de vos lectures", "Bilans jour, semaine, mois et année avec temps passé par livre."),
                "04": ("BUREAU PEINT 3.0", "Un espace apaisé pour bien lire", "Votre livre en cours reste posé sur son lutrin en bois."),
                "05": ("CLASSIQUES & LIVRES PERSONNELS", "Grands classiques, EPUB et PDF", "Parcourez des classiques intemporels ou importez EPUB, PDF & OPDS."),
            },
            "es-ES": {
                "01": ("POSTALES DE CITA · OBSIDIAN", "Tus citas en postales y Obsidian", "Guarda subrayados con notas y sincroniza con Obsidian o Notion."),
                "02": ("CALENDARIO PINTADO 3.0", "Cada día leído en tu pared", "Puntos de tinta pintados a mano siguen tu racha con calma."),
                "03": ("RITMO Y ESTADÍSTICAS", "Mira crecer tu hábito de lectura", "Gráficos por día, semana, mes y año y tiempo dedicado a cada libro."),
                "04": ("ESTUDIO PINTADO 3.0", "Un escritorio sereno para leer", "Tu libro actual espera en el atril de madera sin distracciones."),
                "05": ("CLÁSICOS Y ARCHIVOS PROPIOS", "Clásicos eternos, EPUB, MOBI y PDF", "Explora clásicos o importa EPUB, PDF, MOBI, AZW3 y OPDS."),
            },
        },
    },
    "audiobook": {
        "name": "AI Voice & Lyrics Book Reader",
        "out_dir": REPO / "screenshots" / "export" / "cpp-audiobook-3.0",
        "promotional_text": {
            "en-US": "Turn any EPUB, PDF, MOBI or TXT book into a studio audiobook: live sentence-synced lyrics, 10 built-in AI voice providers, sleep timer, and seamless read-to-listen handoff.",
            "zh-Hans": "把每本 EPUB、PDF、MOBI、AZW3 变成沉浸有声书：歌词级逐句高亮滚动、内置 10 大 AI 语音引擎、本章结束睡前定时，看书听书无缝衔接。",
            "de-DE": "Verwandle jedes EPUB, PDF, MOBI oder TXT in ein Hörbuch: satzgenaue Live-Textzeilen, 10 KI-Stimmenanbieter, Einschlaftimer und fließender Wechsel.",
            "fr-FR": "Transformez vos EPUB, PDF, MOBI et TXT en livres audio : paroles synchronisées phrase par phrase, 10 moteurs vocaux IA et minuteur de veille.",
            "es-ES": "Convierte cualquier EPUB, PDF, MOBI o TXT en audiolibro: texto sincronizado frase a frase, 10 voces IA integradas y temporizador de sueño.",
        },
        "search_keywords": {
            "zh-Hans": ["听书", "语音朗读", "有声书", "tts", "ai朗读", "朗读", "电子书朗读"],
            "en-US": ["audiobook", "text to speech", "read aloud", "tts reader", "epub tts", "ai voice reader"],
            "de-DE": ["hörbuch", "vorlesen", "text to speech", "tts"],
            "fr-FR": ["livre audio", "lecture vocale", "synthese vocale", "tts"],
            "es-ES": ["audiolibro", "leer en voz alta", "texto a voz", "tts"],
        },
        "slides": [
            ("01", lambda loc: "ai_listening", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 48%"), {}),
            ("02", lambda loc: "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 52%"), {}),
            ("03", lambda loc: "local_import", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {}),
            ("04", lambda loc: "paper_themes", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {"night": True}),
            ("05", lambda loc: "quote_postcard", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {}),
        ],
        "copy": {
            "zh-Hans": {
                "01": ("AI 歌词级听书 · 10 大语音引擎", "像听音乐一样听整本书", "逐句高亮同步滚动，内置 Azure、豆包、ElevenLabs 等 10 大 AI 语音"),
                "02": ("全格式书房 · 看听无缝衔接", "随时切回书页，进度精准同步", "原生支持 EPUB、PDF、MOBI、AZW3、TXT，无广告不打扰"),
                "03": ("本地导入 · WI-FI · WEBDAV", "私人书库一键上桌开听", "支持文件导入、Calibre、网页转书、Wi-Fi 传书与 WebDAV"),
                "04": ("四套护眼纸感 · 睡前定时", "读累了闭眼听，本章结束自动停", "柔和深夜纸感与睡前定时，陪你安心入睡"),
                "05": ("书摘卡片盒 · OBSIDIAN & NOTION", "好句子随手存，一键同步笔记", "划线批注生成暖纸明信片，直连 Obsidian 与 Notion"),
            },
            "en-US": {
                "01": ("AI VOICE & LIVE LYRICS PLAYER", "Turn Any Book Into an Audiobook", "Sentence-synced lyrics with Azure, ElevenLabs, OpenAI & 7 more voices."),
                "02": ("EPUB · PDF · MOBI · AZW3 · TXT", "Switch Between Reading & Listening", "Every personal book on one lamp-lit oak desk with zero ads."),
                "03": ("LOCAL IMPORT · CALIBRE · WEBDAV", "Bring Your Entire Library Along", "Import files, Calibre servers, WebDAV, Wi-Fi transfer & web articles."),
                "04": ("BEDTIME SLEEP TIMER & PAPER UI", "Close Your Eyes, Stop at Chapter End", "Calibrated Midnight paper theme paired with smart chapter sleep timer."),
                "05": ("NOTES · OBSIDIAN & NOTION SYNC", "Capture Quotes & Sync Everywhere", "Export warm-paper quote postcards or sync directly to Obsidian & Notion."),
            },
            "de-DE": {
                "01": ("KI-STIMMEN · LIVE-TEXTZEILEN", "Jedes Buch als Hörbuch erleben", "Satzgenaues Mitlesen mit Azure, ElevenLabs, OpenAI & 7 weiteren."),
                "02": ("EPUB · PDF · MOBI · AZW3 · TXT", "Nahtlos zwischen Lesen & Hören", "Alle eigenen Bücher auf einem warmen Lesetisch – ohne Werbung."),
                "03": ("LOKAL · CALIBRE · WEBDAV", "Deine Bibliothek immer dabei", "Importiere Dateien, Calibre, WebDAV, WLAN-Transfer & Webartikel."),
                "04": ("EINSCHLAFTIMER & PAPIERTHEMEN", "Augen zu, Stopp am Kapitelende", "Sanftes Nachtpapier kombiniert mit smartem Kapitel-Timer."),
                "05": ("NOTIZEN · OBSIDIAN & NOTION", "Zitate sichern & synchronisieren", "Teile Zitat-Postkarten oder exportiere direkt zu Obsidian & Notion."),
            },
            "fr-FR": {
                "01": ("VOIX IA · PAROLES EN DIRECT", "Écoutez chaque livre comme un studio", "Surlignage phrase par phrase avec Azure, ElevenLabs, OpenAI & 7 autres."),
                "02": ("EPUB · PDF · MOBI · AZW3 · TXT", "Passez de la lecture à l’écoute", "Tous vos livres sur un bureau chaleureux, sans publicité."),
                "03": ("IMPORT LOCAL · CALIBRE · WEBDAV", "Toute votre bibliothèque à portée", "Fichiers locaux, Calibre, WebDAV, transfert Wi-Fi et articles web."),
                "04": ("MINUTEUR NUIT & PAPIERS DOUX", "Fermez les yeux, arrêt fin de chapitre", "Mode nuit apaisant et minuteur intelligent pour s’endormir."),
                "05": ("NOTES · OBSIDIAN & NOTION", "Gardez vos passages clés partout", "Cartes citation sur papier chaud et synchro Obsidian ou Notion."),
            },
            "es-ES": {
                "01": ("VOZ IA · LETRA SINCRONIZADA", "Escucha cualquier libro al instante", "Frase sincronizada con Azure, ElevenLabs, OpenAI y 7 voces más."),
                "02": ("EPUB · PDF · MOBI · AZW3 · TXT", "Alterna entre leer y escuchar", "Tu biblioteca personal en un escritorio cálido sin anuncios."),
                "03": ("IMPORTACIÓN · CALIBRE · WEBDAV", "Toda tu biblioteca lista para oír", "Archivos locales, Calibre, WebDAV, envío Wi-Fi y artículos web."),
                "04": ("TEMPORIZADOR Y PAPEL NOCTURNO", "Cierra los ojos, pausa al fin del cap.", "Tema nocturno suave con temporizador inteligente de lectura."),
                "05": ("NOTAS · OBSIDIAN Y NOTION", "Guarda citas y sincroniza notas", "Crea postales de cita o exporta directo a Obsidian y Notion."),
            },
        },
    },
}


def validate_compliance() -> None:
    """Enforce Guideline 5.2.5 (no trademarks), 2.3.7 (no Free), and CN rules."""
    for key, camp in CAMPAIGNS.items():
        if FORBIDDEN_TRADEMARKS.search(camp["name"]):
            raise ValueError(f"Trademark in CPP name {key}: {camp['name']}")
        if FORBIDDEN_FREE_CLAIMS.search(camp["name"]):
            raise ValueError(f"Free claim in CPP name {key}: {camp['name']}")
        for loc, promo in camp["promotional_text"].items():
            if FORBIDDEN_TRADEMARKS.search(promo):
                raise ValueError(f"Trademark in promo {key}/{loc}: {promo}")
            if FORBIDDEN_FREE_CLAIMS.search(promo):
                raise ValueError(f"Free claim in promo {key}/{loc}: {promo}")
            if loc == "zh-Hans" and re.search(r"公开书库|公版|opds", promo, re.IGNORECASE):
                raise ValueError(f"CN forbidden term in promo {key}/{loc}: {promo}")
        for loc, slides_map in camp["copy"].items():
            for num, tup in slides_map.items():
                joined = " ".join(tup)
                if FORBIDDEN_TRADEMARKS.search(joined):
                    raise ValueError(f"Trademark in copy {key}/{loc}/{num}: {joined}")
                if FORBIDDEN_FREE_CLAIMS.search(joined):
                    raise ValueError(f"Free claim in copy {key}/{loc}/{num}: {joined}")
                if loc == "zh-Hans" and re.search(r"公开书库|公版|opds", joined, re.IGNORECASE):
                    raise ValueError(f"CN forbidden term in copy {key}/{loc}/{num}: {joined}")


def main() -> None:
    validate_compliance()
    ap = argparse.ArgumentParser()
    ap.add_argument("--campaigns", nargs="*", default=list(CAMPAIGNS), choices=list(CAMPAIGNS))
    ap.add_argument("--locales", nargs="*", default=store.LOCALES)
    ap.add_argument("--devices", nargs="*", default=CPP_DEVICES)
    ap.add_argument("--slides", nargs="*", default=None)
    ap.add_argument("--bg-dir", default=str(store.DEFAULT_BG_DIR))
    ap.add_argument("--workers", type=int, default=6)
    ap.add_argument("--dump-manifest", action="store_true")
    a = ap.parse_args()

    if a.dump_manifest:
        manifest = {
            k: {
                "name": v["name"],
                "out_dir": str(v["out_dir"]),
                "promotional_text": v["promotional_text"],
                "search_keywords": v["search_keywords"],
            }
            for k, v in CAMPAIGNS.items()
            if k in a.campaigns
        }
        print(json.dumps(manifest, ensure_ascii=False, indent=2))
        return

    store.BG_DIR = Path(a.bg_dir)
    tmp = Path(tempfile.mkdtemp(prefix="pp_cpp_exp3_"))
    try:
        jobs = []
        for camp_key in a.campaigns:
            camp = CAMPAIGNS[camp_key]
            out_root = camp["out_dir"]
            for loc in a.locales:
                for dev in a.devices:
                    for num, scene_fn, bg_override, variant in camp["slides"]:
                        if a.slides and num not in a.slides:
                            continue
                        scene = scene_fn(loc)
                        bg = bg_override
                        if bg is None:
                            if loc == "zh-Hans":
                                bg = ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%")
                            else:
                                bg = ("chatgpt", "bg_garden_library_9x16.png", "garden", "center 56%")
                        copy_tuple = camp["copy"][loc][num]
                        html_doc = store.build_slide_html(
                            loc,
                            dev,
                            scene,
                            copy_tuple,
                            backdrop_override=bg,
                            variant=variant,
                        )
                        store.assert_cn_compliance(loc, html_doc, f"cpp-{camp_key}-3.0/{loc}/{dev}/{num}")
                        out_file = out_root / loc / dev / f"{num}.png"
                        jobs.append((html_doc, out_file, store.DEVICES[dev], tmp))
        print(f"Rendering {len(jobs)} CPP expansion screenshots across {a.campaigns}", flush=True)
        with concurrent.futures.ThreadPoolExecutor(max_workers=a.workers) as ex:
            for i, p in enumerate(ex.map(store.render, jobs), 1):
                if i % 25 == 0 or i == len(jobs):
                    print(f"  [{i}/{len(jobs)}] {p}", flush=True)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
