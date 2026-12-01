#!/usr/bin/env python3
"""
PagePilot 2.0 App Store In-App Event Artwork Generator.

Generates localized, Apple-compliant In-App Event media across all 5 locales
(zh-Hans, en-US, de-DE, es-ES, fr-FR):
  - EVENT_CARD         : 1920x1080 (16:9 landscape)
  - EVENT_DETAILS_PAGE : 1080x1920 (9:16 portrait)

Follows Apple In-App Event design guidelines:
  - No marketing headlines, prices, borders, or duplicated logos overlaid on media
  - Rich, authentic PagePilot 2.0 in-app UI (Sepia Reader, real localized Apple Watch
    controls, and Warm Paper Quote Postcard) framed inside sleek hardware mockups
  - Generous uncluttered bottom safe area for Apple's native gradient & text overlay
  - Alpha-free RGB PNGs with embedded sRGB ICC profile

Outputs under screenshots/export/events-2.0/<locale>/{EVENT_CARD,EVENT_DETAILS_PAGE}.png
"""

import argparse
import base64
import concurrent.futures
import mimetypes
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from PIL import Image

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import generate_store_screenshots_v2 as base  # noqa: E402

# Rebind paths to current checkout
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

OUT_ROOT = REPO_ROOT / "screenshots" / "export" / "events-2.0"

ASSET_SPECS = {
    "EVENT_CARD": {"w": 1920, "h": 1080},
    "EVENT_DETAILS_PAGE": {"w": 1080, "h": 1920},
}


def data_uri(path: Path) -> str:
    mime, _ = mimetypes.guess_type(str(path))
    mime = mime or "image/png"
    b64 = base64.b64encode(path.read_bytes()).decode("ascii")
    return f"data:{mime};base64,{b64}"


def load_event_assets() -> dict:
    assets = {
        "bg_card": data_uri(
            base.ART_DIR / "landscape" / "de6161aa-ce88-4100-ad93-a1c77514515f_1.jpg"
        ),
        "bg_details": data_uri(
            base.ART_DIR / "portrait" / "prompt_0_0.jpg"
        ),
        "cover_main": data_uri(base.ART_DIR / "covers" / "prompt_0_0.jpg"),
        "watch_turn": {},
    }
    for loc in base.LOCALES:
        assets["watch_turn"][loc] = data_uri(
            base.WATCH_DIR / loc / "02_turn_page.png"
        )
    return assets


def _highlighted_paragraph(ui: dict) -> str:
    return (
        f'<span class="text-highlight">{base.esc(ui["reader_highlight"])}</span> '
        f'{base.esc(ui["reader_p2"])}'
    )


