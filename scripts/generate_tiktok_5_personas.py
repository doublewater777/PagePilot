#!/usr/bin/env python3
"""Generate 5 persona-targeted 9:16 (1080x1920) TikTok video reels for PagePilot 3.0.

Each reel has 5 high-contrast BookTok slides rendered from the 3.0 Painted Study
visual engine and stitched with ffmpeg (gentle Ken Burns motion + warm 0.45s
crossfades + 30fps H.264 + AAC track) into a ~16.2s vertical MP4:
  01_bedtime_blanket.mp4   — Winter / Bedtime Under-the-Blanket Apple Watch & iPad Stand
  02_personal_library.mp4  — Personal Library / EPUB / PDF / WebDAV / Calibre OPDS
  03_treadmill_handsfree.mp4 — Treadmill / Bath / Lunch Hands-Occupied Readers
  04_neck_parent_stand.mp4 — Ergonomic Neck-Relief Stand & One-Handed Night Readers
  05_cozy_booktok.mp4      — Cozy BookTok Painted Study & World Classics Aesthetic
"""

from __future__ import annotations

import concurrent.futures
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import generate_store_screenshots_3 as store  # noqa: E402

OUT_ROOT = REPO / "screenshots" / "export" / "social-3.0" / "tiktok-5-personas"
TT_SPEC = {"w": 1080, "h": 1920, "family": "iphone"}

