#!/usr/bin/env python3
"""Rebuild Sources/Resources/Fonts/PagePilotSong.ttf.

iOS ships no Chinese serif, so the large titles use a few glyphs cut from Noto Serif SC
(SIL OFL 1.1, https://github.com/google/fonts/tree/main/ofl/notoserifsc). Run it again after
changing one of TITLE_KEYS in zh-Hans:

    uv run --with fonttools scripts/make-title-font.py 'NotoSerifSC[wght].ttf'
"""

import json
import subprocess
import sys
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

ROOT = Path(__file__).resolve().parents[1]
STRINGS = ROOT / "Sources/Resources/zh-Hans.lproj/Localizable.strings"
OUTPUT = ROOT / "Sources/Resources/Fonts/PagePilotSong.ttf"
# Keep in step with testChineseTitlesUseTheBundledSongFace.
TITLE_KEYS = (
    "onboarding_tour_page1_title",
    "onboarding_tour_page2_title",
    "onboarding_tour_page3_title",
    "onboarding_activation_title",
    "desk_title",
    "desk_bookshelf_section",
    "public_library_tab",
    "public_library_headline",
    "remote_tab",
    "turn_watch_title",
    "turn_phone_title",
    "turn_phone_title_mac",
    "turn_volume_title",
    "turn_clicker_title",
    "turn_screens_title",
    "remote_find_title",
    "remote_found_title",
    "remote_none_title",
    "remote_connecting_title",
    "remote_lost_title",
    "remote_book_title",
    "remote_restore_title",
    "turn_connect_watch",
    "turn_connect_iphone",
    "ipad_page_turn_phone_linked",
    "journal_title",
    "journal_streak_format",
    "journal_month_days_format",
    "journal_first_day_title",
    "journal_quote_box_title",
    "journal_habit_under_minute",
    "stats_hours_minutes",
    "stats_minutes",
    "stats_hour_sentence",
    "stats_locked_title",
    "stats_empty_title",
    "paywall_title",
    "paywall_ipad_watch_title",
    "paywall_cloud_sync_title",
    "paywall_book_limit_title",
    "paywall_notes_limit_title",
    "paywall_post_reading_title",
    "paywall_finished_title",
    "paywall_days_title",
    "paywall_ended_title",
    "paywall_success_title",
    "rescue_offer_title",
    "welcome_offer_title",
    "paywall_ai_picker_title",
    "add_content_sheet_title",
)
# The numbers in some titles, the months on the calendar and the parts of a day
NUMBERS = "0123456789一二三四五六七八九十月凌清晨早上中下午晚点"

strings = json.loads(subprocess.run(
    ["plutil", "-convert", "json", "-o", "-", "--", str(STRINGS)], check=True, capture_output=True, text=True
).stdout)
font = TTFont(sys.argv[1])
options = subset.Options()
options.name_IDs = ["*"]
options.layout_features = []
cutter = subset.Subsetter(options)
cutter.populate(text=NUMBERS + "".join(strings[key] for key in TITLE_KEYS))
cutter.subset(font)
font = instancer.instantiateVariableFont(font, {"wght": 800})

# The license asks modified fonts to carry their own name.
for record, value in {1: "PagePilot Song", 2: "Regular", 3: "PagePilotSong-ExtraBold", 4: "PagePilot Song ExtraBold",
                      6: "PagePilotSong-ExtraBold", 16: None, 17: None, 25: None}.items():
    font["name"].removeNames(nameID=record)
    if value:
        font["name"].setName(value, record, 3, 1, 0x409)
# Two-line titles need the line height of the Latin titles, not the tall CJK default.
em = font["head"].unitsPerEm
hhea, os2 = font["hhea"], font["OS/2"]
hhea.ascent = os2.sTypoAscender = os2.usWinAscent = round(em * 0.98)
hhea.descent = os2.sTypoDescender = -round(em * 0.255)
os2.usWinDescent = round(em * 0.255)
hhea.lineGap = os2.sTypoLineGap = 0
font.save(OUTPUT)
print(OUTPUT.relative_to(ROOT), OUTPUT.stat().st_size, "bytes,", len(font.getBestCmap()), "characters")
