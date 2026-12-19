#!/usr/bin/env python3
"""PagePilot 3.0 Social Launch Asset Generator (Xiaohongshu 3:4 + TikTok 9:16 & MP4 Reel).

Highlights the massive 2.0 -> 3.0 leap:
  - Painted Study UI overhaul (every screen becomes a warm hand-painted room)
  - 100x faster & rock-solid Apple Watch <-> iPhone <-> iPad connectivity
  - iPhone Wireless Remote for iPad & Mac + 4 calibrated paper themes
  - Painted Wall Calendar, cross-device reading stats sync & Quote Postcards
  - All hands-free ways (volume keys, Bluetooth clickers, Auto-Turn, TTS)
  - Effortless local/cloud import (China-compliant for Xiaohongshu; Classics+OPDS for TikTok)

Outputs:
  1. Xiaohongshu 3:4 portrait carousel (1242x1656, 6 slides):
     screenshots/export/social-3.0/xiaohongshu/01..06.png
  2. TikTok 9:16 vertical slides (1080x1920, 6 slides):
     screenshots/export/social-3.0/tiktok/slides/01..06.png
  3. TikTok 9:16 ~19s smooth launch reel MP4 (1080x1920, 30fps, H.264 yuv420p):
     screenshots/export/social-3.0/tiktok/pagepilot_3_0_launch_tiktok.mp4
"""

from __future__ import annotations

import concurrent.futures
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import generate_store_screenshots_3 as store  # noqa: E402

OUT_XHS = REPO / "screenshots" / "export" / "social-3.0" / "xiaohongshu"
OUT_TT_SLIDES = REPO / "screenshots" / "export" / "social-3.0" / "tiktok" / "slides"
OUT_TT_MP4 = REPO / "screenshots" / "export" / "social-3.0" / "tiktok" / "pagepilot_3_0_launch_tiktok.mp4"

XHS_SPEC = {"w": 1242, "h": 1656, "family": "xhs"}
TT_SPEC = {"w": 1080, "h": 1920, "family": "tiktok"}

XHS_SLIDES = [
    (
        "01",
        "cover_desk_watch",
        ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 52%"),
        ("PAGEPILOT 3.0 史诗级大改版 · 已上架", "从 2.0 到 3.0\n把阅读 App 画成书房", "暖光手绘书房 + 手表翻页提速百倍，每晚都想打开读"),
    ),
    (
        "02",
        "watch_hero",
        ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"),
        ("3.0 底层重做 · 连接稳如磐石", "手表隔空翻页\n快到几乎零延迟", "单包直发 + 断线秒连 + 锁屏保活，被窝里转表冠即翻"),
    ),
    (
        "03",
        "reader_remote",
        ("chatgpt", "event_details_9x16.png", "warm", "center 48%"),
        ("IPHONE 秒变遥控器 · 四套护眼纸感", "iPad 放支架\n手机盲按翻大屏", "晨纸、羊皮、墨水、深夜四套纸感，护眼远读不费手"),
    ),
    (
        "04",
        "wall_journal",
        ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"),
        ("3.0 全新印记 · 跨设备时长同步", "读过的日子\n挂在手绘书房墙上", "iCloud 同步每日阅读分钟数 · 金句一键生成暖纸明信片"),
    ),
    (
        "05",
        "all_ways_turn",
        ("chatgpt", "event_details_9x16.png", "warm", "center 58%"),
        ("全方式解放双手 · 怎么舒服怎么读", "音量键、翻页器\n自动翻页全支持", "兼容蓝牙翻页戒、自适应定时自动翻页与自然语音朗读"),
    ),
    (
        "06",
        "local_import",
        ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"),
        ("无广告不逼登录 · 全格式好书上桌", "EPUB、PDF、TXT\n一秒摆上暖光书桌", "支持文件导入、网页转书、Wi-Fi 传书与坚果云 WebDAV"),
    ),
]

