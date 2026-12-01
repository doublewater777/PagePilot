#!/usr/bin/env python3
"""
PagePilot 2.0.1 App Store Product Page Header & Search Results Artwork Generator.

Generates Apple App Store Connect 2026 creative assets across all 5 locales
(zh-Hans, en-US, de-DE, es-ES, fr-FR):
  - HEADER (Product Page Header / 标题): 5244x2950 (16:9, RGB sRGB PNG)
  - SEARCH (Search Results / 搜索结果)  : 1920x1280 (3:2, RGB sRGB PNG)

Reuses the verified PagePilot 2.0 editorial composition (warm midnight-amber
studio backdrop, Quote Postcard, landscape iPad Sepia Reader, and real localized
Apple Watch remote) with safe margins for Apple's adaptive cropping and overlays.

Outputs under screenshots/export/header-search-2.0.1/<locale>/{HEADER,SEARCH}.png
"""

import argparse
import concurrent.futures
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from PIL import Image

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import generate_in_app_event_assets as ev  # noqa: E402
import generate_store_screenshots_v2 as base  # noqa: E402

OUT_ROOT = REPO_ROOT / "screenshots" / "export" / "header-search-2.0.1"

SPECS = {
    # Render at 1748x984 @3x -> exact 5244x2950
    "HEADER": {"w": 5244, "h": 2950, "css_w": 960, "css_h": 540, "scale": 3},
    # Render at 960x640 @2x -> exact 1920x1280 (3:2)
    "SEARCH": {"w": 1920, "h": 1280, "css_w": 960, "css_h": 640, "scale": 2},
}


def build_header_html(locale: str, assets: dict) -> str:
    # Reuse the verified 16:9 composition; rendered at 3x and crisply scaled to 5244x2950.
    return ev.build_event_card_html(locale, assets)


def build_search_html(locale: str, assets: dict) -> str:
    # Adapt the 960x540 composition cleanly to 960x640 (3:2) with centered vertical balance.
    doc = ev.build_event_card_html(locale, assets)
    doc = doc.replace("height: 540px;", "height: 640px;")
    doc = doc.replace("top: 32px;", "top: 76px;")
    doc = doc.replace("top: 86px;", "top: 132px;")
    doc = doc.replace("top: 78px;", "top: 124px;")
    doc = doc.replace("top: 138px;", "top: 184px;")
    return doc


def render_one(job):
    locale, kind, html_str, out_path, tmp_dir = job
    spec = SPECS[kind]
    html_file = tmp_dir / f"{locale}_{kind}.html"
    raw_png = tmp_dir / f"{locale}_{kind}.png"
    html_file.write_text(html_str, encoding="utf-8")

    cmd = [
        base.CHROME_BIN,
        "--headless=new",
        "--disable-gpu",
        "--hide-scrollbars",
        "--no-sandbox",
        "--disable-background-networking",
        "--disable-default-apps",
        f"--force-device-scale-factor={spec['scale']}",
        f"--window-size={spec['css_w']},{spec['css_h']}",
        f"--screenshot={raw_png}",
        html_file.as_uri(),
    ]
    res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=90)
    if res.returncode != 0 or not raw_png.exists():
        raise RuntimeError(f"Chrome failed on {locale}/{kind}: {res.stderr.decode()[:300]}")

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

    assets = ev.load_event_assets()
    tmp_dir = Path(tempfile.mkdtemp(prefix="pp_hdr_search_"))
    try:
        jobs = []
        for loc in args.locales:
            jobs.append((loc, "HEADER", build_header_html(loc, assets), OUT_ROOT / loc / "HEADER.png", tmp_dir))
            jobs.append((loc, "SEARCH", build_search_html(loc, assets), OUT_ROOT / loc / "SEARCH.png", tmp_dir))

        print(f"Rendering {len(jobs)} Header & Search assets using {args.workers} workers...")
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as ex:
            futs = [ex.submit(render_one, j) for j in jobs]
            for i, f in enumerate(concurrent.futures.as_completed(futs), 1):
                print(f"  [{i}/{len(jobs)}] {f.result()}")
        print(f"Done. Assets saved under {OUT_ROOT}")
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