PERSONAS = [
    {
        "slug": "01_bedtime_blanket",
        "title": "Bedtime Under-the-Blanket Apple Watch & Stand",
        "publish_mode": "now",
        "schedule_date": None,
        "schedule_time": None,
        "caption": (
            "POV: It's freezing outside the blanket and you just want to finish one more chapter ❄️🕯️\n\n"
            "No $30 plastic clip blocking your text. Just prop up your iPhone or iPad, tuck both hands under the covers, "
            "and flick your Apple Watch Crown to flip pages instantly in PagePilot 3.0.\n\n"
            "✨ Rewritten 4ms Apple Watch ↔ iPhone ↔ iPad engine\n"
            "🌙 True OLED Midnight theme + Bedside screen lock\n"
            "📚 EPUB, PDF, TXT, WebDAV & World Classics\n\n"
            "Search \"PagePilot\" on the App Store (iPhone, iPad, Watch & Mac). Would you read like this tonight? 👇\n\n"
            "#ReadInBed #BookTok #AppleWatch #CozyReading #HandsFreeReading #iPadReading #WinterReading #PagePilot"
        ),
        "slides": [
            ("01", "watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"night": True, "watch_stats": True},
             ("POV · FREEZING NIGHT", "Keep Both Hands Under the Blanket", "Turn pages from your Apple Watch Crown — zero cold arms.")),
            ("02", "watch_setup", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {},
             ("NO PLASTIC CLIP NEEDED", "Instant Wrist Pairing, 4ms Turn", "Rewritten 3.0 engine reconnects in milliseconds.")),
            ("03", "ipad_watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"watch_stats": True},
             ("IPAD ON BEDSIDE STAND", "Prop Up iPad. Flip From Wrist.", "Watch or iPhone wirelessly controls your propped screen.")),
            ("04", "paper_themes", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {"night": True},
             ("TRUE OLED MIDNIGHT", "Zero Glare Before Sleep", "4 calibrated paper themes + gentle curl + chapter ETA.")),
            ("05", "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {},
             ("PAGEPILOT 3.0 · APP STORE", "Your Quiet Bedtime Study", "Search \"PagePilot\" on iPhone, iPad, Apple Watch & Mac.")),
        ],
    },
    {
        "slug": "02_personal_library",
        "title": "Personal Library EPUB PDF WebDAV Calibre Collectors",
        "publish_mode": "schedule",
        "schedule_date": "2026-12-20",
        "schedule_time": "21:00",
        "caption": (
            "If you have 100+ EPUBs, PDFs, or a Calibre/WebDAV library — stop fighting Apple Books 📚✨\n\n"
            "PagePilot 3.0 gives your entire personal library a warm hand-painted study with ZERO ads and NO forced account:\n"
            "📂 Native EPUB, PDF, TXT & Web-Article-to-EPUB\n"
            "☁️ Direct WebDAV (Synology, Nextcloud), Calibre OPDS & Wi-Fi drag-and-drop\n"
            "🎨 4 calibrated paper themes + warm-paper Quote Postcards\n"
            "📊 Real cross-device reading stats & hand-painted wall streak calendar\n\n"
            "Search \"PagePilot\" on the App Store (iPhone, iPad, Watch & Mac). How many unread EPUBs are in your library? 👀\n\n"
            "#EPUBReader #AppleBooksAlternative #BookTok #Calibre #iPadApps #ProductivityApps #DigitalLibrary #PagePilot"
        ),
        "slides": [
            ("01", "local_import", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {},
             ("STOP FIGHTING APPLE BOOKS", "Every EPUB, PDF & WebDAV Book", "Files, WebDAV, Calibre OPDS, Wi-Fi transfer & Web-to-EPUB.")),
            ("02", "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 52%"), {},
             ("NO ADS · NO FORCED ACCOUNT", "Your Personal Painted Study", "Your current book sits on a warm oak stand, ready to resume.")),
            ("03", "paper_themes", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {"night": True},
             ("4 CALIBRATED PAPER THEMES", "Paper, Sepia, E-Ink & Midnight", "Editorial serif typography + live chapter time remaining.")),
            ("04", "quote_postcard", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {},
             ("HIGHLIGHTS TO POSTCARDS", "Save Lines Worth Keeping", "Turn favorite passages and notes into warm-paper cards.")),
            ("05", "wall_journal", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {},
             ("PAGEPILOT 3.0 · APP STORE", "Every Reading Day on Your Wall", "Hand-painted ink dots + real cross-device reading stats.")),
        ],
    },
    {
        "slug": "03_treadmill_handsfree",
        "title": "Treadmill Bath & Lunch Hands-Occupied Readers",
        "publish_mode": "schedule",
        "schedule_date": "2026-12-24",
        "schedule_time": "21:00",
        "caption": (
            "The easiest treadmill, bath & lunch-break reading hack — zero screen taps needed 🏃‍♀️🛁📖\n\n"
            "When you're walking 12-3-30, eating lunch, or soaking in the tub, reaching up to poke a shaky screen ruins the flow.\n\n"
            "PagePilot 3.0 gives you EVERY hands-free way to turn pages:\n"
            "⌚ Tap your Apple Watch or roll the Crown mid-walk\n"
            "💍 Works with Bluetooth page-turner rings & volume keys\n"
            "⏱️ Pace-matched Auto-Turn + Natural Voice Read-Aloud (TTS)\n\n"
            "Search \"PagePilot\" on the App Store! What are you reading on the treadmill this week? 👇\n\n"
            "#TreadmillReading #12330Workout #CozyCardio #BookTok #HandsFreeReading #AppleWatch #ReadingHack #PagePilot"
        ),
        "slides": [
            ("01", "all_ways_turn", ("chatgpt", "event_details_9x16.png", "warm", "center 56%"), {},
             ("TREADMILL & BATH HACK", "Read With Zero Screen Taps", "Watch, Bluetooth clickers, volume keys, Auto-Turn & voice.")),
            ("02", "watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"night": True, "watch_stats": True},
             ("12-3-30 CARDIO READER", "Tap Your Wrist Mid-Walk", "No reaching for a shaky screen or smudging with wet hands.")),
            ("03", "reader_remote", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {},
             ("BLIND-TAP PHONE REMOTE", "Prop Your iPad. Flip Effortlessly.", "Giant tactile buttons you can tap without looking down.")),
            ("04", "paper_themes", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {},
             ("AUTO-TURN + VOICE TTS", "Set Your Pace & Keep Moving", "Matches your reading speed or reads aloud seamlessly.")),
            ("05", "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {},
             ("PAGEPILOT 3.0 · APP STORE", "Read Anywhere Hands-Free", "EPUB, PDF, TXT & World Classics on iPhone, iPad & Watch.")),
        ],
    },
    {
        "slug": "04_neck_parent_stand",
        "title": "Ergonomic Neck-Relief Stand & One-Handed Night Readers",
        "publish_mode": "schedule",
        "schedule_date": "2026-12-25",
        "schedule_time": "21:00",
        "caption": (
            "Your neck and wrists were not built to hold a heavy tablet for 2 hours every night 😌📱\n\n"
            "Whether you stare at a monitor all day or you're up late feeding a newborn with only one free hand:\n"
            "🖥️ Prop your iPad at eye level on a stand\n"
            "📱 Flip pages blindly with your iPhone, Apple Watch, or volume buttons\n"
            "🌙 True OLED Midnight mode won't wake a sleeping baby\n"
            "🕯️ Even 1 minute a night keeps your quiet reading streak alive\n\n"
            "Search \"PagePilot\" on the App Store. Tag someone whose wrists hurt from holding their tablet 👇\n\n"
            "#ReadingHack #iPadStand #NewMomHacks #Ergonomics #BookTok #HandsFreeReading #iPadReading #PagePilot"
        ),
        "slides": [
            ("01", "reader_remote", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {},
             ("SAVE YOUR NECK & WRISTS", "Eye-Level Stand. Blind-Tap Turns.", "Prop iPad at eye level — flip pages from iPhone or Watch.")),
            ("02", "ipad_watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"watch_stats": True},
             ("ONE-HANDED NIGHT READING", "Perfect for Late-Night Feeds", "No holding a heavy screen while rocking a sleeping baby.")),
            ("03", "all_ways_turn", ("chatgpt", "event_details_9x16.png", "warm", "center 56%"), {},
             ("VOLUME KEYS & AUTO-TURN", "Effortless Single-Hand Control", "Volume buttons, Bluetooth rings, Watch & sleep-timer Auto-Turn.")),
            ("04", "paper_themes", ("chatgpt", "event_details_9x16.png", "warm", "center 50%"), {"night": True},
             ("PITCH-DARK OLED NIGHT", "Soft Glow. Won't Wake Anyone.", "True dark canvas with gentle typography and warm sepia.")),
            ("05", "wall_journal", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {},
             ("PAGEPILOT 3.0 · APP STORE", "1 Quiet Minute Keeps Your Streak", "Hand-painted reading wall calendar across all Apple devices.")),
        ],
    },
    {
        "slug": "05_cozy_booktok",
        "title": "Cozy BookTok Painted Study & World Classics Aesthetic",
        "publish_mode": "schedule",
        "schedule_date": "2026-12-26",
        "schedule_time": "21:00",
        "caption": (
            "What if your ebook app actually felt like a quiet, lamp-lit wooden study instead of a spreadsheet? ✨🕯️\n\n"
            "Welcome to PagePilot 3.0 — every single screen hand-painted for cozy reading:\n"
            "🪵 Your current book resting on a warm oak desk stand\n"
            "🌿 Curated World Classics & OPDS catalogs ready in one tap\n"
            "🎨 Hand-painted wall calendar that drops an ink dot every day you read\n"
            "✉️ Turn favorite highlights into editorial warm-paper Quote Postcards\n\n"
            "No ads. No algorithm feed. Just your books.\n"
            "Search \"PagePilot\" on the App Store (iPhone, iPad, Apple Watch & Mac) 📚\n\n"
            "#CozyBookTok #BookTok #ReadingAesthetic #DarkAcademia #StudyAesthetic #iPadReading #EbookReader #PagePilot"
        ),
        "slides": [
            ("01", "study_desk", ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"), {},
             ("PAGEPILOT 3.0 · PAINTED STUDY", "What If Your Reader Felt Like Home?", "Warm lamp-lit oak desk replacing cold file lists.")),
            ("02", "free_library", ("chatgpt", "bg_garden_library_9x16.png", "garden", "center 56%"), {},
             ("WORLD CLASSICS IN ONE TAP", "Timeless Books & OPDS Catalogs", "Open Austen, Thoreau & Dostoevsky — or import your own EPUBs.")),
            ("03", "wall_journal", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {},
             ("HAND-PAINTED WALL CALENDAR", "Watch Your Reading Year Bloom", "One warm ink dot on the wall for every day you read.")),
            ("04", "quote_postcard", ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"), {},
             ("EDITORIAL QUOTE POSTCARDS", "Frame the Lines That Moved You", "Export highlights with margin notes onto warm paper cards.")),
            ("05", "watch_hero", ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"), {"night": True, "watch_stats": True},
             ("SEARCH PAGEPILOT · APP STORE", "Cozy Aesthetic + Hands-Free Magic", "Available on iPhone, iPad, Apple Watch & Mac.")),
        ],
    },
]