def build_event_card_html(locale: str, assets: dict) -> str:
    data = base.COPY[locale]
    ui = data["ui"]
    lang = data["lang"]
    book = ui["books"][0]
    watch_uri = assets["watch_turn"][locale]
    cover_uri = assets["cover_main"]
    bg_uri = assets["bg_card"]

    return f"""<!DOCTYPE html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<style>
  * {{ box-sizing: border-box; margin: 0; padding: 0; }}
  html, body {{
    width: 960px;
    height: 540px;
    overflow: hidden;
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "Helvetica Neue", sans-serif;
    -webkit-font-smoothing: antialiased;
    background: #0F1726;
  }}
  .canvas {{
    position: relative;
    width: 960px;
    height: 540px;
    overflow: hidden;
  }}
  .backdrop {{
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    object-fit: cover;
    transform: scale(1.04);
    filter: brightness(0.92) saturate(1.12);
  }}
  .ambient-glow {{
    position: absolute;
    inset: 0;
    background:
      radial-gradient(640px 380px at 54% 42%, rgba(255, 224, 174, 0.24), transparent 68%),
      radial-gradient(440px 340px at 84% 38%, rgba(56, 110, 242, 0.26), transparent 70%),
      radial-gradient(420px 320px at 14% 44%, rgba(41, 158, 148, 0.20), transparent 72%),
      linear-gradient(180deg, rgba(10, 16, 28, 0.20) 0%, rgba(10, 16, 28, 0.08) 46%, rgba(10, 16, 28, 0.56) 100%);
  }}

  /* Wireless signal waves between Watch and iPad */
  .signal-arcs {{
    position: absolute;
    right: 206px;
    top: 138px;
    width: 72px;
    height: 72px;
    z-index: 5;
    opacity: 0.72;
  }}

  /* Left floating Quote Postcard */
  .postcard-card {{
    position: absolute;
    left: 28px;
    top: 86px;
    width: 212px;
    padding: 16px 16px 14px;
    border-radius: 20px;
    background: linear-gradient(155deg, #FBF6EA 0%, #F2E7CF 100%);
    color: #3D2F1E;
    box-shadow:
      0 26px 56px rgba(6, 12, 24, 0.50),
      0 2px 6px rgba(6, 12, 24, 0.24),
      inset 0 0 0 1px rgba(255, 252, 244, 0.92);
    transform: rotate(-4.5deg);
    z-index: 5;
  }}
  .pc-top {{
    display: flex;
    align-items: center;
    gap: 10px;
    margin-bottom: 12px;
  }}
  .pc-cover {{
    width: 34px;
    height: 48px;
    border-radius: 5px;
    object-fit: cover;
    box-shadow: 0 6px 14px rgba(32, 22, 10, 0.24);
    flex-shrink: 0;
  }}
  .pc-meta-title {{
    font-size: 11.5px;
    font-weight: 720;
    color: #2B2014;
    line-height: 1.25;
  }}
  .pc-meta-author {{
    font-size: 10px;
    color: #7D6A52;
    margin-top: 2px;
  }}
  .pc-mark {{
    font-family: Georgia, "Times New Roman", serif;
    font-size: 28px;
    line-height: 0.65;
    color: #299E94;
    margin-bottom: 6px;
  }}
  .pc-quote {{
    font-family: "New York", "Songti SC", "STSong", Georgia, serif;
    font-size: 13px;
    line-height: 1.62;
    color: #3A2C1B;
    margin-bottom: 12px;
  }}
  .pc-footer {{
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding-top: 9px;
    border-top: 1px solid rgba(67, 52, 34, 0.12);
  }}
  .pc-streak {{
    display: inline-flex;
    align-items: center;
    gap: 5px;
    font-size: 10px;
    font-weight: 700;
    color: #1E756D;
    background: rgba(41, 158, 148, 0.14);
    padding: 3px 8px;
    border-radius: 999px;
  }}
  .pc-dots {{
    display: flex;
    gap: 5px;
  }}
  .pc-dot {{
    width: 9px;
    height: 9px;
    border-radius: 50%;
    border: 1px solid rgba(0, 0, 0, 0.15);
  }}

  /* Center Hero iPad Landscape Frame */
  .ipad-hero {{
    position: absolute;
    left: 256px;
    top: 32px;
    width: 472px;
    height: 356px;
    padding: 11px;
    border-radius: 28px;
    background: linear-gradient(145deg, #2C313D 0%, #151820 55%, #0D1016 100%);
    box-shadow:
      0 34px 72px rgba(4, 10, 22, 0.62),
      0 6px 18px rgba(4, 10, 22, 0.36),
      inset 0 0 0 1px rgba(255, 255, 255, 0.22);
    z-index: 4;
  }}
  .ipad-screen {{
    position: relative;
    width: 100%;
    height: 100%;
    border-radius: 18px;
    overflow: hidden;
    background: #F4ECD8;
    color: #433422;
    display: flex;
    flex-direction: column;
  }}
  .ipad-statusbar {{
    height: 24px;
    padding: 6px 16px 0;
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-size: 10px;
    font-weight: 650;
    color: rgba(67, 52, 34, 0.62);
  }}
  .watch-pill {{
    align-self: center;
    margin-top: 6px;
    display: inline-flex;
    align-items: center;
    gap: 6px;
    padding: 5px 13px;
    border-radius: 999px;
    background: rgba(41, 158, 148, 0.15);
    border: 1px solid rgba(41, 158, 148, 0.30);
    color: #1D756C;
    font-size: 11px;
    font-weight: 680;
  }}
  .green-dot {{
    width: 6px;
    height: 6px;
    border-radius: 50%;
    background: #22B07D;
    display: inline-block;
  }}
  .reader-body {{
    padding: 14px 30px 20px;
    font-family: "New York", "Songti SC", "STSong", "Iowan Old Style", Georgia, serif;
    flex: 1;
  }}
  .running-head {{
    font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif;
    font-size: 10px;
    letter-spacing: 0.09em;
    color: rgba(67, 52, 34, 0.48);
    text-align: center;
    margin-bottom: 10px;
  }}
  .chapter-title {{
    font-size: 19px;
    font-weight: 700;
    color: #2E2215;
    margin-bottom: 12px;
  }}
  .reader-body p {{
    font-size: 13.5px;
    line-height: 1.78;
    margin-bottom: 11px;
    text-align: justify;
    color: #433422;
  }}
  .text-highlight {{
    background: rgba(41, 158, 148, 0.22);
    border-bottom: 1.5px solid rgba(41, 158, 148, 0.56);
    padding: 1px 2px;
    border-radius: 3px;
  }}
  .reader-footer {{
    position: absolute;
    left: 22px;
    right: 22px;
    bottom: 14px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-size: 10.5px;
    font-weight: 620;
    color: rgba(67, 52, 34, 0.62);
  }}
  .lock-chip {{
    display: inline-flex;
    align-items: center;
    gap: 5px;
    padding: 4px 10px;
    border-radius: 999px;
    background: rgba(67, 52, 34, 0.08);
    border: 1px solid rgba(67, 52, 34, 0.14);
  }}
  .hairline-progress {{
    position: absolute;
    left: 0;
    right: 0;
    bottom: 0;
    height: 3.5px;
    background: rgba(67, 52, 34, 0.10);
  }}
  .hairline-fill {{
    width: 42%;
    height: 100%;
    background: linear-gradient(90deg, #386EF2, #299E94);
  }}

  /* Right Foreground Apple Watch */
  .watch-hero {{
    position: absolute;
    right: 36px;
    top: 78px;
    width: 184px;
    height: 222px;
    transform: rotate(4.5deg);
    z-index: 6;
  }}
  .watch-glow {{
    position: absolute;
    inset: -24px;
    border-radius: 50%;
    background: radial-gradient(circle, rgba(56, 110, 242, 0.34) 0%, rgba(41, 158, 148, 0.14) 45%, transparent 72%);
    z-index: 0;
  }}
  .watch-crown {{
    position: absolute;
    right: -8px;
    top: 52px;
    width: 11px;
    height: 34px;
    border-radius: 5px;
    background: linear-gradient(180deg, #626A7A, #2D323D 50%, #4E5666);
    box-shadow: 2px 4px 10px rgba(0, 0, 0, 0.45);
    z-index: 1;
  }}
  .watch-side-btn {{
    position: absolute;
    right: -5px;
    top: 104px;
    width: 7px;
    height: 44px;
    border-radius: 4px;
    background: linear-gradient(180deg, #4B5260, #232730);
    z-index: 1;
  }}
  .watch-bezel {{
    position: relative;
    width: 100%;
    height: 100%;
    padding: 11px;
    border-radius: 44px;
    background: linear-gradient(150deg, #484F5E 0%, #1F232C 45%, #11141B 100%);
    box-shadow:
      0 30px 60px rgba(4, 10, 22, 0.68),
      inset 0 0 0 1.5px rgba(255, 255, 255, 0.26);
    z-index: 2;
  }}
  .watch-glass {{
    width: 100%;
    height: 100%;
    border-radius: 34px;
    overflow: hidden;
    background: #000;
    box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.08);
  }}
  .watch-glass img {{
    width: 100%;
    height: 100%;
    object-fit: cover;
    display: block;
  }}
</style>
</head>
<body>
  <div class="canvas">
    <img class="backdrop" src="{bg_uri}" alt="">
    <div class="ambient-glow"></div>

    <div class="postcard-card">
      <div class="pc-top">
        <img class="pc-cover" src="{cover_uri}" alt="">
        <div>
          <div class="pc-meta-title">{base.esc(book['title'])}</div>
          <div class="pc-meta-author">{base.esc(book['author'])}</div>
        </div>
      </div>
      <div class="pc-mark">“</div>
      <div class="pc-quote">{base.esc(ui['postcard_quote'])}</div>
      <div class="pc-footer">
        <span class="pc-streak"><span class="green-dot"></span>{base.esc(ui['kpi_streak_val'])}</span>
        <div class="pc-dots">
          <span class="pc-dot" style="background:#FAF8F4"></span>
          <span class="pc-dot" style="background:#F4ECD8"></span>
          <span class="pc-dot" style="background:#181B22"></span>
        </div>
      </div>
    </div>

    <div class="ipad-hero">
      <div class="ipad-screen">
        <div class="ipad-statusbar">
          <span>9:41</span>
          <span>{base.esc(ui['remaining_time'])}</span>
        </div>
        <div class="watch-pill">
          <span class="green-dot"></span>
          <span>{base.esc(ui['watch_turned'])}</span>
        </div>
        <div class="reader-body">
          <div class="running-head">{base.esc(book['title'])}</div>
          <h2 class="chapter-title">{base.esc(ui['reader_heading'])}</h2>
          <p>{base.esc(ui['reader_p1'])}</p>
          <p>{_highlighted_paragraph(ui)}</p>
        </div>
        <div class="reader-footer">
          <span class="lock-chip">{base.esc(ui['handsfree_unlock'])}</span>
          <span>42%</span>
        </div>
        <div class="hairline-progress"><div class="hairline-fill"></div></div>
      </div>
    </div>

    <svg class="signal-arcs" viewBox="0 0 100 100" fill="none">
      <path d="M72 30 C56 38, 56 62, 72 70" stroke="rgba(126, 224, 212, 0.72)" stroke-width="2.5" stroke-linecap="round"/>
      <path d="M56 20 C34 34, 34 66, 56 80" stroke="rgba(126, 224, 212, 0.42)" stroke-width="2.2" stroke-linecap="round"/>
      <path d="M40 12 C14 32, 14 68, 40 88" stroke="rgba(96, 156, 255, 0.24)" stroke-width="2" stroke-linecap="round"/>
    </svg>

    <div class="watch-hero">
      <div class="watch-glow"></div>
      <div class="watch-crown"></div>
      <div class="watch-side-btn"></div>
      <div class="watch-bezel">
        <div class="watch-glass">
          <img src="{watch_uri}" alt="Apple Watch">
        </div>
      </div>
    </div>
  </div>
</body>
</html>"""