TT_SLIDES = [
    (
        "01",
        "cover_desk_watch",
        ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 52%"),
        ("PAGEPILOT 2.0 → 3.0 MAJOR UPGRADE", "I Redesigned My Ebook App\nInto a Painted Study", "Warm hand-painted rooms + instant Apple Watch page turns"),
    ),
    (
        "02",
        "watch_hero",
        ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"),
        ("REBUILT IN 3.0 · ULTRA-FAST SYNC", "Turn Pages Under\nthe Blankets", "Instant Apple Watch Crown & tap control for iPhone & iPad"),
    ),
    (
        "03",
        "reader_remote",
        ("chatgpt", "event_details_9x16.png", "warm", "center 48%"),
        ("COZY IPAD DESK SETUP", "Prop Up iPad,\nTap Your iPhone", "Turn your iPhone into a blind-tap remote + 4 paper themes"),
    ),
    (
        "04",
        "wall_journal",
        ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"),
        ("3.0 JOURNAL & CROSS-DEVICE STATS", "Every Reading Day,\non the Wall", "Hand-painted streak calendar & shareable quote postcards"),
    ),
    (
        "05",
        "free_library",
        ("chatgpt", "bg_garden_library_9x16.png", "garden", "center 56%"),
        ("YOUR BOOKS & WORLD CLASSICS", "EPUB, PDF, WebDAV\n& OPDS Catalogs", "Import your files, web articles, or browse public classics"),
    ),
    (
        "06",
        "all_ways_turn",
        ("chatgpt", "event_details_9x16.png", "warm", "center 58%"),
        ("SEARCH “PAGEPILOT” ON APP STORE", "Every Way to Read\nHands-Free", "Watch, iPhone remote, volume keys, clickers & voice TTS"),
    ),
]


def build_social_stage(locale: str, scene: str, platform: str) -> str:
    W, H = 402, 874
    if platform == "xhs":
        pw = 336
        mt = 14
        if scene == "cover_desk_watch":
            inner = store.screen_desk(locale, W, H, ipad=False)
            return (
                f'<div class="stage" style="margin-top:{mt}px">'
                f'<div style="position:relative;transform:translateX(-24px)">{store.phone(inner, W, H, pw)}'
                f'<div style="position:absolute;right:-82px;bottom:146px">{store.watch_html(locale, "phone", 0.76, True)}</div>'
                f'</div></div>'
            )
        if scene == "watch_hero":
            inner = store.screen_reader(locale, W, H, ipad=False, pill_kind="watch", show_themes=False, night=False, watch_clear=True)
            return (
                f'<div class="stage" style="margin-top:{mt}px">'
                f'<div style="position:relative;transform:translateX(-24px)">{store.phone(inner, W, H, pw)}'
                f'<div style="position:absolute;right:-82px;bottom:142px">{store.watch_html(locale, "phone", 0.76, True)}</div>'
                f'</div></div>'
            )
        if scene == "reader_remote":
            pad_inner = store.screen_reader(locale, 1024, 1366, ipad=True, pill_kind="relay", show_themes=True)
            pad = store.tablet(pad_inner, 1024, 1366, 400)
            rem = store.phone(store.screen_remote(locale, W, H), W, H, 288)
            return (
                f'<div class="stage" style="margin-top:{mt + 4}px">'
                f'<div style="position:absolute;left:-76px;top:58px;transform:rotate(-3deg)">{pad}</div>'
                f'<div style="position:absolute;right:24px;top:14px">{rem}</div>'
                f'</div>'
            )
        if scene == "wall_journal":
            inner = store.screen_journal(locale, W, H, ipad=False)
            return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
        if scene == "all_ways_turn":
            inner = store.screen_turn_all(locale, W, H, ipad=False)
            return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
        if scene == "local_import":
            inner = store.screen_import(locale, W, H, ipad=False)
            return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'

    # TikTok 9:16 (CSS 540x960 @2x = 1080x1920)
    pw = 304
    mt = 10
    if scene == "cover_desk_watch":
        inner = store.screen_desk(locale, W, H, ipad=False)
        return (
            f'<div class="stage" style="margin-top:{mt}px">'
            f'<div style="position:relative;transform:translateX(-20px)">{store.phone(inner, W, H, pw)}'
            f'<div style="position:absolute;right:-72px;bottom:76px">{store.watch_html(locale, "phone", 0.70, True)}</div>'
            f'</div></div>'
        )
    if scene == "watch_hero":
        inner = store.screen_reader(locale, W, H, ipad=False, pill_kind="watch", show_themes=False, night=True, watch_clear=True)
        return (
            f'<div class="stage" style="margin-top:{mt}px">'
            f'<div style="position:relative;transform:translateX(-20px)">{store.phone(inner, W, H, pw)}'
            f'<div style="position:absolute;right:-72px;bottom:76px">{store.watch_html(locale, "phone", 0.70, True)}</div>'
            f'</div></div>'
        )
    if scene == "reader_remote":
        pad_inner = store.screen_reader(locale, 1024, 1366, ipad=True, pill_kind="relay", show_themes=True)
        pad = store.tablet(pad_inner, 1024, 1366, 372)
        rem = store.phone(store.screen_remote(locale, W, H), W, H, 264)
        return (
            f'<div class="stage" style="margin-top:{mt + 4}px">'
            f'<div style="position:absolute;left:-78px;top:64px;transform:rotate(-3deg)">{pad}</div>'
            f'<div style="position:absolute;right:24px;top:16px">{rem}</div>'
            f'</div>'
        )
    if scene == "wall_journal":
        inner = store.screen_journal(locale, W, H, ipad=False)
        return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
    if scene == "free_library":
        inner = store.screen_library(locale, W, H, ipad=False)
        return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
    if scene == "all_ways_turn":
        inner = store.screen_turn_all(locale, W, H, ipad=False)
        return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
    raise ValueError(f"Unknown scene {scene}")


