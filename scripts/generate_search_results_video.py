#!/usr/bin/env python3
"""
PagePilot 2.0.1 App Store Search Results Looping Showcase Video Generator.

Generates 1920x1280 (3:2), 30fps, 12-second seamless looping H.264 MP4 videos
across all 5 locales (zh-Hans, en-US, de-DE, es-ES, fr-FR) for the App Store
Connect "Search Results" (搜索结果) creative asset slot.

Outputs under screenshots/export/search-video-2.0.1/<locale>/SEARCH_VIDEO.mp4
"""

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = Path(__file__).resolve().parent.parent
STORE_DIR = REPO_ROOT / "screenshots" / "export" / "store-v2"
HEADER_DIR = REPO_ROOT / "screenshots" / "export" / "header-search-2.0.1"
OUT_ROOT = REPO_ROOT / "screenshots" / "export" / "search-video-2.0.1"

W, H = 1920, 1280
LOCALES = ["zh-Hans", "en-US", "de-DE", "es-ES", "fr-FR"]
FFMPEG = "/opt/homebrew/bin/ffmpeg"


def make_widescreen_card(duo_png: Path, out_png: Path, bg_rgb: tuple[int, int, int]):
    """Compose a native 1920x1280 (3:2) editorial frame from a 2007x2853 iPhone Duo slide."""
    src = Image.open(duo_png).convert("RGB")
    # Create soft blurred full-bleed backdrop from the slide itself
    bg = src.resize((W, H), Image.Resampling.LANCZOS).filter(ImageFilter.GaussianBlur(radius=48))
    # Subtle dark/warm tint overlay so the center hero pops cleanly
    tint = Image.new("RGB", (W, H), bg_rgb)
    bg = Image.blend(bg, tint, 0.32)

    # Fit the hero slide cleanly inside 1920x1280 with generous breathing room
    target_h = 1180
    target_w = int(src.width * (target_h / src.height))
    hero = src.resize((target_w, target_h), Image.Resampling.LANCZOS)

    # Rounded mask for hero card
    radius = 36
    mask = Image.new("L", (target_w, target_h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, target_w - 1, target_h - 1], radius=radius, fill=255)

    # Soft drop shadow
    x = (W - target_w) // 2
    y = (H - target_h) // 2
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        [x + 6, y + 18, x + target_w + 6, y + target_h + 18],
        radius=radius,
        fill=(0, 0, 0, 120),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=28))

    canvas = bg.convert("RGBA")
    canvas = Image.alpha_composite(canvas, shadow)
    canvas.paste(hero.convert("RGBA"), (x, y), mask)
    canvas.convert("RGB").save(out_png, format="PNG")


def build_locale_video(locale: str):
    tmp_dir = Path(tempfile.mkdtemp(prefix=f"pp_svid_{locale}_"))
    try:
        # 4 keyframes:
        # 0: Brand Hero (existing 1920x1280 SEARCH.png — great poster frame!)
        # 1: Watch Hands-Free Reader (iPhone Duo slide 01)
        # 2: Unified Desk & Bookshelf (iPhone Duo slide 02)
        # 3: Journal & Quote Postcards (iPhone Duo slide 04)
        f0 = tmp_dir / "f0.png"
        f1 = tmp_dir / "f1.png"
        f2 = tmp_dir / "f2.png"
        f3 = tmp_dir / "f3.png"

        shutil.copy2(HEADER_DIR / locale / "SEARCH.png", f0)
        duo_dir = STORE_DIR / locale / "APP_IPHONE_DUO"
        make_widescreen_card(duo_dir / "01_handsfree_watch.png", f1, (14, 18, 30))
        make_widescreen_card(duo_dir / "02_desk_micro_reading.png", f2, (46, 38, 30))
        make_widescreen_card(duo_dir / "04_journal_postcard.png", f3, (44, 36, 28))

        out_path = OUT_ROOT / locale / "SEARCH_VIDEO.mp4"
        out_path.parent.mkdir(parents=True, exist_ok=True)

        # 4 clips x 4.5s each with 0.6s smooth crossfades + subtle zoompan -> 16.2s (within Apple's 15-30s video spec)
        # Includes silent stereo 44.1kHz AAC audio track for Apple App Store video compliance.
        fc = (
            "[0:v]scale=2016:1344,zoompan=z='min(zoom+0.0004,1.05)':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=135:s=1920x1280:fps=30,format=yuv420p[v0];"
            "[1:v]scale=2016:1344,zoompan=z='min(zoom+0.0004,1.05)':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=135:s=1920x1280:fps=30,format=yuv420p[v1];"
            "[2:v]scale=2016:1344,zoompan=z='min(zoom+0.0004,1.05)':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=135:s=1920x1280:fps=30,format=yuv420p[v2];"
            "[3:v]scale=2016:1344,zoompan=z='min(zoom+0.0004,1.05)':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=135:s=1920x1280:fps=30,format=yuv420p[v3];"
            "[v0][v1]xfade=transition=fade:duration=0.6:offset=3.9[v01];"
            "[v01][v2]xfade=transition=fade:duration=0.6:offset=7.8[v012];"
            "[v012][v3]xfade=transition=fade:duration=0.6:offset=11.7[vout]"
        )

        cmd = [
            FFMPEG, "-y",
            "-loop", "1", "-t", "4.5", "-i", str(f0),
            "-loop", "1", "-t", "4.5", "-i", str(f1),
            "-loop", "1", "-t", "4.5", "-i", str(f2),
            "-loop", "1", "-t", "4.5", "-i", str(f3),
            "-f", "lavfi", "-t", "16.2", "-i", "anullsrc=r=44100:cl=stereo",
            "-filter_complex", fc,
            "-map", "[vout]",
            "-map", "4:a",
            "-c:v", "libx264",
            "-profile:v", "high",
            "-level", "4.1",
            "-pix_fmt", "yuv420p",
            "-r", "30",
            "-crf", "18",
            "-c:a", "aac",
            "-b:a", "128k",
            "-ar", "44100",
            "-movflags", "+faststart",
            "-shortest",
            str(out_path),
        ]
        res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if res.returncode != 0:
            raise RuntimeError(f"ffmpeg failed for {locale}:\n{res.stderr.decode()[-600:]}")
        size_mb = out_path.stat().st_size / (1024 * 1024)
        print(f"Generated {out_path} ({size_mb:.2f} MB)")
        return out_path
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--locales", nargs="*", default=LOCALES)
    args = parser.parse_args()
    for loc in args.locales:
        build_locale_video(loc)


if __name__ == "__main__":
    main()
