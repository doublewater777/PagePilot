#!/usr/bin/env python3
"""
PagePilot Custom Product Page (CPP 01: Apple Watch Remote) Screenshot Generator.

Generates 6-slide localized App Store screenshot sets across all 5 locales
(zh-Hans, en-US, de-DE, es-ES, fr-FR) for:
  - APP_IPHONE_65 (1284x2778)
  - APP_IPHONE_67 (1290x2796)
  - APP_IPAD_PRO_3GEN_129 (2048x2732)

Outputs alpha-free sRGB PNGs under screenshots/export/cpp-watch-v1/.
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

import generate_store_screenshots_v2 as base  # noqa: E402

# Rebind paths to the current checkout so the script is portable across machines.
base.REPO_ROOT = REPO_ROOT
base.ART_DIR = REPO_ROOT / "screenshots" / "art"
base.WATCH_DIR = REPO_ROOT / "screenshots" / "watch"
base.SAMPLE_COVER = (
    REPO_ROOT
    / "Sources"
    / "Resources"
    / "Assets.xcassets"
    / "SampleBookCover.imageset"
    / "sample_book_cover.jpg"
)
base.APP_ICON = (
    REPO_ROOT
    / "Sources"
    / "Resources"
    / "Assets.xcassets"
    / "AppIcon.appiconset"
    / "Icon-1024.png"
)
base.MASCOT_OWL = (
    REPO_ROOT
    / "Sources"
    / "Resources"
    / "Assets.xcassets"
    / "MascotOwlCelebrating.imageset"
    / "MascotOwlCelebrating@2x.png"
)

OUT_ROOT = REPO_ROOT / "screenshots" / "export" / "cpp-watch-v2"
CPP_DEVICES = ["APP_IPHONE_65", "APP_IPHONE_67", "APP_IPAD_PRO_3GEN_129"]
CPP_SLIDES = [
    "01_watch_turn_pages",
    "02_handsfree_no_touch",
    "03_wrist_keep_reading",
    "04_ipad_reading",
    "05_reading_sessions",
    "06_personal_epub_reader",
]

CPP_COPY = {
    "zh-Hans": {
        "slides": {
            "01_watch_turn_pages": {
                "badge": "APPLE WATCH 遥控翻页",
                "title": "用 Apple Watch 翻页",
                "subtitle": "轻点表盘、双指互点或转动表冠，隔空控制每一页",
            },
            "02_handsfree_no_touch": {
                "badge": "枕边防误触 · 解放双手",
                "title": "阅读，不必触碰屏幕",
                "subtitle": "防误触锁屏屏蔽意外触碰并保持常亮，躺读更专注",
            },
            "03_wrist_keep_reading": {
                "badge": "双指互点 · 旋转表冠",
                "title": "手腕轻动，继续阅读",
                "subtitle": "实时同步书名与进度，搭配四套护眼纸感一键切换",
            },
            "04_ipad_reading": {
                "badge": "IPAD 大屏 · 手表无线中继",
                "title": "专为 iPad 阅读而设计",
                "subtitle": "原生侧边栏与舒适排版，Apple Watch 同样无线翻页",
            },
            "05_reading_sessions": {
                "badge": "阅读印记 · 金句明信片",
                "title": "记录每一次阅读",
                "subtitle": "4 周热力日历追踪每日目标，书摘一键生成暖纸明信片",
            },
            "06_personal_epub_reader": {
                "badge": "EPUB · PDF · WEBDAV · ICLOUD",
                "title": "属于你的 EPUB 阅读器",
                "subtitle": "支持全格式本地书库、Wi-Fi 传书与 iCloud 云端同步",
            },
        },
        "extra": {
            "lock_banner": "防误触已开启 · 屏幕保持常亮",
            "lock_controls": "手表翻页 · 音量键翻页",
            "watch_reading_sub": "同步进度 · 随时续读",
            "ipad_relay_pill": "Apple Watch 无线中继 · 已连接 iPad",
        },
    },
    "en-US": {
        "slides": {
            "01_watch_turn_pages": {
                "badge": "APPLE WATCH REMOTE",
                "title": "Turn Pages with Your Apple Watch",
                "subtitle": "Tap, Double Tap, or turn the Digital Crown to flip effortlessly",
            },
            "02_handsfree_no_touch": {
                "badge": "HANDS-FREE BEDSIDE LOCK",
                "title": "Read Without Touching the Screen",
                "subtitle": "Shield accidental touches and keep the display awake hands-free",
            },
            "03_wrist_keep_reading": {
                "badge": "DOUBLE TAP · DIGITAL CROWN",
                "title": "Keep Reading from Your Wrist",
                "subtitle": "Live chapter progress on your wrist with 4 calibrated paper styles",
            },
            "04_ipad_reading": {
                "badge": "IPAD DESIGN · WATCH RELAY",
                "title": "A Better Way to Read on iPad",
                "subtitle": "Native sidebar and calm typography with wireless Watch relay",
            },
            "05_reading_sessions": {
                "badge": "READING JOURNAL · POSTCARDS",
                "title": "Make Every Reading Session Count",
                "subtitle": "4-week activity heatmap, daily goals, and quote postcards",
            },
            "06_personal_epub_reader": {
                "badge": "EPUB · PDF · OPDS · ICLOUD",
                "title": "Your Personal EPUB Reader",
                "subtitle": "Every book format ready with Wi-Fi Transfer and iCloud Sync",
            },
        },
        "extra": {
            "lock_banner": "Hands-Free Lock · Screen Awake",
            "lock_controls": "Apple Watch · Volume Keys",
            "watch_reading_sub": "Live Progress · Instant Resume",
            "ipad_relay_pill": "Apple Watch Relay · iPad Connected",
        },
    },
    "de-DE": {
        "slides": {
            "01_watch_turn_pages": {
                "badge": "APPLE WATCH STEUERUNG",
                "title": "Umblättern mit der Apple Watch",
                "subtitle": "Tippen, Doppeltipp oder Digital Crown – mühelos aus der Ferne",
            },
            "02_handsfree_no_touch": {
                "badge": "FREIHAND-BETTMODUS",
                "title": "Lesen, ohne den Bildschirm zu berühren",
                "subtitle": "Schützt vor Fehleingaben und hält das Display entspannt wach",
            },
            "03_wrist_keep_reading": {
                "badge": "DOPPELTIPP · DIGITAL CROWN",
                "title": "Aus dem Handgelenk weiterlesen",
                "subtitle": "Aktueller Fortschritt am Handgelenk und 4 Papier-Voreinstellungen",
            },
            "04_ipad_reading": {
                "badge": "IPAD-LAYOUT · WATCH RELAY",
                "title": "Wie gemacht fürs Lesen auf dem iPad",
                "subtitle": "Native Seitenleiste, ruhiges Layout und kabellose Watch-Steuerung",
            },
            "05_reading_sessions": {
                "badge": "LESEJOURNAL · ZITATKARTEN",
                "title": "Jede Lesesession zählt",
                "subtitle": "4-Wochen-Heatmap für Tagesziele und edle Zitat-Postkarten",
            },
            "06_personal_epub_reader": {
                "badge": "EPUB · PDF · OPDS · ICLOUD",
                "title": "Dein persönlicher EPUB-Reader",
                "subtitle": "Alle Formate griffbereit mit WLAN-Übertragung und iCloud-Sync",
            },
        },
        "extra": {
            "lock_banner": "Freihand-Schutz aktiv · Display wach",
            "lock_controls": "Apple Watch · Lautstärketasten",
            "watch_reading_sub": "Live-Fortschritt · Direkt weiter",
            "ipad_relay_pill": "Apple Watch Relay · iPad verbunden",
        },
    },
    "es-ES": {
        "slides": {
            "01_watch_turn_pages": {
                "badge": "CONTROL CON APPLE WATCH",
                "title": "Pasa páginas con tu Apple Watch",
                "subtitle": "Un toque, doble toque o Digital Crown para avanzar sin esfuerzo",
            },
            "02_handsfree_no_touch": {
                "badge": "BLOQUEO MANOS LIBRES",
                "title": "Lee sin tocar la pantalla",
                "subtitle": "Evita toques accidentales y mantén la pantalla activa al leer",
            },
            "03_wrist_keep_reading": {
                "badge": "DOBLE TOQUE · DIGITAL CROWN",
                "title": "Sigue leyendo desde tu muñeca",
                "subtitle": "Progreso en vivo en el reloj y 4 estilos de papel calibrados",
            },
            "04_ipad_reading": {
                "badge": "DISEÑO IPAD · WATCH RELAY",
                "title": "Diseñado para leer en iPad",
                "subtitle": "Barra lateral nativa, tipografía serena y control inalámbrico",
            },
            "05_reading_sessions": {
                "badge": "DIARIO · POSTALES DE CITA",
                "title": "Haz que cada lectura cuente",
                "subtitle": "Mapa de 4 semanas, metas diarias y postales para tus citas",
            },
            "06_personal_epub_reader": {
                "badge": "EPUB · PDF · OPDS · ICLOUD",
                "title": "Tu lector EPUB personal",
                "subtitle": "Todos tus formatos con envío por Wi-Fi y sincronización iCloud",
            },
        },
        "extra": {
            "lock_banner": "Bloqueo activo · Pantalla encendida",
            "lock_controls": "Apple Watch · Botones de volumen",
            "watch_reading_sub": "Progreso en vivo · Reanudar",
            "ipad_relay_pill": "Relé Apple Watch · iPad conectado",
        },
    },
    "fr-FR": {
        "slides": {
            "01_watch_turn_pages": {
                "badge": "TÉLÉCOMMANDE APPLE WATCH",
                "title": "Tournez les pages avec l’Apple Watch",
                "subtitle": "Un toucher, geste double ou Digital Crown pour lire sans effort",
            },
            "02_handsfree_no_touch": {
                "badge": "VERROUILLAGE MAINS LIBRES",
                "title": "Lisez sans toucher l’écran",
                "subtitle": "Bloque les touches involontaires et garde l’écran allumé",
            },
            "03_wrist_keep_reading": {
                "badge": "GESTE DOUBLE · DIGITAL CROWN",
                "title": "Continuez à lire depuis votre poignet",
                "subtitle": "Progression en direct au poignet et 4 styles de papier",
            },
            "04_ipad_reading": {
                "badge": "DESIGN IPAD · RELAIS WATCH",
                "title": "Conçu pour lire sur iPad",
                "subtitle": "Barre latérale native, mise en page apaisée et relais Watch",
            },
            "05_reading_sessions": {
                "badge": "CARNET · CARTES CITATION",
                "title": "Chaque séance de lecture compte",
                "subtitle": "Calendrier 4 semaines, objectifs et cartes citation à partager",
            },
            "06_personal_epub_reader": {
                "badge": "EPUB · PDF · OPDS · ICLOUD",
                "title": "Votre lecteur EPUB personnel",
                "subtitle": "Tous vos formats avec transfert Wi-Fi et synchronisation iCloud",
            },
        },
        "extra": {
            "lock_banner": "Mains libres actif · Écran allumé",
            "lock_controls": "Apple Watch · Boutons de volume",
            "watch_reading_sub": "Suivi en direct · Reprise rapide",
            "ipad_relay_pill": "Relais Apple Watch · iPad connecté",
        },
    },
}

EXTRA_CSS = """
  .reader-midnight-screen {
    background: #10131A;
    color: #E5E8F0;
  }
  .reader-midnight-screen .status-bar { color: #E5E8F0; }
  .reader-midnight-screen .sb-bars i { background: #E5E8F0; }
  .reader-midnight-screen .sb-battery { border-color: #E5E8F0; }
  .reader-midnight-screen .sb-battery span { background: #E5E8F0; }
  .reader-midnight-screen .reader-running-head { color: #9BA3B4; opacity: 0.72; }
  .reader-midnight-screen .reader-chapter-title { color: #F5F7FB; }
  .reader-midnight-screen .reader-page p { color: #D3D8E4; }
  .reader-midnight-screen .watch-turned-pill {
    background: rgba(41, 158, 148, 0.22);
    border-color: rgba(70, 210, 196, 0.36);
    color: #7BE3D8;
  }
  .reader-midnight-screen .handsfree-unlock-pill {
    background: rgba(255, 255, 255, 0.12);
    border-color: rgba(255, 255, 255, 0.22);
    color: #F2F4F8;
  }
  .reader-midnight-screen .hairline-progress { background: rgba(255, 255, 255, 0.12); }

  .bedside-float-pill {
    position: absolute;
    right: 34px;
    bottom: 62px;
    z-index: 10;
    display: flex;
    flex-direction: column;
    gap: 5px;
    padding: 13px 18px;
    border-radius: 20px;
    background: rgba(16, 22, 36, 0.88);
    border: 1px solid rgba(123, 227, 216, 0.35);
    backdrop-filter: blur(18px);
    box-shadow: 0 20px 44px rgba(4, 8, 20, 0.45);
    color: #F4F7FC;
  }
  .bedside-pill-top {
    display: flex;
    align-items: center;
    gap: 8px;
    font-size: 13.5px;
    font-weight: 700;
  }
  .bedside-pill-sub {
    font-size: 11.5px;
    color: #9BDCD5;
    font-weight: 600;
    padding-left: 15px;
  }
  .family-iphone .bedside-float-pill {
    right: 24px;
    bottom: 68px;
    padding: 11px 15px;
  }
  .stage-03_wrist_keep_reading .watch-float.compact {
    bottom: 196px;
    right: 18px;
  }
  .stage-03_wrist_keep_reading .watch-float {
    bottom: 206px;
    right: 36px;
  }
"""


def load_cpp_assets():
    assets = base.discover_assets()
    watch_reading = {}
    for loc in base.LOCALES:
        wp = base.WATCH_DIR / loc / "01_reading.png"
        if not wp.exists():
            wp = base.WATCH_DIR / "en-US" / "01_reading.png"
        watch_reading[loc] = base.file_data_uri(wp)
    assets["watch_reading"] = watch_reading
    return assets


def screen_midnight_handsfree(ui, family="iphone"):
    is_ipad = family == "ipad"
    sb = base.status_bar_html(dark_text=False, is_ipad=is_ipad)
    book = ui["books"][0]
    return f"""
    <div class="screen reader-midnight-screen">
      {sb}
      <div class="watch-turned-pill">
        <span class="wt-ico">{base.ICO_LOCK}</span>
        <span>{base.esc(ui['watch_turned'])}</span>
      </div>
      <div class="reader-page {'wide-page' if family != 'iphone' else ''}">
        <div class="reader-running-head">{base.esc(book['title'])}</div>
        <h3 class="reader-chapter-title">{base.esc(ui['reader_heading'])}</h3>
        <p>{base.esc(ui['reader_p1'])}</p>
        <p>{base.esc(ui['reader_highlight'])} {base.esc(ui['reader_p2'])}</p>
        <p>{base.esc(ui['reader_p3'])}</p>
      </div>
      <div class="handsfree-unlock-pill">
        <span class="hf-lock">{base.ICO_LOCK}</span>
        <span>{base.esc(ui['handsfree_unlock'])}</span>
      </div>
      <div class="hairline-progress"><div class="hairline-fill" style="width:42%"></div></div>
    </div>"""


def build_cpp_slide_html(locale: str, device_key: str, slide_key: str, assets: dict) -> str:
    # Map CPP slides onto base template HTML, then swap in our tailored header/stage.
    spec = base.DEVICES[device_key]
    family = spec["family"]
    data = base.COPY[locale]
    ui = data["ui"]
    cpp_loc = CPP_COPY[locale]
    slide_meta = cpp_loc["slides"][slide_key]
    extra = cpp_loc["extra"]

    if slide_key == "01_watch_turn_pages":
        proxy_slide = "01_handsfree_watch"
    elif slide_key == "02_handsfree_no_touch":
        proxy_slide = "01_handsfree_watch"
    elif slide_key == "03_wrist_keep_reading":
        proxy_slide = "03_paper_presets"
    elif slide_key == "04_ipad_reading":
        proxy_slide = "02_desk_micro_reading"
    elif slide_key == "05_reading_sessions":
        proxy_slide = "04_journal_postcard"
    else:
        proxy_slide = "05_ecosystem_sync"

    html_doc = base.build_slide_html(locale, device_key, proxy_slide, assets)

    # Inject extra CSS for midnight hands-free screen and bedside pill.
    html_doc = html_doc.replace("</style>", f"{EXTRA_CSS}\n</style>", 1)

    # Replace header title, badge, and subtitle with CPP-specific copy.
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

    if slide_key == "02_handsfree_no_touch":
        custom_stage = f"""
        <div class="portrait-stage stage-02_handsfree_no_touch">
          <div class="{frame_cls}">
            <div class="device-screen-clip">
              {screen_midnight_handsfree(ui, family)}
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

    elif slide_key == "03_wrist_keep_reading":
        html_doc = html_doc.replace(
            'stage-03_paper_presets"',
            'stage-03_wrist_keep_reading"',
            1,
        )
        watch_ui = dict(ui)
        watch_ui["watch_callout_sub"] = extra["watch_reading_sub"]
        watch_html = base.floating_watch_html(
            watch_ui, assets["watch_reading"][locale], compact=(family == "iphone")
        )
        end_idx = html_doc.rindex("</div>\n  </div>\n</body>")
        html_doc = html_doc[:end_idx] + "\n          " + watch_html + "\n        " + html_doc[end_idx:]

    elif slide_key == "04_ipad_reading":
        relay_pill = f"""
        <div class="eco-device-pill">
          <span class="green-dot"></span>
          <span>{base.esc(extra['ipad_relay_pill'])}</span>
        </div>"""
        end_idx = html_doc.rindex("</div>\n  </div>\n</body>")
        html_doc = html_doc[:end_idx] + "\n          " + relay_pill + "\n        " + html_doc[end_idx:]

    return html_doc


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--locales", nargs="*", default=base.LOCALES)
    parser.add_argument("--devices", nargs="*", default=CPP_DEVICES)
    parser.add_argument("--slides", nargs="*", default=CPP_SLIDES)
    parser.add_argument("--workers", type=int, default=6)
    args = parser.parse_args()

    assets = load_cpp_assets()
    tmp_dir = Path(tempfile.mkdtemp(prefix="pp_cpp_watch_"))
    try:
        jobs = []
        for loc in args.locales:
            for dev in args.devices:
                for slide in args.slides:
                    html_str = build_cpp_slide_html(loc, dev, slide, assets)
                    out_path = OUT_ROOT / loc / dev / f"{slide}.png"
                    jobs.append((loc, dev, slide, html_str, out_path, tmp_dir))

        print(f"Rendering {len(jobs)} CPP screenshots using {args.workers} workers...")
        done = 0
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as ex:
            futs = [ex.submit(base.render_one, j) for j in jobs]
            for f in concurrent.futures.as_completed(futs):
                path = f.result()
                done += 1
                if done % 15 == 0 or done == len(jobs):
                    print(f"  [{done}/{len(jobs)}] latest: {path}")
        print(f"All {done} CPP screenshots generated under {OUT_ROOT}")
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