def build_event_details_html(locale: str, assets: dict) -> str:
    data = base.COPY[locale]
    ui = data["ui"]
    lang = data["lang"]
    book = ui["books"][0]
    watch_uri = assets["watch_turn"][locale]
    cover_uri = assets["cover_main"]
    bg_uri = assets["bg_details"]

    return f"""<!DOCTYPE html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<style>
  * {{ box-sizing: border-box; margin: 0; padding: 0; }}
  html, body {{
    width: 540px;
    height: 960px;
    overflow: hidden;
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "Helvetica Neue", sans-serif;
    -webkit-font-smoothing: antialiased;
    background: #101624;
  }}
  .canvas {{
    position: relative;
    width: 540px;
    height: 960px;
    overflow: hidden;
  }}
  .backdrop {{
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    object-fit: cover;
    transform: scale(1.03);
    filter: brightness(0.92) saturate(1.08);
  }}
  .ambient-glow {{
    position: absolute;
    inset: 0;
    background:
      radial-gradient(420px 380px at 52% 34%, rgba(255, 224, 174, 0.22), transparent 68%),
      radial-gradient(320px 320px at 84% 48%, rgba(56, 110, 242, 0.24), transparent 70%),
      linear-gradient(180deg, rgba(12, 18, 30, 0.24) 0%, rgba(12, 18, 30, 0.06) 44%, rgba(12, 18, 30, 0.62) 100%);
  }}

  /* Upper-center Hero iPhone Pro Frame */
  .iphone-hero {{
    position: absolute;
    left: 50%;
    top: 46px;
    transform: translateX(-50%);
    width: 318px;
    height: 616px;
    padding: 10px;
    border-radius: 48px;
    background: linear-gradient(155deg, #353B49 0%, #171B24 52%, #0D1016 100%);
    box-shadow:
      0 34px 72px rgba(4, 10, 22, 0.62),
      0 8px 20px rgba(4, 10, 22, 0.36),
      inset 0 0 0 1.5px rgba(255, 255, 255, 0.24);
    z-index: 3;
  }}
  .iphone-screen {{
    position: relative;
    width: 100%;
    height: 100%;
    border-radius: 38px;
    overflow: hidden;
    background: #F4ECD8;
    color: #433422;
    display: flex;
    flex-direction: column;
  }}
  .iphone-status {{
    position: relative;
    height: 40px;
    padding: 12px 22px 0;
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-size: 11px;
    font-weight: 700;
    color: #433422;
  }}
  .dynamic-island {{
    position: absolute;
    left: 50%;
    top: 10px;
    transform: translateX(-50%);
    width: 82px;
    height: 22px;
    border-radius: 11px;
    background: #0B0D12;
  }}
  .watch-pill {{
    align-self: center;
    margin-top: 8px;
    display: inline-flex;
    align-items: center;
    gap: 6px;
    padding: 5px 13px;
    border-radius: 999px;
    background: rgba(41, 158, 148, 0.15);
    border: 1px solid rgba(41, 158, 148, 0.30);
    color: #1D756C;
    font-size: 10.5px;
    font-weight: 680;
  }}
  .green-dot {{
    width: 6px;
    height: 6px;
    border-radius: 50%;
    background: #22B07D;
    display: inline-block;
  }}
  .reader-body {{
    padding: 16px 24px 20px;
    font-family: "New York", "Songti SC", "STSong", "Iowan Old Style", Georgia, serif;
    flex: 1;
  }}
  .running-head {{
    font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif;
    font-size: 9.5px;
    letter-spacing: 0.08em;
    color: rgba(67, 52, 34, 0.48);
    text-align: center;
    margin-bottom: 12px;
  }}
  .chapter-title {{
    font-size: 18px;
    font-weight: 700;
    color: #2E2215;
    margin-bottom: 14px;
  }}
  .reader-body p {{
    font-size: 13.5px;
    line-height: 1.78;
    margin-bottom: 12px;
    text-align: justify;
    color: #433422;
  }}
  .text-highlight {{
    background: rgba(41, 158, 148, 0.22);
    border-bottom: 1.5px solid rgba(41, 158, 148, 0.56);
    padding: 1px 2px;
    border-radius: 3px;
  }}
  .hairline-progress {{
    position: absolute;
    left: 0;
    right: 0;
    bottom: 0;
    height: 3.5px;
    background: rgba(67, 52, 34, 0.10);
  }}
  .hairline-fill {{
    width: 42%;
    height: 100%;
    background: linear-gradient(90deg, #386EF2, #299E94);
  }}

  /* Right-mid Floating Apple Watch */
  .watch-hero {{
    position: absolute;
    right: 18px;
    top: 392px;
    width: 168px;
    height: 204px;
    transform: rotate(5deg);
    z-index: 6;
  }}
  .watch-glow {{
    position: absolute;
    inset: -22px;
    border-radius: 50%;
    background: radial-gradient(circle, rgba(56, 110, 242, 0.34) 0%, rgba(41, 158, 148, 0.14) 48%, transparent 72%);
    z-index: 0;
  }}
  .watch-crown {{
    position: absolute;
    right: -7px;
    top: 46px;
    width: 10px;
    height: 30px;
    border-radius: 5px;
    background: linear-gradient(180deg, #626A7A, #2D323D 50%, #4E5666);
    z-index: 1;
  }}
  .watch-side-btn {{
    position: absolute;
    right: -4px;
    top: 94px;
    width: 6px;
    height: 40px;
    border-radius: 4px;
    background: linear-gradient(180deg, #4B5260, #232730);
    z-index: 1;
  }}
  .watch-bezel {{
    position: relative;
    width: 100%;
    height: 100%;
    padding: 10px;
    border-radius: 40px;
    background: linear-gradient(150deg, #484F5E 0%, #1F232C 45%, #11141B 100%);
    box-shadow:
      0 26px 54px rgba(4, 10, 22, 0.68),
      inset 0 0 0 1.5px rgba(255, 255, 255, 0.26);
    z-index: 2;
  }}
  .watch-glass {{
    width: 100%;
    height: 100%;
    border-radius: 30px;
    overflow: hidden;
    background: #000;
  }}
  .watch-glass img {{
    width: 100%;
    height: 100%;
    object-fit: cover;
    display: block;
  }}

  /* Left-mid Floating Warm Paper Quote Postcard */
  .postcard-card {{
    position: absolute;
    left: 20px;
    top: 468px;
    width: 224px;
    padding: 16px 17px 14px;
    border-radius: 18px;
    background: linear-gradient(155deg, #FBF6EA 0%, #F1E5CB 100%);
    color: #3D2F1E;
    box-shadow:
      0 24px 52px rgba(6, 12, 24, 0.52),
      0 2px 6px rgba(6, 12, 24, 0.24),
      inset 0 0 0 1px rgba(255, 252, 244, 0.92);
    transform: rotate(-4.5deg);
    z-index: 5;
  }}
  .pc-top {{
    display: flex;
    align-items: center;
    gap: 9px;
    margin-bottom: 10px;
  }}
  .pc-cover {{
    width: 30px;
    height: 42px;
    border-radius: 5px;
    object-fit: cover;
    box-shadow: 0 5px 12px rgba(32, 22, 10, 0.22);
    flex-shrink: 0;
  }}
  .pc-meta-title {{
    font-size: 11px;
    font-weight: 720;
    color: #2B2014;
    line-height: 1.25;
  }}
  .pc-meta-author {{
    font-size: 9.5px;
    color: #7D6A52;
    margin-top: 2px;
  }}
  .pc-mark {{
    font-family: Georgia, "Times New Roman", serif;
    font-size: 24px;
    line-height: 0.65;
    color: #299E94;
    margin-bottom: 5px;
  }}
  .pc-quote {{
    font-family: "New York", "Songti SC", "STSong", Georgia, serif;
    font-size: 12.5px;
    line-height: 1.58;
    color: #3A2C1B;
    margin-bottom: 10px;
  }}
  .pc-footer {{
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding-top: 8px;
    border-top: 1px solid rgba(67, 52, 34, 0.12);
  }}
  .pc-streak {{
    display: inline-flex;
    align-items: center;
    gap: 5px;
    font-size: 9.5px;
    font-weight: 700;
    color: #1E756D;
    background: rgba(41, 158, 148, 0.14);
    padding: 3px 8px;
    border-radius: 999px;
  }}
  .pc-dots {{
    display: flex;
    gap: 5px;
  }}
  .pc-dot {{
    width: 8px;
    height: 8px;
    border-radius: 50%;
    border: 1px solid rgba(0, 0, 0, 0.15);
  }}
</style>
</head>
<body>
  <div class="canvas">
    <img class="backdrop" src="{bg_uri}" alt="">
    <div class="ambient-glow"></div>

    <div class="iphone-hero">
      <div class="iphone-screen">
        <div class="iphone-status">
          <span>9:41</span>
          <div class="dynamic-island"></div>
          <span>42%</span>
        </div>
        <div class="watch-pill">
          <span class="green-dot"></span>
          <span>{base.esc(ui['watch_turned'])}</span>
        </div>
        <div class="reader-body">
          <div class="running-head">{base.esc(book['title'])}</div>
          <h2 class="chapter-title">{base.esc(ui['reader_heading'])}</h2>
          <p>{base.esc(ui['reader_p1'])}</p>
          <p>{_highlighted_paragraph(ui)}</p>
          <p>{base.esc(ui['reader_p3'])}</p>
        </div>
        <div class="hairline-progress"><div class="hairline-fill"></div></div>
      </div>
    </div>

    <div class="postcard-card">
      <div class="pc-top">
        <img class="pc-cover" src="{cover_uri}" alt="">
        <div>
          <div class="pc-meta-title">{base.esc(book['title'])}</div>
          <div class="pc-meta-author">{base.esc(book['author'])}</div>
        </div>
      </div>
      <div class="pc-mark">“</div>
      <div class="pc-quote">{base.esc(ui['postcard_quote'])}</div>
      <div class="pc-footer">
        <span class="pc-streak"><span class="green-dot"></span>{base.esc(ui['kpi_streak_val'])}</span>
        <div class="pc-dots">
          <span class="pc-dot" style="background:#FAF8F4"></span>
          <span class="pc-dot" style="background:#F4ECD8"></span>
          <span class="pc-dot" style="background:#181B22"></span>
        </div>
      </div>
    </div>

    <div class="watch-hero">
      <div class="watch-glow"></div>
      <div class="watch-crown"></div>
      <div class="watch-side-btn"></div>
      <div class="watch-bezel">
        <div class="watch-glass">
          <img src="{watch_uri}" alt="Apple Watch">
        </div>
      </div>
    </div>
  </div>
</body>
</html>"""