def build_tiktok_stage(scene: str, variant: dict) -> str:
    W, H = 402, 874
    pw = 304
    mt = 10
    night = bool(variant.get("night"))
    watch_stats = bool(variant.get("watch_stats"))
    if scene == "watch_hero":
        inner = store.screen_reader("en-US", W, H, ipad=False, pill_kind="watch", show_themes=False, night=night, watch_clear=True)
        return (
            f'<div class="stage" style="margin-top:{mt}px">'
            f'<div style="position:relative;transform:translateX(-20px)">{store.phone(inner, W, H, pw)}'
            f'<div style="position:absolute;right:-72px;bottom:76px">{store.watch_html("en-US", "phone", 0.70, watch_stats)}</div>'
            f'</div></div>'
        )
    if scene == "watch_setup":
        inner = store.screen_turn_watch("en-US", W, H, ipad=False)
        return (
            f'<div class="stage" style="margin-top:{mt}px">'
            f'<div style="position:relative;transform:translateX(-18px)">{store.phone(inner, W, H, pw)}'
            f'<div style="position:absolute;right:-70px;bottom:76px">{store.watch_html("en-US", "phone", 0.68, True)}</div>'
            f'</div></div>'
        )
    if scene == "ipad_watch_hero":
        pad_inner = store.screen_reader("en-US", 1024, 1366, ipad=True, pill_kind="relay", show_themes=False, night=False, watch_clear=True)
        pad = store.tablet(pad_inner, 1024, 1366, 408)
        return (
            f'<div class="stage" style="margin-top:{mt + 8}px">'
            f'<div style="position:relative;transform:translateX(-14px)">{pad}'
            f'<div style="position:absolute;right:-42px;bottom:56px">{store.watch_html("en-US", "ipad", 0.72, watch_stats)}</div>'
            f'</div></div>'
        )
    if scene == "reader_remote":
        pad_inner = store.screen_reader("en-US", 1024, 1366, ipad=True, pill_kind="relay", show_themes=True)
        pad = store.tablet(pad_inner, 1024, 1366, 372)
        rem = store.phone(store.screen_remote("en-US", W, H), W, H, 264)
        return (
            f'<div class="stage" style="margin-top:{mt + 4}px">'
            f'<div style="position:absolute;left:-78px;top:64px;transform:rotate(-3deg)">{pad}</div>'
            f'<div style="position:absolute;right:24px;top:16px">{rem}</div>'
            f'</div>'
        )
    if scene == "paper_themes":
        inner = store.screen_reader("en-US", W, H, ipad=False, pill_kind="relay", show_themes=True, night=night)
        return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
    if scene == "study_desk":
        inner = store.screen_desk("en-US", W, H, ipad=False)
        return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
    if scene == "local_import":
        inner = store.screen_import("en-US", W, H, ipad=False)
        return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
    if scene == "free_library":
        inner = store.screen_library("en-US", W, H, ipad=False)
        return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
    if scene == "all_ways_turn":
        inner = store.screen_turn_all("en-US", W, H, ipad=False)
        return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
    if scene == "wall_journal":
        inner = store.screen_journal("en-US", W, H, ipad=False)
        return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
    if scene == "quote_postcard":
        inner = store.screen_journal("en-US", W, H, ipad=False, postcard_focus=True)
        return f'<div class="stage" style="margin-top:{mt}px">{store.phone(inner, W, H, pw)}</div>'
    raise ValueError(f"Unknown TikTok scene: {scene}")


