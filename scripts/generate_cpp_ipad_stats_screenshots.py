#!/usr/bin/env python3
"""
PagePilot Custom Product Page (CPP 02: iPad Immersive Reading & CPP 03: Reading Stats & Habits)
Screenshot Generator.

Generates 6-slide localized App Store screenshot sets across all 5 locales
(zh-Hans, en-US, de-DE, es-ES, fr-FR) for:
  - APP_IPHONE_65 (1284x2778)
  - APP_IPHONE_67 (1290x2796)
  - APP_IPAD_PRO_3GEN_129 (2048x2732)

Outputs alpha-free sRGB PNGs under:
  - screenshots/export/cpp-ipad-v2/
  - screenshots/export/cpp-stats-v2/
"""

import argparse
import concurrent.futures
import shutil
import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import generate_cpp_watch_screenshots as watch_cpp  # noqa: E402
import generate_store_screenshots_v2 as base  # noqa: E402

CPP_DEVICES = watch_cpp.CPP_DEVICES

CAMPAIGNS = {
    "ipad": {
        "out_root": REPO_ROOT / "screenshots" / "export" / "cpp-ipad-v2",
        "slides": [
            ("01_ipad_calm_desk", "02_desk_micro_reading", "relay_pill"),
            ("02_four_paper_presets", "03_paper_presets", None),
            ("03_bedside_no_touch", "01_handsfree_watch", "midnight_lock"),
            ("04_watch_ipad_relay", "01_handsfree_watch", None),
            ("05_reading_rhythm", "04_journal_postcard", None),
            ("06_all_formats_sync", "05_ecosystem_sync", None),
        ],
        "copy": {
            "zh-Hans": {
                "01_ipad_calm_desk": {
                    "badge": "IPAD 沉浸式阅读",
                    "title": "专为 iPad 打造的静谧书房",
                    "subtitle": "原生侧边栏与精装封面书架，大屏排版舒适耐读",
                },
                "02_four_paper_presets": {
                    "badge": "4 组护眼纸感预设",
                    "title": "四套纸感，昼夜皆宜",
                    "subtitle": "晨纸、羊皮、墨水、深夜浮层直切，实时估算剩余时长",
                },
                "03_bedside_no_touch": {
                    "badge": "睡前阅读 · 防误触锁屏",
                    "title": "枕边阅读，不必触碰屏幕",
                    "subtitle": "开启防误触锁屏并保持常亮，躺在被窝更专注",
                },
                "04_watch_ipad_relay": {
                    "badge": "APPLE WATCH 无线中继",
                    "title": "抬手遥控 iPad 隔空翻页",
                    "subtitle": "轻点表盘、双指互点或转动表冠，无线联动 iPad 翻页",
                },
                "05_reading_rhythm": {
                    "badge": "阅读印记 · 金句明信片",
                    "title": "4 周热力日历与书摘卡片",
                    "subtitle": "记录每日阅读节律，选中金句一键生成暖纸明信片",
                },
                "06_all_formats_sync": {
                    "badge": "EPUB · PDF · WEBDAV · ICLOUD",
                    "title": "全格式藏书，多端云同步",
                    "subtitle": "支持 Wi-Fi 传书与 iCloud 同步，打开即回上次阅读页",
                },
            },
            "en-US": {
                "01_ipad_calm_desk": {
                    "badge": "IMMERSIVE IPAD READING",
                    "title": "Crafted for Calm iPad Reading",
                    "subtitle": "Native sidebar, tactile bookshelf, and generous editorial typography",
                },
                "02_four_paper_presets": {
                    "badge": "FOUR CALIBRATED PAPER STYLES",
                    "title": "Four Paper Presets, Day & Night",
                    "subtitle": "Switch Paper, Sepia, E-Ink, and Midnight right in the floating dock",
                },
                "03_bedside_no_touch": {
                    "badge": "HANDS-FREE BEDSIDE LOCK",
                    "title": "Bedside Reading, Hands-Free",
                    "subtitle": "Block accidental touches and keep the screen awake at night",
                },
                "04_watch_ipad_relay": {
                    "badge": "WIRELESS WATCH TO IPAD RELAY",
                    "title": "Turn iPad Pages from Your Wrist",
                    "subtitle": "Tap, Double Tap, or turn the Digital Crown to control your iPad",
                },
                "05_reading_rhythm": {
                    "badge": "JOURNAL & QUOTE POSTCARDS",
                    "title": "Reading Rhythm & Quote Cards",
                    "subtitle": "4-week heatmap and frameable editorial postcards from any highlight",
                },
                "06_all_formats_sync": {
                    "badge": "EPUB · PDF · OPDS · ICLOUD",
                    "title": "Every Format, Synced via iCloud",
                    "subtitle": "EPUB, PDF, CBZ & Wi-Fi Transfer seamlessly synced across Apple devices",
                },
            },
            "de-DE": {
                "01_ipad_calm_desk": {
                    "badge": "IMMERSIVES IPAD-LESEN",
                    "title": "Wie gemacht fürs Lesen auf dem iPad",
                    "subtitle": "Native Seitenleiste, ruhiges Bücherregal und klare Typografie",
                },
                "02_four_paper_presets": {
                    "badge": "4 KURATIERTE PAPIERSTILE",
                    "title": "Vier Papierstile, Tag & Nacht",
                    "subtitle": "Papier, Sepia, E-Ink und Nacht direkt in der Reader-Leiste wechseln",
                },
                "03_bedside_no_touch": {
                    "badge": "FREIHAND-BETTMODUS",
                    "title": "Entspannt lesen, ohne zu berühren",
                    "subtitle": "Sperrt versehentliche Berührungen und hält das Display wach",
                },
                "04_watch_ipad_relay": {
                    "badge": "APPLE WATCH IPAD-RELAY",
                    "title": "Das iPad vom Handgelenk steuern",
                    "subtitle": "Tippen, Doppeltipp oder Digital Crown – kabellos umblättern",
                },
                "05_reading_rhythm": {
                    "badge": "JOURNAL & ZITAT-POSTKARTEN",
                    "title": "Leserhythmus & Zitatkarten",
                    "subtitle": "4-Wochen-Heatmap und stilvolle Postkarten aus deinen Markierungen",
                },
                "06_all_formats_sync": {
                    "badge": "EPUB · PDF · OPDS · ICLOUD",
                    "title": "Alle Formate mit iCloud-Sync",
                    "subtitle": "EPUB, PDF, CBZ und WLAN-Übertragung synchron auf all deinen Geräten",
                },
            },
            "es-ES": {
                "01_ipad_calm_desk": {
                    "badge": "LECTURA INMERSIVA EN IPAD",
                    "title": "Diseñado para leer en iPad",
                    "subtitle": "Barra lateral nativa, estantería táctil y tipografía serena",
                },
                "02_four_paper_presets": {
                    "badge": "4 ESTILOS DE PAPEL",
                    "title": "Cuatro papeles, día y noche",
                    "subtitle": "Cambia entre Papel, Sepia, Tinta E y Noche desde la barra flotante",
                },
                "03_bedside_no_touch": {
                    "badge": "BLOQUEO NOCTURNO MANOS LIBRES",
                    "title": "Lee antes de dormir sin tocar",
                    "subtitle": "Evita toques accidentales y mantén la pantalla encendida",
                },
                "04_watch_ipad_relay": {
                    "badge": "RELÉ INALÁMBRICO APPLE WATCH",
                    "title": "Controla tu iPad desde la muñeca",
                    "subtitle": "Un toque, doble toque o Digital Crown para pasar páginas en iPad",
                },
                "05_reading_rhythm": {
                    "badge": "DIARIO Y POSTALES DE CITA",
                    "title": "Ritmo de lectura y postales",
                    "subtitle": "Mapa de 4 semanas y postales editoriales con tus citas favoritas",
                },
                "06_all_formats_sync": {
                    "badge": "EPUB · PDF · OPDS · ICLOUD",
                    "title": "Todos tus formatos en iCloud",
                    "subtitle": "EPUB, PDF, CBZ y envío por Wi-Fi sincronizados en todo Apple",
                },
            },
            "fr-FR": {
                "01_ipad_calm_desk": {
                    "badge": "LECTURE IMMERSIVE SUR IPAD",
                    "title": "Pensé pour la lecture sur iPad",
                    "subtitle": "Barre latérale native, bibliothèque reliée et mise en page apaisée",
                },
                "02_four_paper_presets": {
                    "badge": "4 STYLES DE PAPIER CALIBRÉS",
                    "title": "Quatre papiers, jour et nuit",
                    "subtitle": "Papier, Sépia, Encre E et Nuit accessibles en un seul geste",
                },
                "03_bedside_no_touch": {
                    "badge": "VERROUILLAGE MAINS LIBRES",
                    "title": "Lisez au lit sans toucher l’écran",
                    "subtitle": "Bloque les touches involontaires et maintient l’écran allumé",
                },
                "04_watch_ipad_relay": {
                    "badge": "RELAIS APPLE WATCH SANS FIL",
                    "title": "Pilotez votre iPad au poignet",
                    "subtitle": "Toucher, geste double ou Digital Crown pour tourner chaque page",
                },
                "05_reading_rhythm": {
                    "badge": "CARNET & CARTES CITATION",
                    "title": "Rythme et cartes citation",
                    "subtitle": "Calendrier sur 4 semaines et cartes éditoriales à partager",
                },
                "06_all_formats_sync": {
                    "badge": "EPUB · PDF · OPDS · ICLOUD",
                    "title": "Tous vos formats sur iCloud",
                    "subtitle": "EPUB, PDF, CBZ et transfert Wi-Fi synchronisés sur tous vos écrans",
                },
            },
        },
    },
    "stats": {
        "out_root": REPO_ROOT / "screenshots" / "export" / "cpp-stats-v2",
        "slides": [
            ("01_reading_heatmap", "04_journal_postcard", None),
            ("02_five_min_micro_read", "02_desk_micro_reading", None),
            ("03_remaining_time_paper", "03_paper_presets", None),
            ("04_handsfree_watch", "01_handsfree_watch", "watch_reading"),
            ("05_bedside_night_read", "01_handsfree_watch", "midnight_lock"),
            ("06_icloud_library", "05_ecosystem_sync", None),
        ],
        "copy": {
            "zh-Hans": {
                "01_reading_heatmap": {
                    "badge": "阅读印记 · 每日目标与统计",
                    "title": "记录每一次阅读与习惯",
                    "subtitle": "每日进度环、14 天连读统计与近 4 周热力日历一目了然",
                },
                "02_five_min_micro_read": {
                    "badge": "5 分钟微阅读 · 养成习惯",
                    "title": "每天 5 分钟，轻松读完一本书",
                    "subtitle": "此刻书桌一键开启 5 分钟微读，碎片时间也能稳步积累",
                },
                "03_remaining_time_paper": {
                    "badge": "剩余时长预测 · 四套纸感",
                    "title": "实时估算剩余阅读时长",
                    "subtitle": "按当前阅读速度预测本章与全书剩余时间，护眼纸感随心切",
                },
                "04_handsfree_watch": {
                    "badge": "手表进度同步 · 隔空翻页",
                    "title": "解放双手，稳步达成每日目标",
                    "subtitle": "Apple Watch 实时同步阅读时长与进度，抬手就能继续读",
                },
                "05_bedside_night_read": {
                    "badge": "枕边防误触 · 沉浸专注",
                    "title": "深夜专注阅读，不被打断",
                    "subtitle": "防误触锁屏与深夜 OLED 纸感，安心完成睡前阅读目标",
                },
                "06_icloud_library": {
                    "badge": "全平台同步 · 个人书库",
                    "title": "书架与阅读记录多端同步",
                    "subtitle": "iPhone、iPad 与 Mac 自动同步进度、书摘与统计历史",
                },
            },
            "en-US": {
                "01_reading_heatmap": {
                    "badge": "READING JOURNAL & STATS",
                    "title": "Track Every Reading Habit",
                    "subtitle": "Daily goal ring, streaks, 4-week heatmap, and quote postcards",
                },
                "02_five_min_micro_read": {
                    "badge": "5-MINUTE MICRO READING",
                    "title": "Start a 5-Minute Micro Read",
                    "subtitle": "Turn spare moments into finished chapters right from your Desk",
                },
                "03_remaining_time_paper": {
                    "badge": "TIME LEFT ESTIMATE · 4 PAPERS",
                    "title": "Live Time Left & Paper Craft",
                    "subtitle": "See estimated reading time remaining alongside 4 calm paper presets",
                },
                "04_handsfree_watch": {
                    "badge": "WATCH PROGRESS & PAGE TURN",
                    "title": "Hit Daily Goals Hands-Free",
                    "subtitle": "Live session timer and progress on Apple Watch while flipping pages",
                },
                "05_bedside_night_read": {
                    "badge": "HANDS-FREE NIGHT FOCUS",
                    "title": "Distraction-Free Night Reading",
                    "subtitle": "Bedside Lock keeps the display awake and shielded from touches",
                },
                "06_icloud_library": {
                    "badge": "ICLOUD SYNC · ALL FORMATS",
                    "title": "Library & Progress in Sync",
                    "subtitle": "Keep books, highlights, and reading history synced across Apple",
                },
            },
            "de-DE": {
                "01_reading_heatmap": {
                    "badge": "LESEJOURNAL & STATISTIK",
                    "title": "Jede Lesegewohnheit im Blick",
                    "subtitle": "Tagesziel-Ring, Leseserien, 4-Wochen-Heatmap und Zitatkarten",
                },
                "02_five_min_micro_read": {
                    "badge": "5-MINUTEN-FOKUS",
                    "title": "Starte 5 Minuten Fokus-Lesen",
                    "subtitle": "Mach kurze Pausen direkt vom Lesetisch zu fertigen Kapiteln",
                },
                "03_remaining_time_paper": {
                    "badge": "RESTLESEZEIT · 4 PAPIERSTILE",
                    "title": "Restlesezeit live im Blick",
                    "subtitle": "Geschätzte Restzeit direkt im Reader mit 4 kuratierten Papierstilen",
                },
                "04_handsfree_watch": {
                    "badge": "WATCH-FORTSCHRITT & BLÄTTERN",
                    "title": "Tagesziele freihändig erreichen",
                    "subtitle": "Live-Fortschritt auf der Apple Watch beim entspannten Umblättern",
                },
                "05_bedside_night_read": {
                    "badge": "FREIHAND-NACHTFOKUS",
                    "title": "Ungestört lesen am Abend",
                    "subtitle": "Freihand-Schutz hält das Display wach und blockiert Fehleingaben",
                },
                "06_icloud_library": {
                    "badge": "ICLOUD-SYNC · ALLE FORMATE",
                    "title": "Bibliothek & Verlauf synchron",
                    "subtitle": "Bücher, Markierungen und Lesestatistik nahtlos auf allen Geräten",
                },
            },
            "es-ES": {
                "01_reading_heatmap": {
                    "badge": "DIARIO Y ESTADÍSTICAS",
                    "title": "Sigue tu hábito de lectura",
                    "subtitle": "Meta diaria, rachas, mapa de 4 semanas y postales de cita",
                },
                "02_five_min_micro_read": {
                    "badge": "LECTURA EXPRÉS DE 5 MIN",
                    "title": "Lee 5 minutos en cualquier rato",
                    "subtitle": "Convierte pausas breves en capítulos terminados desde Estudio",
                },
                "03_remaining_time_paper": {
                    "badge": "TIEMPO RESTANTE · 4 PAPELES",
                    "title": "Tiempo restante en vivo",
                    "subtitle": "Calcula cuánto falta del capítulo con 4 estilos de papel serenos",
                },
                "04_handsfree_watch": {
                    "badge": "PROGRESO EN APPLE WATCH",
                    "title": "Cumple tu meta sin tocar",
                    "subtitle": "Sigue tu sesión y progreso en el Watch mientras pasas páginas",
                },
                "05_bedside_night_read": {
                    "badge": "ENFOQUE NOCTURNO MANOS LIBRES",
                    "title": "Lectura nocturna sin distracciones",
                    "subtitle": "Bloqueo Manos Libres y papel Noche para leer con calma",
                },
                "06_icloud_library": {
                    "badge": "ICLOUD · TODOS LOS FORMATOS",
                    "title": "Biblioteca e historial al día",
                    "subtitle": "Sincroniza libros, citas y estadísticas entre iPhone, iPad y Mac",
                },
            },
            "fr-FR": {
                "01_reading_heatmap": {
                    "badge": "CARNET & STATISTIQUES",
                    "title": "Suivez votre rythme de lecture",
                    "subtitle": "Objectif quotidien, série, calendrier 4 semaines et citations",
                },
                "02_five_min_micro_read": {
                    "badge": "LECTURE EXPRESS 5 MIN",
                    "title": "Lancez une session de 5 minutes",
                    "subtitle": "Transformez chaque pause en chapitre terminé depuis le Bureau",
                },
                "03_remaining_time_paper": {
                    "badge": "TEMPS RESTANT · 4 PAPIERS",
                    "title": "Temps restant estimé en direct",
                    "subtitle": "Estimez la fin de votre lecture avec 4 styles de papier calibrés",
                },
                "04_handsfree_watch": {
                    "badge": "SUIVI & CONTRÔLE APPLE WATCH",
                    "title": "Atteignez vos objectifs mains libres",
                    "subtitle": "Chrono et progression en direct sur l’Apple Watch page après page",
                },
                "05_bedside_night_read": {
                    "badge": "LECTURE NOCTURNE SANS DISTRACTION",
                    "title": "Lisez le soir en toute sérénité",
                    "subtitle": "Mode Nuit et verrouillage Mains libres pour finir votre objectif",
                },
                "06_icloud_library": {
                    "badge": "ICLOUD · TOUS VOS FORMATS",
                    "title": "Bibliothèque et progrès synchronisés",
                    "subtitle": "Retrouvez livres, citations et statistiques sur iPhone, iPad et Mac",
                },
            },
        },
    },
}