def build_social_html(locale: str, platform: str, scene: str, bg_spec, copy_tuple) -> str:
    spec = XHS_SPEC if platform == "xhs" else TT_SPEC
    cw, ch = spec["w"] // 2, spec["h"] // 2
    badge, head, sub = copy_tuple
    bg_src, bg_file, bg_tone, bg_pos = bg_spec

    bg_url = store.backdrop_uri(bg_src, bg_file)
    scrim_cls = "scrim-garden" if bg_tone == "garden" else "scrim-warm"
    css = store.FRAME_CSS % {
        "song": store.uri(store.FONTS / "PagePilotSong.ttf"),
        "literata": store.uri(store.FONTS / "Literata-VariableFont_opsz,wght.ttf"),
    }

    if platform == "xhs":
        hdr_pad, h_size, s_size, maxw = "30px 28px 0", 42, 17, 565
    else:
        hdr_pad, h_size, s_size, maxw = "52px 26px 0", 36, 15.5, 488

    stage_html = build_social_stage(locale, scene, platform)
    lang = "zh-Hans" if locale == "zh-Hans" else "en"
    head_html = "<br>".join(store.esc(line) for line in head.split("\n"))

    doc = f"""<!DOCTYPE html><html lang="{lang}"><head><meta charset="utf-8"><style>
{css}
html,body{{width:{cw}px;height:{ch}px}}
.canvas{{width:{cw}px;height:{ch}px}}
.headline{{font-size:{h_size}px;max-width:{maxw}px;line-height:1.14}}
.sub{{font-size:{s_size}px;max-width:{maxw - 8}px}}
.hdr{{padding:{hdr_pad}}}
{store.SCREEN_CSS}
</style></head><body><div class="canvas">
<div class="bgimg" style="background-image:url({bg_url});background-position:{bg_pos}"></div>
<div class="{scrim_cls}"></div>
<div class="hdr">
  <div class="kicker">{store.esc(badge)}</div>
  <div class="headline" id="hl">{head_html}</div>
  <div class="sub" id="sb">{store.esc(sub)}</div>
</div>
{stage_html}
</div>
<script>
const hl=document.getElementById('hl');
let fs=parseFloat(getComputedStyle(hl).fontSize);
const lh=()=>parseFloat(getComputedStyle(hl).lineHeight);
while(hl.getBoundingClientRect().height>lh()*2.25&&fs>24){{fs-=1;hl.style.fontSize=fs+'px';}}
const sb=document.getElementById('sb');
let sfs=parseFloat(getComputedStyle(sb).fontSize);
const slh=()=>parseFloat(getComputedStyle(sb).lineHeight);
while(sb.getBoundingClientRect().height>slh()*2.2&&sfs>13){{sfs-=0.5;sb.style.fontSize=sfs+'px';}}
</script></body></html>"""

    if locale == "zh-Hans":
        store.assert_cn_compliance(locale, doc, f"social-3.0/{platform}/{scene}")
    return doc