def build_tiktok_html(scene: str, bg_spec, variant: dict, copy_tuple) -> str:
    cw, ch = TT_SPEC["w"] // 2, TT_SPEC["h"] // 2  # 540 x 960 @2x = 1080 x 1920
    badge, head, sub = copy_tuple
    bg_src, bg_file, bg_tone, bg_pos = bg_spec
    bg_url = store.backdrop_uri(bg_src, bg_file)
    scrim_cls = "scrim-garden" if bg_tone == "garden" else "scrim-warm"
    css = store.FRAME_CSS % {
        "song": store.uri(store.FONTS / "PagePilotSong.ttf"),
        "literata": store.uri(store.FONTS / "Literata-VariableFont_opsz,wght.ttf"),
    }
    stage_html = build_tiktok_stage(scene, variant)
    head_html = "<br>".join(store.esc(line) for line in head.split("\n"))
    return f"""<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><style>
{css}
html,body{{width:{cw}px;height:{ch}px}}
.canvas{{width:{cw}px;height:{ch}px}}
.headline{{font-size:36px;max-width:488px;line-height:1.14}}
.sub{{font-size:15.5px;max-width:480px}}
.hdr{{padding:52px 26px 0}}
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


def build_reel_video(slide_paths: list[Path], out_mp4: Path) -> Path:
    out_mp4.parent.mkdir(parents=True, exist_ok=True)
    fps = 30
    hold = 3.6
    xfade = 0.45
    frames = int(hold * fps)

    inputs: list[str] = []
    for p in slide_paths:
        inputs += ["-loop", "1", "-t", f"{hold:.2f}", "-i", str(p)]
    inputs += ["-f", "lavfi", "-t", "20", "-i", "anullsrc=channel_layout=stereo:sample_rate=44100"]

    fc_parts: list[str] = []
    for idx in range(len(slide_paths)):
        zoom_expr = "min(zoom+0.00045,1.05)" if idx % 2 == 0 else "max(1.05-0.00045*on,1.0)"
        fc_parts.append(
            f"[{idx}:v]scale=1080:1920,setsar=1,"
            f"zoompan=z='{zoom_expr}':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d={frames}:s=1080x1920:fps={fps},"
            f"format=yuv420p[v{idx}]"
        )

    prev = "v0"
    offset = hold - xfade
    for idx in range(1, len(slide_paths)):
        nxt = f"vx{idx}" if idx < len(slide_paths) - 1 else "vout"
        fc_parts.append(
            f"[{prev}][v{idx}]xfade=transition=fade:duration={xfade:.2f}:offset={offset:.2f}[{nxt}]"
        )
        prev = nxt
        offset += hold - xfade

    total_dur = hold * len(slide_paths) - xfade * (len(slide_paths) - 1)
    audio_idx = len(slide_paths)

    cmd = [
        "ffmpeg", "-y",
        *inputs,
        "-filter_complex", ";".join(fc_parts),
        "-map", "[vout]",
        "-map", f"{audio_idx}:a",
        "-t", f"{total_dur:.2f}",
        "-c:v", "libx264", "-preset", "medium", "-crf", "20",
        "-pix_fmt", "yuv420p", "-movflags", "+faststart",
        "-c:a", "aac", "-b:a", "128k",
        str(out_mp4),
    ]
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return out_mp4


def main() -> None:
    store.BG_DIR = store.DEFAULT_BG_DIR
    OUT_ROOT.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="pp_tt5_"))
    try:
        render_jobs = []
        persona_slides: dict[str, list[Path]] = {}
        for p in PERSONAS:
            slug = p["slug"]
            sdir = OUT_ROOT / slug / "slides"
            sdir.mkdir(parents=True, exist_ok=True)
            paths = []
            for num, scene, bg, variant, copy_tuple in p["slides"]:
                html_doc = build_tiktok_html(scene, bg, variant, copy_tuple)
                out_png = sdir / f"{num}.png"
                render_jobs.append((html_doc, out_png, TT_SPEC, tmp))
                paths.append(out_png)
            persona_slides[slug] = paths

        print(f"Rendering {len(render_jobs)} TikTok persona slides (1080x1920)...", flush=True)
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as ex:
            for i, pth in enumerate(ex.map(store.render, render_jobs), 1):
                if i % 5 == 0 or i == len(render_jobs):
                    print(f"  [{i}/{len(render_jobs)}] {pth}", flush=True)

        print("Stitching 5 TikTok MP4 reels with ffmpeg...", flush=True)
        manifest = []
        with concurrent.futures.ThreadPoolExecutor(max_workers=3) as ex:
            futs = {}
            for p in PERSONAS:
                slug = p["slug"]
                mp4 = OUT_ROOT / f"{slug}.mp4"
                futs[ex.submit(build_reel_video, persona_slides[slug], mp4)] = (p, mp4)
            for fut in concurrent.futures.as_completed(futs):
                p, mp4 = futs[fut]
                fut.result()
                mb = mp4.stat().st_size / (1024 * 1024)
                print(f"  Built {mp4.name} ({mb:.1f} MB)", flush=True)
                manifest.append({
                    "slug": p["slug"],
                    "title": p["title"],
                    "mp4": str(mp4),
                    "hook_slide": str(persona_slides[p["slug"]][0]),
                    "publish_mode": p["publish_mode"],
                    "schedule_date": p["schedule_date"],
                    "schedule_time": p["schedule_time"],
                    "caption": p["caption"],
                })
        manifest.sort(key=lambda x: x["slug"])
        mpath = OUT_ROOT / "manifest.json"
        mpath.write_text(json.dumps(manifest, ensure_ascii=False, indent=2))
        print("Saved manifest:", mpath)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