def build_campaign_slide_html(
    campaign_key: str,
    locale: str,
    device_key: str,
    slide_key: str,
    proxy_slide: str,
    variant,
    assets: dict,
) -> str:
    spec = base.DEVICES[device_key]
    family = spec["family"]
    data = base.COPY[locale]
    ui = data["ui"]
    extra = watch_cpp.CPP_COPY[locale]["extra"]
    slide_meta = CAMPAIGNS[campaign_key]["copy"][locale][slide_key]

    html_doc = base.build_slide_html(locale, device_key, proxy_slide, assets)
    html_doc = html_doc.replace("</style>", f"{watch_cpp.EXTRA_CSS}\n</style>", 1)

    orig_meta = data["slides"][proxy_slide]
    html_doc = html_doc.replace(
        f"<span>{base.esc(orig_meta['badge'])}</span>",
        f"<span>{base.esc(slide_meta['badge'])}</span>",
        1,
    )
    html_doc = html_doc.replace(
        f'<h1 class="headline">{base.esc(orig_meta["title"])}</h1>',
        f'<h1 class="headline">{base.esc(slide_meta["title"])}</h1>',
        1,
    )
    html_doc = html_doc.replace(
        f'<p class="subtitle">{base.esc(orig_meta["subtitle"])}</p>',
        f'<p class="subtitle">{base.esc(slide_meta["subtitle"])}</p>',
        1,
    )

    frame_cls = "ipad-frame" if family == "ipad" else "iphone-frame"

    if variant == "midnight_lock":
        custom_stage = f"""
        <div class="portrait-stage stage-{slide_key}">
          <div class="{frame_cls}">
            <div class="device-screen-clip">
              {watch_cpp.screen_midnight_handsfree(ui, family)}
            </div>
          </div>
          <div class="bedside-float-pill">
            <div class="bedside-pill-top">
              <span class="green-dot"></span>
              <span>{base.esc(extra['lock_banner'])}</span>
            </div>
            <div class="bedside-pill-sub">{base.esc(extra['lock_controls'])}</div>
          </div>
        </div>"""
        start_marker = '<div class="portrait-stage'
        idx = html_doc.index(start_marker)
        end_idx = html_doc.rindex("</div>\n</body>")
        html_doc = html_doc[:idx] + custom_stage + "\n  " + html_doc[end_idx:]

    elif variant == "relay_pill":
        relay_pill = f"""
        <div class="eco-device-pill">
          <span class="green-dot"></span>
          <span>{base.esc(extra['ipad_relay_pill'])}</span>
        </div>"""
        end_idx = html_doc.rindex("</div>\n  </div>\n</body>")
        html_doc = html_doc[:end_idx] + "\n          " + relay_pill + "\n        " + html_doc[end_idx:]

    elif variant == "watch_reading":
        html_doc = html_doc.replace(assets["watch"][locale], assets["watch_reading"][locale], 1)
        html_doc = html_doc.replace(
            f"<span>{base.esc(ui['watch_callout_sub'])}</span>",
            f"<span>{base.esc(extra['watch_reading_sub'])}</span>",
            1,
        )

    return html_doc


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--campaigns", nargs="*", default=list(CAMPAIGNS.keys()))
    parser.add_argument("--locales", nargs="*", default=base.LOCALES)
    parser.add_argument("--devices", nargs="*", default=CPP_DEVICES)
    parser.add_argument("--workers", type=int, default=8)
    args = parser.parse_args()

    assets = watch_cpp.load_cpp_assets()
    tmp_dir = Path(tempfile.mkdtemp(prefix="pp_cpp_23_"))
    try:
        jobs = []
        for camp in args.campaigns:
            spec = CAMPAIGNS[camp]
            for loc in args.locales:
                for dev in args.devices:
                    for slide_key, proxy_slide, variant in spec["slides"]:
                        html_str = build_campaign_slide_html(
                            camp, loc, dev, slide_key, proxy_slide, variant, assets
                        )
                        out_path = spec["out_root"] / loc / dev / f"{slide_key}.png"
                        jobs.append((loc, dev, f"{camp}_{slide_key}", html_str, out_path, tmp_dir))

        print(f"Rendering {len(jobs)} CPP screenshots using {args.workers} workers...")
        done = 0
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as ex:
            futs = [ex.submit(base.render_one, j) for j in jobs]
            for f in concurrent.futures.as_completed(futs):
                path = f.result()
                done += 1
                if done % 30 == 0 or done == len(jobs):
                    print(f"  [{done}/{len(jobs)}] latest: {path}", flush=True)
        print(f"All {done} CPP screenshots generated.")
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