def build_tiktok_mp4(slide_paths: list[Path], out_mp4: Path):
    """Build a crisp ~18.75s 1080x1920 30fps MP4 reel with gentle Ken Burns zoom + smooth crossfades."""
    dur = 3.5
    fade = 0.45
    fps = 30
    frames = int(dur * fps)

    inputs = []
    filters = []
    for i, p in enumerate(slide_paths):
        inputs += ["-loop", "1", "-t", str(dur), "-i", str(p)]
        filters.append(
            f"[{i}:v]scale=1200:2134:flags=lanczos,"
            f"zoompan=z='1+0.045*on/{frames}':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d={frames}:s=1080x1920:fps={fps},"
            f"format=yuv420p,setsar=1[v{i}]"
        )

    prev = "v0"
    for i in range(1, len(slide_paths)):
        offset = round(i * (dur - fade), 3)
        out_label = f"xf{i}" if i < len(slide_paths) - 1 else "vout"
        filters.append(f"[{prev}][v{i}]xfade=transition=fade:duration={fade}:offset={offset}[{out_label}]")
        prev = out_label

    total_dur = round(len(slide_paths) * dur - (len(slide_paths) - 1) * fade, 2)
    out_mp4.parent.mkdir(parents=True, exist_ok=True)
    cmd = [
        "ffmpeg", "-y",
        *inputs,
        "-f", "lavfi", "-t", str(total_dur), "-i", "anullsrc=channel_layout=stereo:sample_rate=44100",
        "-filter_complex", ";".join(filters),
        "-map", "[vout]",
        "-map", f"{len(slide_paths)}:a",
        "-c:v", "libx264", "-preset", "medium", "-crf", "18", "-pix_fmt", "yuv420p",
        "-c:a", "aac", "-b:a", "128k",
        "-movflags", "+faststart",
        "-shortest",
        str(out_mp4),
    ]
    subprocess.check_call(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    print(f"Built TikTok MP4 reel ({total_dur}s) -> {out_mp4} ({out_mp4.stat().st_size // 1024} KB)", flush=True)


def main():
    tmp = Path(tempfile.mkdtemp(prefix="pp_social3_"))
    try:
        jobs = []
        for num, scene, bg, copy_t in XHS_SLIDES:
            doc = build_social_html("zh-Hans", "xhs", scene, bg, copy_t)
            jobs.append((doc, OUT_XHS / f"{num}.png", XHS_SPEC, tmp))
        tt_paths = []
        for num, scene, bg, copy_t in TT_SLIDES:
            doc = build_social_html("en-US", "tiktok", scene, bg, copy_t)
            p = OUT_TT_SLIDES / f"{num}.png"
            tt_paths.append(p)
            jobs.append((doc, p, TT_SPEC, tmp))

        print(f"Rendering {len(jobs)} social launch visuals (6 Xiaohongshu 3:4 + 6 TikTok 9:16)...", flush=True)
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as ex:
            for p in ex.map(store.render, jobs):
                print(f"  Rendered: {p}", flush=True)

        build_tiktok_mp4(tt_paths, OUT_TT_MP4)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
