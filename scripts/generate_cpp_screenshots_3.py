#!/usr/bin/env python3
"""PagePilot 3.0 Custom Product Pages (CPP) Screenshot Generator.

Generates 5-slide conversion-tailored screenshot sets in the 3.0 "painted study"
aesthetic with bespoke ChatGPT oil-painted backdrops across all 5 locales
(zh-Hans, en-US, de-DE, fr-FR, es-ES) and 3 iOS display types:
  - APP_IPHONE_65         (1242x2688)
  - APP_IPHONE_67         (1290x2796)
  - APP_IPAD_PRO_3GEN_129 (2048x2732)

Campaigns:
  1. cpp-watch-3.0 (192ab39b-8e1a-4272-b228-35c93be39de3) — Apple Watch Remote
  2. cpp-ipad-3.0  (66d6fe11-f65e-417f-a1f8-db8f99735a7e) — iPad Immersive Reading
  3. cpp-stats-3.0 (a9b51bf7-086f-497b-a973-1cd1a08ae362) — Reading Stats & Habits

China compliance (zh-Hans):
  - ZERO mention of 公开书库, 公版, or OPDS anywhere in zh-Hans across all 3 CPPs!
"""

from __future__ import annotations

import argparse
import concurrent.futures
import shutil
import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import generate_store_screenshots_3 as store  # noqa: E402

CPP_DEVICES = ["APP_IPHONE_65", "APP_IPHONE_67", "APP_IPAD_PRO_3GEN_129"]