def render_asset(job):
    locale, asset_type, html_str, out_path, tmp_dir = job
    spec = ASSET_SPECS[asset_type]
    cw = spec["w"] // 2
    ch = spec["h"] // 2

    html_file = tmp_dir / f"{locale}_{asset_type}.html"
    raw_png = tmp_dir / f"{locale}_{asset_type}.png"
    html_file.write_text(html_str, encoding="utf-8")

    cmd = [
        base.CHROME_BIN,
        "--headless=new",
        "--disable-gpu",
        "--hide-scrollbars",
        "--no-sandbox",
        "--disable-background-networking",
        "--disable-default-apps",
        "--force-device-scale-factor=2",
        f"--window-size={cw},{ch}",
        f"--screenshot={raw_png}",
        html_file.as_uri(),
    ]
    res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
    if res.returncode != 0 or not raw_png.exists():
        raise RuntimeError(
            f"Chrome failed on {locale}/{asset_type}: {res.stderr.decode()[:300]}"
        )

    im = Image.open(raw_png)
    if im.size != (spec["w"], spec["h"]):
        im = im.resize((spec["w"], spec["h"]), Image.Resampling.LANCZOS)
    if im.mode != "RGB":
        bg = Image.new("RGB", im.size, (15, 23, 38))
        if im.mode == "RGBA":
            bg.paste(im, mask=im.split()[3])
        else:
            bg.paste(im)
        im = bg

    out_path.parent.mkdir(parents=True, exist_ok=True)
    icc_bytes = base.SRGB_ICC.read_bytes() if base.SRGB_ICC.exists() else None
    save_kwargs = {"format": "PNG", "optimize": True}
    if icc_bytes:
        save_kwargs["icc_profile"] = icc_bytes
    im.save(out_path, **save_kwargs)
    return str(out_path)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--locales", nargs="*", default=base.LOCALES)
    parser.add_argument("--workers", type=int, default=4)
    args = parser.parse_args()

    assets = load_event_assets()
    tmp_dir = Path(tempfile.mkdtemp(prefix="pp_events_2_0_"))
    try:
        jobs = []
        for loc in args.locales:
            jobs.append(
                (
                    loc,
                    "EVENT_CARD",
                    build_event_card_html(loc, assets),
                    OUT_ROOT / loc / "EVENT_CARD.png",
                    tmp_dir,
                )
            )
            jobs.append(
                (
                    loc,
                    "EVENT_DETAILS_PAGE",
                    build_event_details_html(loc, assets),
                    OUT_ROOT / loc / "EVENT_DETAILS_PAGE.png",
                    tmp_dir,
                )
            )

        print(f"Rendering {len(jobs)} In-App Event assets using {args.workers} workers...")
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as ex:
            futs = [ex.submit(render_asset, j) for j in jobs]
            for idx, f in enumerate(concurrent.futures.as_completed(futs), 1):
                print(f"  [{idx}/{len(jobs)}] {f.result()}")
        print(f"Done. Assets saved under {OUT_ROOT}")
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