# ---------------------------------------------------------------------------
# Campaign Definitions: (num, scene_fn(locale), backdrop_tuple, variant_dict)
# ---------------------------------------------------------------------------
CAMPAIGNS = {
    "watch": {
        "cpp_id": "192ab39b-8e1a-4272-b228-35c93be39de3",
        "out_dir": REPO / "screenshots" / "export" / "cpp-watch-3.0",
        "slides": [
            ("01", lambda loc: "watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"night": True, "watch_stats": True}),
            ("02", lambda loc: "watch_setup", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {}),
            ("03", lambda loc: "reader_remote", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {}),
            ("04", lambda loc: "all_ways_turn", ("chatgpt", "event_details_9x16.png", "warm", "center 58%"), {}),
            ("05", lambda loc: "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {}),
        ],
        "copy": {
            "zh-Hans": {
                "01": ("APPLE WATCH 被窝翻页", "手缩在被窝，抬腕即翻页", "轻转表冠或轻点表盘，隔空遥控 iPhone 与 iPad"),
                "02": ("即连即用 · 表冠与轻点", "一秒连上手表，顺手就翻", "支持表冠旋转与大按钮盲按，防误触常亮不息屏"),
                "03": ("手机变身大屏遥控器", "iPad 放支架，手机盲操翻", "单手握持大面积翻页键，远距离护眼阅读更轻松"),
                "04": ("全方式解放双手", "音量键、翻页器与自动翻页", "兼容蓝牙翻页戒、定时自动翻页与自然语音朗读"),
                "05": ("3.0 手绘暖光书房", "EPUB、PDF、TXT 静谧书桌", "支持本地导入、Wi-Fi 传书、WebDAV 与多端同步"),
            },
            "en-US": {
                "01": ("APPLE WATCH REMOTE", "Turn Pages Under the Blankets", "Tap your wrist or rotate the Crown to flip iPhone & iPad."),
                "02": ("CROWN & TAP CONTROL", "Instant Wrist Pairing, Zero Effort", "Large tactile wrist controls with Hands-Free screen lock."),
                "03": ("IPHONE REMOTE FOR IPAD", "Prop Up iPad, Flip from iPhone", "Turn your iPhone into a blind-tap remote for iPad & Mac."),
                "04": ("EVERY HANDS-FREE WAY", "Volume Keys, Clickers & Auto-Turn", "Bluetooth page rings, pace-matched Auto-Turn & Voice TTS."),
                "05": ("3.0 PAINTED STUDY DESK", "Your Books on a Lamp-Lit Desk", "EPUB, PDF & TXT synced seamlessly across Apple devices."),
            },
            "de-DE": {
                "01": ("APPLE WATCH FERNBEDIENUNG", "Unter der Decke per Uhr blättern", "Digital Crown drehen oder tippen – iPhone & iPad blättern."),
                "02": ("KRONE & TIPP-STEUERUNG", "Sofort verbunden am Handgelenk", "Große Tasten am Handgelenk und Freihand-Modus ohne Sperre."),
                "03": ("IPHONE-REMOTE FÜR IPAD", "iPad aufstellen, per iPhone blättern", "Nutze dein iPhone als blinde Fernbedienung für iPad & Mac."),
                "04": ("ALLE FREIHAND-MODI", "Lautstärke, Clicker & Auto-Turn", "Bluetooth-Ringe, automatisches Blättern und Vorlesestimme."),
                "05": ("3.0 GEMALTER LESETISCH", "Dein Lesezimmer im Lampenlicht", "EPUB, PDF & TXT synchron auf all deinen Apple-Geräten."),
            },
            "fr-FR": {
                "01": ("TÉLÉCOMMANDE APPLE WATCH", "Tournez les pages sous la couette", "Un tour de couronne ou un toucher pilote l’iPhone et l’iPad."),
                "02": ("COURONNE & TOUCHER", "Connexion au poignet instantanée", "Grands boutons au poignet et écran maintenu éveillé."),
                "03": ("TÉLÉCOMMANDE POUR IPAD", "Posez l’iPad, pilotez à l’iPhone", "Transformez l’iPhone en télécommande sans regarder l’écran."),
                "04": ("LECTURE MAINS LIBRES", "Volume, Bluetooth & Auto-Turn", "Bagues Bluetooth, défilement automatique et lecture vocale."),
                "05": ("BUREAU PEINT 3.0", "Vos livres sous la lampe du bureau", "EPUB, PDF et TXT synchronisés sur tous vos appareils Apple."),
            },
            "es-ES": {
                "01": ("MANDO EN APPLE WATCH", "Pasa páginas bajo las mantas", "Gira la corona o toca tu reloj para controlar iPhone y iPad."),
                "02": ("CORONA DIGITAL Y TOQUE", "Conexión al instante en tu muñeca", "Botones amplios en la muñeca y pantalla activa manos libres."),
                "03": ("MANDO IPHONE PARA IPAD", "Apoya el iPad, gira con el iPhone", "Usa tu iPhone como mando táctil sin mirar para iPad y Mac."),
                "04": ("TODAS LAS VÍAS SIN MANOS", "Volumen, mando Bluetooth y Auto", "Anillos Bluetooth, giro automático a tu ritmo y voz TTS."),
                "05": ("ESTUDIO PINTADO 3.0", "Tus libros a la luz de la lámpara", "EPUB, PDF y TXT sincronizados en todos tus equipos Apple."),
            },
        },
    },
    "ipad": {
        "cpp_id": "66d6fe11-f65e-417f-a1f8-db8f99735a7e",
        "out_dir": REPO / "screenshots" / "export" / "cpp-ipad-3.0",
        "slides": [
            ("01", lambda loc: "ipad_watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"watch_stats": True}),
            ("02", lambda loc: "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {}),
            ("03", lambda loc: "paper_themes", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {"night": True}),
            ("04", lambda loc: "local_import" if loc == "zh-Hans" else "free_library", None, {}),
            ("05", lambda loc: "quote_postcard", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {}),
        ],
        "copy": {
            "zh-Hans": {
                "01": ("IPAD 支架远读 · 隔空翻页", "iPad 放上支架，抬腕就能翻", "Apple Watch 与 iPhone 无线联动，大屏阅读不必伸手"),
                "02": ("3.0 大屏手绘书房", "专为 iPad 打造的静谧书桌", "宽阔封面书架与沉浸排版，重拾纸质精装书质感"),
                "03": ("四套纸感 · 深夜护眼翻页", "晨纸、羊皮、墨水与深夜模式", "考究衬线排版与柔和卷页，实时估算本章剩余时长"),
                "04": ("全格式本地书库 · WEBDAV", "EPUB、PDF、TXT 无线传上桌", "支持文件批量导入、网页转书、Wi-Fi 传书与 WebDAV"),
                "05": ("手绘挂历 · 书摘明信片", "划过的金句，做成暖纸明信片", "大屏批注自动同步，一键导出精装书摘卡片分享"),
            },
            "en-US": {
                "01": ("TABLETOP STAND · REMOTE TURN", "Prop Up iPad, Flip from Wrist", "Control iPad wirelessly from Apple Watch or iPhone."),
                "02": ("3.0 PAINTED DESK STUDY", "A Spacious Study Built for iPad", "Tactile oak bookshelves and calm full-screen bookstands."),
                "03": ("4 PAPER THEMES · NIGHT CURL", "Warm Paper by Day, OLED by Night", "Switch Paper, Sepia, E-Ink & Midnight with live time left."),
                "04": ("WORLD CLASSICS · EPUB & PDF", "Every Format & Timeless Classics", "EPUB, PDF, TXT, WebDAV, Wi-Fi Transfer & OPDS catalogs."),
                "05": ("JOURNAL & QUOTE POSTCARDS", "Turn Highlights into Postcards", "Frame favorite passages on warm paper cards ready to share."),
            },
            "de-DE": {
                "01": ("TISCHSTÄNDER · FERNSTEUERUNG", "iPad aufstellen, kabellos blättern", "Steuere dein iPad entspannt per Apple Watch oder iPhone."),
                "02": ("3.0 GEMALTES LESEZIMMER", "Wie gemacht fürs große Display", "Großzügige Holzregale und ruhige Buch-Typografie."),
                "03": ("4 PAPIERSTILE · NACHTMODUS", "Warmes Papier & sanftes Nachtlicht", "Papier, Sepia, E-Ink und Nachtmodus mit Live-Restlesezeit."),
                "04": ("KLASSIKER · EPUB & PDF", "Alle Formate & Weltklassiker", "EPUB, PDF, TXT, WebDAV, WLAN-Transfer und OPDS-Kataloge."),
                "05": ("JOURNAL & ZITAT-POSTKARTEN", "Markierungen als edle Postkarten", "Lieblingssätze auf warmem Büttenpapier speichern und teilen."),
            },
            "fr-FR": {
                "01": ("LECTURE SUR SUPPORT · SANS FIL", "Posez l’iPad, tournez à distance", "Pilotez l’iPad sans effort depuis l’Apple Watch ou l’iPhone."),
                "02": ("BUREAU PEINT GRAND ÉCRAN 3.0", "Un grand bureau pensé pour l’iPad", "Bibliothèque spacieuse en bois et typographie éditoriale."),
                "03": ("4 PAPIERS · MODE NUIT DOUX", "Papier chaud le jour, Nuit apaisée", "Papier, Sépia, Encre E et Nuit avec temps restant en direct."),
                "04": ("CLASSIQUES · EPUB & PDF", "Tous vos formats & classiques", "EPUB, PDF, TXT, WebDAV, transfert Wi-Fi et catalogues OPDS."),
                "05": ("CARNET & CARTES CITATION", "Vos passages en cartes postales", "Transformez chaque citation en carte éditoriale à partager."),
            },
            "es-ES": {
                "01": ("LECTURA EN ATRIL · SIN CABLES", "Apoya el iPad, pasa sin tocarlo", "Controla el iPad a distancia con tu Apple Watch o iPhone."),
                "02": ("ESTUDIO PINTADO 3.0", "Diseñado para la gran pantalla", "Estanterías amplias de madera y lectura serena a pantalla completa."),
                "03": ("4 PAPELES · MODO NOCHE", "Papel cálido de día y Noche OLED", "Papel, Sepia, Tinta E y Noche con cálculo de tiempo restante."),
                "04": ("CLÁSICOS · EPUB Y PDF", "Todos tus formatos y clásicos", "EPUB, PDF, TXT, WebDAV, envío Wi-Fi y catálogos OPDS."),
                "05": ("DIARIO Y POSTALES DE CITA", "Tus citas en postales de papel", "Convierte cualquier subrayado en una postal lista para enviar."),
            },
        },
    },
    "stats": {
        "cpp_id": "a9b51bf7-086f-497b-a973-1cd1a08ae362",
        "out_dir": REPO / "screenshots" / "export" / "cpp-stats-3.0",
        "slides": [
            ("01", lambda loc: "wall_journal", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {}),
            ("02", lambda loc: "stats_desk", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {}),
            ("03", lambda loc: "quote_postcard", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {}),
            ("04", lambda loc: "study_desk", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {}),
            ("05", lambda loc: "watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"night": True, "watch_stats": True}),
        ],
        "copy": {
            "zh-Hans": {
                "01": ("3.0 手绘阅读挂历", "读过的每一天，都挂在墙上", "墨点日历直观记录连读天数，养成不焦虑的阅读习惯"),
                "02": ("阅读节律 · 每日目标统计", "读了多久、读了哪本一目了然", "按日周月年回看阅读时长分布，稳步达成每日目标"),
                "03": ("书摘卡片盒 · 暖纸明信片", "留住打动你的每一句书摘", "随时检索划线与睡前随笔，一键生成精美书摘明信片"),
                "04": ("手绘书桌 · 专注当下这一本", "正在读的书，永远摆在眼前", "暖光书立展示当前进度，翻开就能接着上次读"),
                "05": ("睡前隔空翻页 · 轻松打卡", "躺进被窝，也能完成今日阅读", "深夜护眼模式配合手表翻页，睡前安心读完最后一章"),
            },
            "en-US": {
                "01": ("3.0 PAINTED WALL CALENDAR", "See Every Reading Day on the Wall", "Ink dots mark your daily reading streak without pressure."),
                "02": ("READING RHYTHM & DAILY GOAL", "Know How Long & When You Read", "Day, week, month & year charts plus time spent per book."),
                "03": ("QUOTE BOX & POSTCARDS", "Keep the Lines That Moved You", "Save highlights with notes and share warm-paper postcards."),
                "04": ("PAINTED STUDY · ONE BOOK FOCUS", "Keep Your Current Book Front & Center", "Your book waits on the wooden stand so returning feels effortless."),
                "05": ("HANDS-FREE BEDTIME HABIT", "Finish Your Daily Goal in Bed", "Night OLED paper and Apple Watch turns make bedtime calm."),
            },
            "de-DE": {
                "01": ("3.0 GEMALTER WANDKALENDER", "Jeder Lesetag sichtbar an der Wand", "Tintenpunkte zeigen deine Leseserie – ruhig und motivierend."),
                "02": ("LESERHYTHMUS & TAGESZIEL", "Lesezeit & Bücher klar im Blick", "Statistiken für Tag, Woche, Monat und Jahr samt Buchverteilung."),
                "03": ("ZITATBOX & POSTKARTEN", "Bewahre Sätze, die dich bewegen", "Markierungen mit Notizen sammeln und als Postkarte teilen."),
                "04": ("LESETISCH · FOKUS AUFS BUCH", "Dein aktuelles Buch immer im Blick", "Auf dem Holzständer wartet dein Buch direkt zum Weiterlesen."),
                "05": ("ENTSPANNTES ABENDRITUAL", "Tagesziel gemütlich im Bett schaffen", "Nachtpapier und Apple Watch machen das Abendlesen mühelos."),
            },
            "fr-FR": {
                "01": ("CALENDRIER MURAL PEINT 3.0", "Chaque jour de lecture sur le mur", "Des points d’encre tracent votre série jour après jour."),
                "02": ("RYTHME & OBJECTIF QUOTIDIEN", "Visualisez votre temps de lecture", "Bilans jour, semaine, mois, année et temps passé par livre."),
                "03": ("BOÎTE À CITATIONS & CARTES", "Gardez les phrases qui comptent", "Archivez vos notes et partagez d’élégantes cartes citation."),
                "04": ("BUREAU PEINT · UN LIVRE À LA FOIS", "Votre lecture en cours au premier plan", "Posé sur son lutrin en bois, votre livre vous attend chaque soir."),
                "05": ("RITUEL DU SOIR MAINS LIBRES", "Bouclez votre objectif sous la couette", "Mode Nuit et Apple Watch pour lire paisiblement au lit."),
            },
            "es-ES": {
                "01": ("CALENDARIO PINTADO 3.0", "Cada día leído, colgado en la pared", "Puntos de tinta marcan tu racha diaria con serenidad."),
                "02": ("RITMO Y META DIARIA", "Mira cuánto lees en cada libro", "Gráficos por día, semana, mes y año junto a tu meta diaria."),
                "03": ("CAJA DE CITAS Y POSTALES", "Guarda las frases que te marcan", "Reúne subrayados con notas y compártelos en postales cálidas."),
                "04": ("ESTUDIO PINTADO · UN LIBRO A LA VEZ", "Tu lectura actual siempre a la vista", "Tu libro espera en el atril de madera para retomar sin esfuerzo."),
                "05": ("HÁBITO NOCTURNO SIN MANOS", "Cumple tu meta diaria en la cama", "Modo Noche y Apple Watch para cerrar el día leyendo en paz."),
            },
        },
    },
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--campaigns", nargs="*", default=list(CAMPAIGNS), choices=list(CAMPAIGNS))
    ap.add_argument("--locales", nargs="*", default=store.LOCALES)
    ap.add_argument("--devices", nargs="*", default=CPP_DEVICES)
    ap.add_argument("--slides", nargs="*", default=None)
    ap.add_argument("--bg-dir", default=str(store.DEFAULT_BG_DIR))
    ap.add_argument("--workers", type=int, default=6)
    a = ap.parse_args()

    store.BG_DIR = Path(a.bg_dir)
    tmp = Path(tempfile.mkdtemp(prefix="pp_cpp3_"))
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
                        # Resolve backdrop when None (e.g. cpp-ipad slide 04 CN vs Intl)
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
        print(f"Rendering {len(jobs)} CPP 3.0 screenshots across {a.campaigns}", flush=True)
        with concurrent.futures.ThreadPoolExecutor(max_workers=a.workers) as ex:
            for i, p in enumerate(ex.map(store.render, jobs), 1):
                if i % 15 == 0 or i == len(jobs):
                    print(f"  [{i}/{len(jobs)}] {p}", flush=True)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
