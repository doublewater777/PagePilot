#!/usr/bin/env python3
"""PagePilot 3.0 App Store screenshot generator ("painted study" + bespoke oil backdrops).

Renders the 6-slide localized PagePilot 3.0 App Store gallery across all 5 locales
(zh-Hans, en-US, de-DE, fr-FR, es-ES) and 4 display types:
  - APP_IPHONE_65         (1242x2688)
  - APP_IPHONE_67         (1290x2796)
  - APP_IPAD_PRO_3GEN_129 (2048x2732)
  - APP_DESKTOP           (2880x1800)

China compliance (zh-Hans):
  - Strictly 3-tab bar (no public library tab)
  - Slide 04 renders local import (EPUB/PDF/TXT + Web Page + Wi-Fi Transfer + WebDAV)
  - ZERO mention of 公开书库, 公版, or OPDS anywhere in zh-Hans

Outputs alpha-free RGB sRGB PNGs to screenshots/export/store-3.0/<locale>/<DISPLAY_TYPE>/01..06.png.
"""

from __future__ import annotations

import argparse
import base64
import concurrent.futures
import html
import io
import json
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

from PIL import Image

REPO = Path(__file__).resolve().parent.parent
ART = REPO / "screenshots" / "art-3.0"
OLD_ART = REPO / "screenshots" / "art"
FONTS = REPO / "Sources" / "Resources" / "Fonts"
OUT_ROOT = REPO / "screenshots" / "export" / "store-3.0"
DEFAULT_BG_DIR = Path(
    "/Users/yangpan/.t3/userdata/providers/antigravity/"
    "ac0a3dfd6dddb20962cecff6ee5fe65e19d3923be20e52c5ab52ff877f7e4c32/"
    "antigravity-acp/brain/183518ed-7938-426f-980c-130429272c2e/scratch/chatgpt/out"
)
BG_DIR = DEFAULT_BG_DIR

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SRGB_ICC = Path("/System/Library/ColorSync/Profiles/sRGB IEC61966-2.1.icc")

LOCALES = ["zh-Hans", "en-US", "de-DE", "fr-FR", "es-ES"]
LPROJ = {"zh-Hans": "zh-Hans", "en-US": "en", "es-ES": "es", "fr-FR": "fr", "de-DE": "de"}

DEVICES = {
    "APP_IPHONE_65": {"w": 1242, "h": 2688, "family": "iphone"},
    "APP_IPHONE_67": {"w": 1290, "h": 2796, "family": "iphone"},
    "APP_IPAD_PRO_3GEN_129": {"w": 2048, "h": 2732, "family": "ipad"},
    "APP_DESKTOP": {"w": 2880, "h": 1800, "family": "mac"},
}

SLIDES_INTL = [
    ("01", "watch_hero"),
    ("02", "study_desk"),
    ("03", "ai_listening"),
    ("04", "free_library"),
    ("05", "reader_remote"),
    ("06", "wall_journal"),
    ("07", "all_ways_turn"),
]

SLIDES_CN = [
    ("01", "watch_hero"),
    ("02", "study_desk"),
    ("03", "ai_listening"),
    ("04", "local_import"),
    ("05", "reader_remote"),
    ("06", "wall_journal"),
    ("07", "all_ways_turn"),
]

CN_FORBIDDEN = ("公开书库", "公版", "OPDS", "opds")
MICRO_FORBIDDEN = ("微读", "微阅读", "Micro Read", "Micro-Reading", "MICRO-READING", "MIKROLESEN", "MICRO-LECTURE", "MICROLECTURA", "desk_micro_5min_button")


def slides_for(locale: str):
    return SLIDES_CN if locale == "zh-Hans" else SLIDES_INTL


# ---------------------------------------------------------------------------
# Marketing copy: (badge, headline, subtitle)
# ---------------------------------------------------------------------------
STORE_COPY = {
    "zh-Hans": {
        "watch_hero": (
            "APPLE WATCH 暗房盲操翻页",
            "抬腕盲按，隔空翻页",
            "纯黑 OLED 暗房不晃眼，转表冠或轻点手表即翻 iPhone 与 iPad",
        ),
        "study_desk": (
            "EPUB · PDF · MOBI · AZW3 · TXT",
            "全格式暖光书房，本地随心读",
            "无广告不逼登录，EPUB、PDF、MOBI、AZW3 摆上暖光书桌",
        ),
        "reader_remote": (
            "暗房盲操遥控 · 四套纸感",
            "手机轻点，大屏即翻",
            "iPad 与 Mac 放上支架远读，纯黑暗房盲操不晃眼",
        ),
        "local_import": (
            "全格式导入 · WI-FI · WEBDAV",
            "全格式好书，轻松上桌",
            "支持 EPUB / PDF / MOBI / AZW3 / TXT、网页转书、Calibre 与 WebDAV",
        ),
        "ai_listening": (
            "AI 歌词级听书 · 10 大语音引擎",
            "像听音乐一样听整本书",
            "逐句高亮同步滚动，内置 Azure、豆包、ElevenLabs 等 10 大 AI 朗读",
        ),
        "wall_journal": (
            "阅读印记 · OBSIDIAN & NOTION",
            "读过的日子，挂在墙上",
            "手绘挂历记录连读，书摘一键生成明信片或同步至 Obsidian 与 Notion",
        ),
        "all_ways_turn": (
            "全方式翻页 · 朗读与自动翻",
            "怎么舒服，就怎么翻页",
            "音量键、蓝牙翻页器、自动翻页与语音朗读全支持",
        ),
    },
    "en-US": {
        "watch_hero": (
            "APPLE WATCH BLIND-TAP REMOTE",
            "Turn Pages from Apple Watch",
            "OLED darkroom tap or Digital Crown flips iPhone, iPad & Mac.",
        ),
        "study_desk": (
            "EPUB · PDF · MOBI · AZW3 · TXT",
            "Every Book Format, One Warm Desk",
            "Zero ads, no sign-in—import EPUB, PDF, MOBI, AZW3 & Calibre.",
        ),
        "reader_remote": (
            "DARKROOM REMOTE · 4 PAPER THEMES",
            "Prop Up iPad, Tap Your iPhone",
            "OLED blind-tap remote for iPad, Mac & Bluetooth e-readers.",
        ),
        "free_library": (
            "ALL FORMATS · CALIBRE & OPDS",
            "Every Book Format, Ready to Read",
            "EPUB, PDF, MOBI, AZW3, Calibre, WebDAV & world classics.",
        ),
        "ai_listening": (
            "AI LYRICS LISTENING · 10 VOICES",
            "AI Voice Read-Aloud & Live Lyrics",
            "Sentence-synced lyrics with Azure, ElevenLabs, OpenAI & 7 more.",
        ),
        "wall_journal": (
            "STREAKS · OBSIDIAN & NOTION",
            "Every Reading Day, on the Wall",
            "Track streaks, share quote postcards & sync notes to Obsidian or Notion.",
        ),
        "all_ways_turn": (
            "ALL-WAYS TURN · READ ALOUD",
            "Every Way to Read Hands-Free",
            "Volume keys, Bluetooth clickers, Auto-Turn, TTS & quote cards.",
        ),
    },
    "de-DE": {
        "watch_hero": (
            "APPLE WATCH STEUERUNG",
            "Freihändig am Handgelenk blättern",
            "Digital Crown drehen oder tippen – iPhone & iPad blättern um.",
        ),
        "study_desk": (
            "3.0 GEMALTES LESEZIMMER",
            "Ein gemalter Tisch für Bücher",
            "EPUB, PDF, MOBI, AZW3 & TXT im warmen Lampenlicht geordnet.",
        ),
        "reader_remote": (
            "OLED-REMOTE · 4 PAPIERSTILE",
            "iPad hinstellen, per iPhone blättern",
            "Dunkelkammer-Fernbedienung für iPad, Mac & E-Reader.",
        ),
        "free_library": (
            "ALLE FORMATE · CALIBRE & OPDS",
            "Jedes Buchformat sofort lesen",
            "EPUB, PDF, MOBI, AZW3, Calibre, WebDAV & Weltklassiker.",
        ),
        "ai_listening": (
            "KI-VORLESEN · SYNCHRONE TEXTZEILEN",
            "Bücher hören wie ein Musikplayer",
            "Satzgenaues Mitlesen mit Azure, ElevenLabs, OpenAI & 7 weiteren.",
        ),
        "wall_journal": (
            "LESEKALENDER · OBSIDIAN & NOTION",
            "Jeder Lesetag an der Wand",
            "Wandkalender, Zitat-Postkarten & Export zu Obsidian oder Notion.",
        ),
        "all_ways_turn": (
            "ALLE BLÄTTERARTEN · VORLESEN",
            "Blättern, wie es dir passt",
            "Lautstärketasten, Bluetooth-Clicker, Auto-Blättern & Stimme.",
        ),
    },
    "fr-FR": {
        "watch_hero": (
            "TÉLÉCOMMANDE APPLE WATCH",
            "Tournez les pages au poignet",
            "Un tour de couronne ou un toucher fait défiler l’iPhone ou l’iPad.",
        ),
        "study_desk": (
            "BUREAU PEINT 3.0",
            "Un bureau peint pour vos livres",
            "EPUB, PDF, MOBI, AZW3 et TXT sous la lumière douce d’une lampe.",
        ),
        "reader_remote": (
            "TÉLÉCOMMANDE OLED · 4 PAPIERS",
            "Posez l’iPad, touchez l’iPhone",
            "Télécommande noire anti-éblouissement pour iPad, Mac & liseuses.",
        ),
        "free_library": (
            "TOUS FORMATS · CALIBRE & OPDS",
            "Tous vos livres, prêts à lire",
            "EPUB, PDF, MOBI, AZW3, Calibre, WebDAV et grands classiques.",
        ),
        "ai_listening": (
            "LECTURE VOCALE IA · PAROLES LIVE",
            "Écoutez vos livres comme en musique",
            "Surlignage phrase par phrase avec Azure, ElevenLabs, OpenAI & 7 autres.",
        ),
        "wall_journal": (
            "CALENDRIER · OBSIDIAN & NOTION",
            "Chaque jour de lecture au mur",
            "Calendrier peint, cartes citation & synchro Obsidian ou Notion.",
        ),
        "all_ways_turn": (
            "MAINS LIBRES · LECTURE VOCALE",
            "Toutes les façons de tourner",
            "Boutons volume, télécommande Bluetooth, défilement auto et voix.",
        ),
    },
    "es-ES": {
        "watch_hero": (
            "CONTROL CON APPLE WATCH",
            "Pasa páginas desde tu muñeca",
            "Gira la corona o toca el reloj para avanzar en iPhone y iPad.",
        ),
        "study_desk": (
            "ESTUDIO PINTADO 3.0",
            "Un estudio pintado para leer",
            "EPUB, PDF, MOBI, AZW3 y TXT en un escritorio cálido.",
        ),
        "reader_remote": (
            "MANDO OLED · 4 PAPELES",
            "Apoya el iPad, toca el iPhone",
            "Mando a ciegas OLED para iPad, Mac y lectores de tinta electrónica.",
        ),
        "free_library": (
            "TODOS LOS FORMATOS · CALIBRE",
            "Todos tus formatos, listos para leer",
            "EPUB, PDF, MOBI, AZW3, Calibre, WebDAV y grandes clásicos.",
        ),
        "ai_listening": (
            "AUDIOLIBRO IA · LETRA EN VIVO",
            "Escucha libros como en tu reproductor",
            "Frase sincronizada al instante con Azure, ElevenLabs, OpenAI y 7 más.",
        ),
        "wall_journal": (
            "CALENDARIO · OBSIDIAN Y NOTION",
            "Cada día de lectura en la pared",
            "Calendario pintado, postales de citas y sincronización con Obsidian.",
        ),
        "all_ways_turn": (
            "MANOS LIBRES · VOZ Y AUTO",
            "Pasa página a tu manera",
            "Botones de volumen, mando Bluetooth, giro automático y lectura por voz.",
        ),
    },
}

STORE_COPY_MAC = {
    "zh-Hans": {
        "watch_hero": (
            "APPLE WATCH 隔空翻页",
            "抬腕轻转，隔空翻 Mac",
            "转动表冠、双指互点或轻点手表，Mac 跨屏即刻翻页",
        ),
        "reader_remote": (
            "IPHONE 遥控 MAC · 四套纸感",
            "手机轻点，Mac 即刻翻页",
            "电脑远距舒适阅读，四套护眼纸感昼夜皆宜",
        ),
    },
    "en-US": {
        "watch_hero": (
            "APPLE WATCH HANDS-FREE",
            "Turn Mac Pages from Your Wrist",
            "Rotate the Crown, double-tap, or tap your Watch to flip pages on Mac.",
        ),
        "reader_remote": (
            "IPHONE REMOTE · 4 PAPER THEMES",
            "Lean Back on Mac, Tap Your iPhone",
            "Four calibrated paper themes with wireless iPhone remote control.",
        ),
    },
    "de-DE": {
        "watch_hero": (
            "APPLE WATCH STEUERUNG",
            "Mac-Seiten am Handgelenk blättern",
            "Digital Crown drehen, doppeltippen oder tippen – dein Mac blättert um.",
        ),
        "reader_remote": (
            "IPHONE-REMOTE · 4 PAPIERSTILE",
            "Am Mac zurücklehnen, per iPhone blättern",
            "Vier augenschonende Papierstile und kabellose iPhone-Fernbedienung.",
        ),
    },
    "fr-FR": {
        "watch_hero": (
            "TÉLÉCOMMANDE APPLE WATCH",
            "Tournez les pages Mac au poignet",
            "Tournez la couronne ou touchez la montre pour faire défiler votre Mac.",
        ),
        "reader_remote": (
            "TÉLÉCOMMANDE · 4 PAPIERS",
            "Installez-vous devant le Mac, touchez l’iPhone",
            "Quatre papiers calibrés jour et nuit et contrôle sans fil sur iPhone.",
        ),
    },
    "es-ES": {
        "watch_hero": (
            "CONTROL CON APPLE WATCH",
            "Pasa páginas en Mac desde tu muñeca",
            "Gira la corona o toca el reloj para avanzar en tu Mac sin moverte.",
        ),
        "reader_remote": (
            "MANDO IPHONE · 4 PAPELES",
            "Relájate frente al Mac, toca el iPhone",
            "Cuatro estilos de papel calibrados y mando inalámbrico desde iPhone.",
        ),
    },
}


def copy_for(locale: str, scene: str, device: str) -> tuple[str, str, str]:
    if DEVICES[device]["family"] == "mac":
        mac_override = STORE_COPY_MAC.get(locale, {}).get(scene)
        if mac_override:
            return mac_override
    return STORE_COPY[locale][scene]

# Distinct bespoke ChatGPT oil-painted backdrops per slide (zero adjacent repeats!)
BACKDROP_PORTRAIT = {
    "watch_hero": ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 52%"),
    "study_desk": ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"),
    "reader_remote": ("chatgpt", "event_details_9x16.png", "warm", "center 48%"),
    "free_library": ("chatgpt", "bg_garden_library_9x16.png", "garden", "center 56%"),
    "local_import": ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"),
    "wall_journal": ("chatgpt", "bg_wall_journal_9x16.png", "warm", "center 52%"),
    "all_ways_turn": ("chatgpt", "event_details_9x16.png", "warm", "center 58%"),
    "ai_listening": ("chatgpt", "bg_bedside_watch_9x16.png", "warm", "center 48%"),
    "stats_desk": ("chatgpt", "event_details_9x16.png", "warm", "center 50%"),
    "quote_postcard": ("chatgpt", "bg_study_desk_9x16.png", "warm", "center 54%"),
    "watch_setup": ("chatgpt", "event_details_9x16.png", "warm", "center 50%"),
}

BACKDROP_DESKTOP = {
    "watch_hero": ("chatgpt", "bg_mac_study_16x9.png", "warm", "center 50%"),
    "study_desk": ("chatgpt", "bg_mac_study_16x9.png", "warm", "center 52%"),
    "reader_remote": ("chatgpt", "bg_mac_study_16x9.png", "warm", "center 48%"),
    "free_library": ("art", "LibraryGarden.png", "garden", "center 46%"),
    "local_import": ("chatgpt", "bg_mac_study_16x9.png", "warm", "center 52%"),
    "wall_journal": ("chatgpt", "bg_mac_study_16x9.png", "warm", "center 50%"),
    "all_ways_turn": ("chatgpt", "bg_mac_study_16x9.png", "warm", "center 50%"),
    "ai_listening": ("chatgpt", "bg_mac_study_16x9.png", "warm", "center 48%"),
    "stats_desk": ("chatgpt", "bg_mac_study_16x9.png", "warm", "center 50%"),
}

# Public-domain books per locale
BOOKS = {
    "zh-Hans": [
        ("荷塘月色", "朱自清", "prompt_2_0.jpg", 42),
        ("瓦尔登湖", "梭罗", "prompt_0_0.jpg", 68),
        ("月亮与六便士", "毛姆", "prompt_3_0.jpg", 24),
        ("人间词话", "王国维", None, 12),
        ("呐喊", "鲁迅", None, 3),
        ("浮生六记", "沈复", None, 0),
        ("小王子", "圣埃克苏佩里", "prompt_1_0.jpg", 0),
        ("红楼梦", "曹雪芹", None, 0),
    ],
    "en-US": [
        ("Walden", "Henry David Thoreau", "prompt_0_0.jpg", 42),
        ("A Room with a View", "E. M. Forster", "prompt_3_0.jpg", 68),
        ("The Moon and Sixpence", "W. Somerset Maugham", "prompt_2_0.jpg", 24),
        ("Pride and Prejudice", "Jane Austen", None, 12),
        ("Moby-Dick", "Herman Melville", None, 3),
        ("Jane Eyre", "Charlotte Brontë", None, 0),
        ("The Great Gatsby", "F. Scott Fitzgerald", "prompt_1_0.jpg", 0),
        ("Little Women", "Louisa May Alcott", None, 0),
    ],
    "es-ES": [
        ("Don Quijote", "Miguel de Cervantes", "prompt_3_0.jpg", 42),
        ("Niebla", "Miguel de Unamuno", "prompt_0_0.jpg", 68),
        ("Rimas", "G. A. Bécquer", "prompt_2_0.jpg", 24),
        ("La Regenta", "Leopoldo Alas", None, 12),
        ("Fortunata y Jacinta", "Benito Pérez Galdós", None, 3),
        ("Platero y yo", "Juan Ramón Jiménez", None, 0),
        ("Romancero gitano", "Federico García Lorca", "prompt_1_0.jpg", 0),
        ("La Celestina", "Fernando de Rojas", None, 0),
    ],
    "fr-FR": [
        ("Du côté de chez Swann", "Marcel Proust", "prompt_1_0.jpg", 42),
        ("Vingt mille lieues", "Jules Verne", "prompt_0_0.jpg", 68),
        ("Les Fleurs du mal", "Charles Baudelaire", "prompt_2_0.jpg", 24),
        ("Madame Bovary", "Gustave Flaubert", None, 12),
        ("Les Misérables", "Victor Hugo", None, 3),
        ("Germinal", "Émile Zola", None, 0),
        ("Bel-Ami", "Guy de Maupassant", "prompt_3_0.jpg", 0),
        ("Candide", "Voltaire", None, 0),
    ],
    "de-DE": [
        ("Die Verwandlung", "Franz Kafka", "prompt_2_0.jpg", 42),
        ("Effi Briest", "Theodor Fontane", "prompt_0_0.jpg", 68),
        ("Buddenbrooks", "Thomas Mann", "prompt_1_0.jpg", 24),
        ("Faust", "J. W. von Goethe", None, 12),
        ("Der Prozess", "Franz Kafka", None, 3),
        ("Siddhartha", "Hermann Hesse", None, 0),
        ("Briefe an einen jungen Dichter", "Rainer Maria Rilke", "prompt_3_0.jpg", 0),
        ("Grimms Märchen", "Brüder Grimm", None, 0),
    ],
}

READER = {
    "zh-Hans": (
        "荷塘月色",
        "第一章 · 月下漫步",
        "这几天心里颇不宁静。今晚在院子里坐着乘凉，忽然想起日日走过的荷塘，在这满月的光里，总该另有一番样子吧。月亮渐渐地升高了，墙外马路上孩子们的欢笑，已经听不见了；妻在屋里拍着闰儿，迷迷糊糊地哼着眠歌。我悄悄地披了大衫，带上门出去。",
        "沿着荷塘，是一条曲折的小煤屑路。这是一条幽僻的路；白天也少人走，夜晚更加寂寞。荷塘四面，长着许多树，蓊蓊郁郁的。路的一旁，是些杨柳，和一些不知道名字的树。今晚却很好，虽然月光也还是淡淡的。",
        "曲曲折折的荷塘上面，弥望的是田田的叶子。叶子出水很高，像亭亭的舞女的裙。层层的叶子中间，零星地点缀着些白花，有袅娜地开着的，有羞涩地打着朵儿的；正如一粒粒的明珠，又如碧天里的星星。",
    ),
    "en-US": (
        "Walden",
        "Chapter II · Where I Lived",
        "I went to the woods because I wished to live deliberately, to front only the essential facts of life, and see if I could not learn what it had to teach, and not, when I came to die, discover that I had not lived.",
        "I did not wish to live what was not life, living is so dear; nor did I wish to practise resignation, unless it was quite necessary. I wanted to live deep and suck out all the marrow of life, to live so sturdily and Spartan-like as to put to rout all that was not life.",
        "Still we live meanly, like ants; though the fable tells us that we were long ago changed into men. Simplicity, simplicity, simplicity! Let your affairs be as two or three, and not a hundred or a thousand.",
    ),
    "es-ES": (
        "Don Quijote",
        "Capítulo I · El ingenioso hidalgo",
        "En un lugar de la Mancha, de cuyo nombre no quiero acordarme, no ha mucho tiempo que vivía un hidalgo de los de lanza en astillero, adarga antigua, rocín flaco y galgo corredor.",
        "Una olla de algo más vaca que carnero, salpicón las más noches, duelos y quebrantos los sábados, lentejas los viernes, algún palomino de añadidura los domingos, consumían las tres partes de su hacienda.",
        "Es, pues, de saber que este sobredicho hidalgo, los ratos que estaba ocioso —que eran los más del año—, se daba a leer libros de caballerías con tanta afición y gusto, que olvidó casi de todo punto el ejercicio de la caza.",
    ),
    "fr-FR": (
        "Du côté de chez Swann",
        "Première partie · Combray",
        "Longtemps, je me suis couché de bonne heure. Parfois, à peine ma bougie éteinte, mes yeux se fermaient si vite que je n’avais pas le temps de me dire : « Je m’endors. »",
        "Et, une demi-heure après, la pensée qu’il était temps de chercher le sommeil m’éveillait ; je voulais poser le volume que je croyais avoir encore dans les mains et souffler ma lumière.",
        "Je n’avais pas cessé en dormant de faire des réflexions sur ce que je venais de lire, mais ces réflexions avaient pris un tour un peu particulier ; il me semblait que j’étais moi-même ce dont parlait l’ouvrage.",
    ),
    "de-DE": (
        "Die Verwandlung",
        "Kapitel I · Ein ruhiger Morgen",
        "Als Gregor Samsa eines Morgens aus unruhigen Träumen erwachte, fand er sich in seinem Bett zu einem ungeheueren Ungeziefer verwandelt.",
        "Er lag auf seinem panzerartig harten Rücken und sah, wenn er den Kopf ein wenig hob, seinen gewölbten, braunen, von bogenförmigen Versteifungen geteilten Bauch, auf dessen Höhe sich die Bettdecke kaum noch erhalten konnte.",
        "Sein Blick richtete sich dann zum Fenster, und das trübe Wetter — man hörte Regentropfen auf das Fensterblech aufschlagen — machte ihn ganz melancholisch.",
    ),
}

QUOTES = {
    "zh-Hans": ("什么都可以想，什么都可以不想，便觉是个自由的人。", "睡前读到这句，忽然松了一口气。", "《荷塘月色》 · 朱自清"),
    "en-US": ("I wanted to live deep and suck out all the marrow of life.", "Read this before bed and finally let go of the day.", "Walden · H. D. Thoreau"),
    "es-ES": ("Cada uno es artífice de su ventura.", "Lo leí antes de dormir y respiré tranquilo.", "Don Quijote · Cervantes"),
    "fr-FR": ("La vraie vie, la vie enfin découverte et éclaircie, c’est la littérature.", "Lu avant de dormir, j’ai enfin soufflé.", "Marcel Proust · Aujourd’hui"),
    "de-DE": ("Ein Buch muss die Axt sein für das gefrorene Meer in uns.", "Vor dem Schlafen gelesen, und endlich durchgeatmet.", "Franz Kafka · Heute"),
}

LIB_BOOKS = {
    "en-US": [
        ("Pride and Prejudice", "Jane Austen"),
        ("Moby-Dick", "Herman Melville"),
        ("Frankenstein", "Mary Shelley"),
        ("The Odyssey", "Homer"),
        ("Jane Eyre", "Charlotte Brontë"),
        ("Walden", "H. D. Thoreau"),
    ],
    "es-ES": [
        ("Don Quijote", "Cervantes"),
        ("La Regenta", "Leopoldo Alas"),
        ("Platero y yo", "J. R. Jiménez"),
        ("Niebla", "Unamuno"),
        ("Rimas", "Bécquer"),
        ("La Celestina", "F. de Rojas"),
    ],
    "fr-FR": [
        ("Les Misérables", "Victor Hugo"),
        ("Madame Bovary", "Gustave Flaubert"),
        ("Germinal", "Émile Zola"),
        ("Candide", "Voltaire"),
        ("Bel-Ami", "Maupassant"),
        ("Notre-Dame de Paris", "Victor Hugo"),
    ],
    "de-DE": [
        ("Faust", "J. W. von Goethe"),
        ("Die Verwandlung", "Franz Kafka"),
        ("Effi Briest", "Theodor Fontane"),
        ("Grimms Märchen", "Brüder Grimm"),
        ("Der Prozess", "Franz Kafka"),
        ("Buddenbrooks", "Thomas Mann"),
    ],
}

LIB_FIRST_CAT = {
    "en-US": "public_library_cat_popular",
    "es-ES": "public_library_cat_spanish",
    "fr-FR": "public_library_cat_french",
    "de-DE": "public_library_cat_german",
}

MONTH = {
    "zh-Hans": ("十二月", "2026"),
    "en-US": ("December", "2026"),
    "es-ES": ("Diciembre", "2026"),
    "fr-FR": ("Décembre", "2026"),
    "de-DE": ("Dezember", "2026"),
}
HOURS_AXIS = {"zh-Hans": ["0时", "6时", "12时", "18时"]}
REMOTE_DEVICE = {
    "zh-Hans": "iPad Air · 读到 73%",
    "en-US": "iPad Air · 73% read",
    "es-ES": "iPad Air · 73% leído",
    "fr-FR": "iPad Air · 73 % lu",
    "de-DE": "iPad Air · 73 % gelesen",
}
STATS_BIG = {
    "zh-Hans": ("1", "小时", "6", "分"),
    "en-US": ("1", "h", "6", "m"),
    "es-ES": ("1", "h", "6", "min"),
    "fr-FR": ("1", "h", "6", "min"),
    "de-DE": ("1", "Std.", "6", "Min."),
}
MINUTES_FMT = {"zh-Hans": "{} 分钟", "en-US": "{} min", "es-ES": "{} min", "fr-FR": "{} min", "de-DE": "{} Min."}
TODAY_MIN = {"zh-Hans": "66 分钟", "en-US": "66 min", "es-ES": "66 min", "fr-FR": "66 min", "de-DE": "66 Min."}
DEVICE_ROW = {
    "zh-Hans": ["手表", "iPhone", "音量键", "翻页器"],
    "en-US": ["Watch", "iPhone", "Volume", "Clicker"],
    "es-ES": ["Reloj", "iPhone", "Volumen", "Mando"],
    "fr-FR": ["Montre", "iPhone", "Volume", "Télécom."],
    "de-DE": ["Uhr", "iPhone", "Lautstärke", "Clicker"],
}

WATCH_UI = {
    "zh-Hans": {"prev": "上一页", "next": "下一页", "crown": "旋转表冠翻页", "link_phone": "iPhone · 73%", "link_pad": "iPad · 73%", "link_mac": "Mac · 73%"},
    "en-US": {"prev": "Previous", "next": "Next", "crown": "Crown to turn", "link_phone": "iPhone · 73%", "link_pad": "iPad · 73%", "link_mac": "Mac · 73%"},
    "de-DE": {"prev": "Zurück", "next": "Weiter", "crown": "Krone drehen", "link_phone": "iPhone · 73 %", "link_pad": "iPad · 73 %", "link_mac": "Mac · 73 %"},
    "fr-FR": {"prev": "Précédent", "next": "Suivant", "crown": "Tourner couronne", "link_phone": "iPhone · 73 %", "link_pad": "iPad · 73 %", "link_mac": "Mac · 73 %"},
    "es-ES": {"prev": "Anterior", "next": "Siguiente", "crown": "Gira la corona", "link_phone": "iPhone · 73%", "link_pad": "iPad · 73%", "link_mac": "Mac · 73%"},
}

READER_PILL = {
    "zh-Hans": {
        "watch": "Apple Watch 已连上 · 防误触常亮",
        "relay": "无线遥控已连接 · 随时隔空翻页",
        "left": "本章约剩 9 分钟",
    },
    "en-US": {
        "watch": "Apple Watch · Hands-Free Awake",
        "relay": "Wireless Remote · Ready to Turn",
        "left": "9 min left in chapter",
    },
    "de-DE": {
        "watch": "Apple Watch verbunden · Freihand-Modus",
        "relay": "Fernbedienung aktiv · Sofort blättern",
        "left": "Noch 9 Min. im Kapitel",
    },
    "fr-FR": {
        "watch": "Apple Watch connectée · Mains libres",
        "relay": "Télécommande active · Prêt à tourner",
        "left": "9 min restantes",
    },
    "es-ES": {
        "watch": "Apple Watch conectado · Manos libres",
        "relay": "Mando inalámbrico · Listo para girar",
        "left": "Quedan 9 min",
    },
}

PAPER_THEMES = {
    "zh-Hans": ["晨纸", "羊皮", "墨水", "深夜"],
    "en-US": ["Paper", "Sepia", "E-Ink", "Night"],
    "de-DE": ["Papier", "Sepia", "E-Ink", "Nacht"],
    "fr-FR": ["Papier", "Sépia", "Encre E", "Nuit"],
    "es-ES": ["Papel", "Sepia", "Tinta E", "Noche"],
}

WEBDAV_TITLE = {
    "zh-Hans": "WebDAV 云盘",
    "en-US": "WebDAV Cloud",
    "de-DE": "WebDAV-Cloud",
    "fr-FR": "Cloud WebDAV",
    "es-ES": "Nube WebDAV",
}

ALL_WAYS_ITEMS = {
    "zh-Hans": [
        ("蓝牙翻页器与音量键", "握在被窝里盲按一下，立刻翻过一页"),
        ("自动翻页 · 睡前定时", "匹配阅读速度（12 秒/页），入睡自动停"),
        ("自然语音朗读 (TTS)", "闭上眼睛听书，章节进度自动跟走"),
    ],
    "en-US": [
        ("Bluetooth Clicker & Volume Keys", "Single-press page turns with any ring, clicker or volume button"),
        ("Auto-Turn & Bedtime Timer", "Matches your reading pace (12s/page) and pauses on timer"),
        ("Natural Voice Read-Aloud (TTS)", "Rest your eyes and listen while page progress stays in sync"),
    ],
    "de-DE": [
        ("Bluetooth-Clicker & Lautstärke", "Bequem per Ring, Clicker oder Lautstärketaste weiterblättern"),
        ("Auto-Blättern & Schlaftimer", "Passt sich deinem Lesetempo an und stoppt automatisch"),
        ("Natürliches Vorlesen (TTS)", "Augen entspannen und zuhören – der Fortschritt läuft mit"),
    ],
    "fr-FR": [
        ("Télécommande Bluetooth & Volume", "Tournez d’une pression via bague Bluetooth ou boutons volume"),
        ("Défilement auto & Minuteur", "Suit votre vitesse de lecture et s’arrête au coucher"),
        ("Lecture vocale naturelle (TTS)", "Fermez les yeux et écoutez tout en gardant la progression"),
    ],
    "es-ES": [
        ("Mando Bluetooth y Volumen", "Avanza con un clic usando anillos Bluetooth o teclas de volumen"),
        ("Giro automático y Temporizador", "Sigue tu ritmo de lectura y se detiene al dormir"),
        ("Lectura en voz alta (TTS)", "Descansa la vista y escucha sin perder tu página actual"),
    ],
}

POSTCARD_SHARE = {
    "zh-Hans": "分享书摘明信片",
    "en-US": "Share Quote Postcard",
    "de-DE": "Zitat-Postkarte teilen",
    "fr-FR": "Partager la carte citation",
    "es-ES": "Compartir postal de cita",
}


def esc(s):
    return html.escape(str(s), quote=True)


_STRINGS = {}


def S(locale, key, *args):
    if locale not in _STRINGS:
        raw = subprocess.run(
            [
                "plutil",
                "-convert",
                "json",
                "-o",
                "-",
                "--",
                str(REPO / "Sources/Resources" / f"{LPROJ[locale]}.lproj" / "Localizable.strings"),
            ],
            capture_output=True,
            text=True,
            check=True,
        ).stdout
        _STRINGS[locale] = json.loads(raw)
    v = _STRINGS[locale].get(key, key)
    if args:
        v = v.replace("%@", "{}").replace("%d", "{}")
        v = v.format(*args)
    return v


_URI = {}


def uri(path: Path) -> str:
    path = Path(path)
    if path not in _URI:
        mime = "image/png" if path.suffix.lower() == ".png" else ("font/ttf" if path.suffix == ".ttf" else "image/jpeg")
        if mime.startswith("image") and path.stat().st_size > 1_800_000:
            im = Image.open(path).convert("RGB")
            buf = io.BytesIO()
            im.save(buf, format="JPEG", quality=92)
            data, mime = buf.getvalue(), "image/jpeg"
        else:
            data = path.read_bytes()
        _URI[path] = f"data:{mime};base64," + base64.b64encode(data).decode()
    return _URI[path]


def art(name: str) -> str:
    return uri(ART / name)


def backdrop_uri(source: str, filename: str) -> str:
    if source == "chatgpt":
        cand = BG_DIR / filename
        if cand.exists():
            return uri(cand)
    cand_art = ART / filename
    if cand_art.exists():
        return uri(cand_art)
    return uri(ART / "DeskStand.png")


# ---------------------------------------------------------------------------
# Vector Icons
# ---------------------------------------------------------------------------
def svg(path_d, w=1.9, fill="none"):
    return (
        f'<svg viewBox="0 0 24 24" fill="{fill}" stroke="currentColor" stroke-width="{w}" '
        f'stroke-linecap="round" stroke-linejoin="round">{path_d}</svg>'
    )


I_GEAR = svg('<circle cx="12" cy="12" r="3.2"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>', 1.7)
I_PLUS = svg('<path d="M12 5v14M5 12h14"/>', 2.2)
I_SEARCH = svg('<circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/>', 2)
I_MORE = svg('<circle cx="5" cy="12" r="1.6"/><circle cx="12" cy="12" r="1.6"/><circle cx="19" cy="12" r="1.6"/>', 0, "currentColor")
I_Q = svg('<path d="M9.1 9a3 3 0 0 1 5.8 1c0 2-3 3-3 3"/><path d="M12 17h.01"/>', 2.1)
I_X = svg('<path d="M6 6l12 12M18 6L6 18"/>', 2.2)
I_MOON = svg('<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/>', 1.9)
I_HIST = svg('<path d="M3 12a9 9 0 1 0 3-6.7L3 8"/><path d="M3 3v5h5"/><path d="M12 7v5l3 2"/>', 1.9)
I_CHEV_L = svg('<path d="M15 6l-6 6 6 6"/>', 2.4)
I_CHEV_R = svg('<path d="M9 6l6 6-6 6"/>', 2.4)
I_CHEV_D = svg('<path d="M6 9l6 6 6-6"/>', 2.2)
I_INFO = svg('<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5h.01"/>', 1.8)
I_FOLDER = svg('<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>', 0, "currentColor")
I_GLOBE = svg('<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/>', 1.7)
I_LAPTOP = svg('<rect x="4" y="5" width="16" height="11" rx="1.5"/><path d="M2 19h20"/>', 1.7)
I_CLOUD = svg('<path d="M18 10h-1.3A6 6 0 1 0 6 15h12a4 4 0 0 0 0-8z"/>', 1.8)
I_SHARE = svg('<path d="M12 3v12M7 8l5-5 5 5"/><path d="M5 13v6a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-6"/>', 1.8)
I_WATCH = svg('<rect x="6" y="6" width="12" height="12" rx="3.5"/><path d="M9 6V3h6v3M9 18v3h6v-3"/>', 1.9)
I_PHONE = svg('<rect x="7" y="2.5" width="10" height="19" rx="2.6"/><path d="M11 18.5h2"/>', 1.9)
I_SPEAKER = svg('<path d="M4 9v6h4l5 4V5L8 9z"/><path d="M16.5 8.5a5 5 0 0 1 0 7M19 6a8.5 8.5 0 0 1 0 12"/>', 1.9)
I_KEYB = svg('<rect x="2.5" y="6" width="19" height="12" rx="2"/><path d="M6 10h.01M10 10h.01M14 10h.01M18 10h.01M7 14h10"/>', 1.9)
I_IPAD = svg('<rect x="5" y="2.5" width="14" height="19" rx="2.2"/><path d="M11 18.5h2"/>', 1.8)
I_CLOCK = svg('<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3.2 2"/>', 1.9)
I_WAVE = svg('<path d="M4 10v4M8 7v10M12 4v16M16 8v8M20 10v4"/>', 2.0)

I_TAB_DESK = (
    '<svg viewBox="0 0 28 24" fill="currentColor"><rect x="2" y="3" width="4.4" height="18" rx="1.2"/>'
    '<rect x="7.6" y="6" width="4.4" height="15" rx="1.2"/><rect x="13.2" y="2" width="4.4" height="19" rx="1.2"/>'
    '<rect x="18.8" y="7" width="4.4" height="14" rx="1.2" transform="rotate(-14 21 14)"/></svg>'
)
I_TAB_LIB = (
    '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M5 3.5A2.5 2.5 0 0 1 7.5 1h11a.5.5 0 0 1 .5.5V18H7.5a1.5 1.5 0 0 0 0 3H19v1.5a.5.5 0 0 1-.5.5h-11A2.5 2.5 0 0 1 5 20.5z"/>'
    '<rect x="9" y="5" width="7" height="1.6" rx=".8" fill="#fff"/><rect x="9" y="8.5" width="7" height="1.6" rx=".8" fill="#fff"/></svg>'
)
I_TAB_TURN = (
    '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M6 2h9l4 4v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2z"/>'
    '<rect x="7" y="7" width="8" height="1.5" rx=".75" fill="#fff"/><rect x="7" y="10.5" width="9" height="1.5" rx=".75" fill="#fff"/>'
    '<rect x="7" y="14" width="9" height="1.5" rx=".75" fill="#fff"/><path d="M15 2v4h4" fill="#fff" opacity=".55"/></svg>'
)
I_TAB_JOUR = (
    '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M10 2l1.6 5.4L17 9l-5.4 1.6L10 16l-1.6-5.4L3 9l5.4-1.6z"/>'
    '<path d="M18 13l.9 2.6 2.6.9-2.6.9L18 20l-.9-2.6-2.6-.9 2.6-.9z"/></svg>'
)


# ---------------------------------------------------------------------------
# Book covers
# ---------------------------------------------------------------------------
COVER_PALETTES = [
    ("#22344F", "#E9DFC8"),
    ("#7A2A24", "#F6E8D8"),
    ("#EDE6D6", "#2B2620"),
    ("#2F4A3E", "#EDE6D2"),
    ("#3B2E4F", "#EDE4F2"),
    ("#5C4325", "#F3E7CF"),
    ("#1F3B4D", "#E3EEF2"),
    ("#8A5A2B", "#FBEFDC"),
]


def cover_html(title, author, painted, idx, locale, cls="cv"):
    vertical = locale == "zh-Hans" and not painted and idx % 3 == 0
    if painted:
        return (
            f'<div class="{cls} painted" style="background-image:url({uri(OLD_ART / "covers" / painted)})">'
            f'<div class="cv-ink"><div class="cv-t">{esc(title)}</div><div class="cv-a">{esc(author)}</div></div>'
            f'<i class="crease"></i></div>'
        )
    bg, ink = COVER_PALETTES[idx % len(COVER_PALETTES)]
    if vertical:
        return (
            f'<div class="{cls} plain" style="background:{bg};color:{ink}"><div class="cv-vert">{esc(title)}</div>'
            f'<div class="cv-a bottom">{esc(author)} 著</div><i class="crease"></i></div>'
        )
    deco = '<div class="cv-deco"></div>' if idx % 2 == 1 else ""
    return (
        f'<div class="{cls} plain" style="background:{bg};color:{ink}"><div class="cv-frame">'
        f'<div class="cv-t">{esc(title)}</div><div class="cv-a">{esc(author)}</div></div>{deco}<i class="crease"></i></div>'
    )


# ---------------------------------------------------------------------------
# Screen building blocks
# ---------------------------------------------------------------------------
def status_bar(light=True, ipad=False, mac=False):
    if mac:
        return ""
    cls = "sb light" if light else "sb dark"
    if ipad:
        return (
            f'<div class="{cls} pad"><span>9:41</span><span class="sb-mid">Wed Dec 16</span>'
            '<span class="sb-r"><i class="wifi"></i><i class="bat"><b></b></i></span></div>'
        )
    return (
        f'<div class="{cls}"><span class="sb-t">9:41</span><span class="sb-r">'
        '<i class="bars"><b></b><b></b><b></b><b></b></i><i class="wifi"></i><i class="bat"><b></b></i></span></div>'
    )


def painting(name, W, H, pos_y=0.5, zoom=1.0, overlays="", fade=True, pos_x=0.5, side_override=None, bg_fill="#8F5122", fade_h=36):
    """Square painting covering (or centered inside) a W x H hero box."""
    side = (side_override if side_override else max(W, H)) * zoom
    left = (W - side) * pos_x
    top = (H - side) * pos_y
    f = f'<div class="fade" style="height:{fade_h}%"></div>' if fade else ""
    return (
        f'<div class="hero" style="height:{H}px;background:{bg_fill}">'
        f'<div class="sq" style="width:{side}px;height:{side}px;left:{left}px;top:{top}px;'
        f'background-image:url({art(name)})">{overlays}</div>{f}</div>'
    )


def tabbar(locale, active, ipad=False, mac=False):
    items = [("desk", I_TAB_DESK, S(locale, "desk_tab"))]
    if locale != "zh-Hans":
        items.append(("lib", I_TAB_LIB, S(locale, "public_library_tab")))
    items.append(("turn", I_TAB_TURN, S(locale, "remote_tab")))
    items.append(("jour", I_TAB_JOUR, S(locale, "journal_tab")))
    if ipad or mac:
        top_px = 14 if mac else 40
        inner = "".join(f'<span class="ptab {"on" if k == active else ""}">{esc(t)}</span>' for k, _, t in items)
        return f'<div class="padtabs" style="top:{top_px}px"><span class="ptab side">▢</span>{inner}</div>'
    inner = "".join(f'<div class="tab {"on" if k == active else ""}">{ic}<span>{esc(t)}</span></div>' for k, ic, t in items)
    return f'<div class="tabbar n{len(items)}">{inner}</div>'


def topbar(title, right_html, ipad=False, mac=False):
    cls = "topbar mac-tb" if mac else ("topbar pad" if ipad else "topbar")
    return f'<div class="{cls}"><div class="tb-title">{esc(title)}</div><div class="tb-r">{right_html}</div></div>'


def glass(icon):
    return f'<span class="glass">{icon}</span>'


def shelf_rows(locale, W, cols, rows=2, start=1):
    books = BOOKS[locale]
    gap = 14 if cols <= 4 else 22
    side_pad = 22 if cols <= 4 else 34
    cw = (W - 2 * side_pad - gap * (cols - 1)) / cols
    ch = cw * 1.38
    out = []
    i = start
    for _ in range(rows):
        cells = []
        for _ in range(cols):
            b = books[i % len(books)]
            prog = b[3]
            meta = (
                S(locale, "desk_progress_format", f"{prog}%")
                if prog
                else ("未读" if locale == "zh-Hans" else S(locale, "library_filter_unread"))
            )
            cells.append(
                f'<div class="cell" style="width:{cw}px">{cover_html(b[0], b[1], b[2], i, locale)}'
                f'<div class="cell-t">{esc(b[0])}</div><div class="cell-m">{esc(meta)}</div></div>'
            )
            i += 1
        out.append(
            f'<div class="shelf" style="padding:0 {side_pad}px;gap:{gap}px;--ch:{ch}px">{"".join(cells)}'
            f'<div class="board" style="top:{ch + 6}px;left:{side_pad - 10}px;right:{side_pad - 10}px"></div></div>'
        )
    return "".join(out)


def screen_desk(locale, W, H, ipad=False, mac=False):
    hero = BOOKS[locale][0]
    stand = (
        f'<div class="stand-book" style="left:39.8%;top:37.8%;width:20.4%;">'
        f'{cover_html(hero[0], hero[1], hero[2], 0, locale, "cv stand")}</div>'
    )
    right = f'<span class="pill">◔ {esc(MINUTES_FMT[locale].format(18))}</span>{glass(I_PLUS)}{glass(I_GEAR)}'

    if mac:
        return f"""
        <div class="mac-split">
          <div class="mac-left">
            {painting("DeskStand.png", 490, H, pos_y=0.45, zoom=1.0, overlays=stand, fade=False)}
            <div class="topbar mac-tb"><div class="tb-title">{esc(S(locale, "desk_title"))}</div></div>
          </div>
          <div class="mac-right">
            {tabbar(locale, "desk", False, True)}
            <div class="mac-col" style="top:64px">
              <div class="card" style="padding:16px 20px;display:flex;align-items:center;justify-content:space-between;gap:12px">
                <div>
                  <div class="now-t" style="max-width:340px;font-size:22px">{esc(hero[0])}</div>
                  <div class="now-m" style="max-width:340px">{esc(hero[1])} · {esc(S(locale, "desk_progress_format", "42%"))}</div>
                </div>
                <div class="now-btns"><span class="btn-black">{esc(S(locale, "desk_open_continue_button"))}</span></div>
              </div>
              <div class="sec-inline" style="margin-top:18px;margin-bottom:12px">
                <span class="sec-t serif">{esc(S(locale, "desk_bookshelf_section"))}</span>
                <span class="badge">8</span>
                <span class="sec-r"><i>{I_SEARCH}</i><i>{I_MORE}</i></span>
              </div>
              <div style="margin:0 -22px">{shelf_rows(locale, 586, 4, 2)}</div>
            </div>
          </div>
        </div>"""

    hero_h = 730 if ipad else 544
    cols = 6 if ipad else 4
    max_meta = "460px" if ipad else "245px"
    sec_top = hero_h + (6 if ipad else 2)
    shelves_top = hero_h + (56 if ipad else 44)
    return f"""
    {painting("DeskStand.png", W, hero_h, pos_y=0.45, zoom=1.0, overlays=stand)}
    {status_bar(True, ipad, mac)}
    {tabbar(locale, "desk", ipad, mac) if ipad else ""}
    {topbar(S(locale, "desk_title"), right, ipad, mac)}
    <div class="now" style="top:{hero_h - (86 if ipad else 84)}px">
      <div>
        <div class="now-t" style="max-width:{max_meta}">{esc(hero[0])}</div>
        <div class="now-m" style="max-width:{max_meta}">{esc(hero[1])} · {esc(S(locale, "desk_progress_format", "42%"))}</div>
      </div>
      <div class="now-btns"><span class="btn-black">{esc(S(locale, "desk_open_continue_button"))}</span></div>
    </div>
    <div class="sec" style="top:{sec_top}px">
      <span class="sec-t serif">{esc(S(locale, "desk_bookshelf_section"))}</span>
      <span class="badge">8</span>
      <span class="sec-r"><i>{I_SEARCH}</i><i>{I_MORE}</i></span>
    </div>
    <div class="shelves" style="top:{shelves_top}px">{shelf_rows(locale, W, cols, 2)}</div>
    {"" if ipad else tabbar(locale, "desk")}
    """


def paper_themes_dock(locale, active_idx=0):
    names = PAPER_THEMES[locale]
    swatches = [("#FBF7EF", "#25211C"), ("#EFE1C6", "#3A2B1C"), ("#E3E6E0", "#1E2220"), ("#171A22", "#E8ECF4")]
    items = []
    for i, name in enumerate(names):
        bg, fg = swatches[i]
        on = " on" if i == active_idx else ""
        items.append(
            f'<div class="pt-chip{on}"><i style="background:{bg};border-color:{fg}33">Aa</i><span>{esc(name)}</span></div>'
        )
    return f'<div class="paper-dock">{"".join(items)}</div>'


def screen_reader(locale, W, H, ipad=False, mac=False, pill_kind="watch", show_themes=False, night=False, watch_clear=False):
    title, chap, p1, p2, p3 = READER[locale]
    pill_text = READER_PILL[locale][pill_kind] if pill_kind else ""
    pill_html = f'<div class="rd-pill {"night" if night else ""}"><span class="dot-g"></span>{esc(pill_text)}</div>' if pill_text else ""
    left_time = READER_PILL[locale]["left"]
    cls = "reader night" if night else "reader"
    dock = paper_themes_dock(locale, 3 if night else 1 if show_themes else 0) if show_themes else ""
    cjk = "cjk" if locale == "zh-Hans" else ""

    if mac:
        right_body = (
            f'<p>{esc(p3)}</p><div class="fleuron">❦</div>'
            if watch_clear
            else f'<p>{esc(p3)}</p><p>{esc(p1)}</p>'
        )
        right_foot = (
            '<span>73% · p. 142</span><span></span>'
            if watch_clear
            else '<span>73%</span><span>p. 142</span>'
        )
        return f"""
        <div class="{cls} mac-rd">
          {pill_html}
          <div class="rd-ribbon"></div>
          <div class="mac-spread">
            <div class="mac-page left">
              <div class="rd-head-inline">{esc(title)}</div>
              <div class="rd-chap serif">{esc(chap)}</div>
              <div class="rd-body-flow {cjk}"><p>{esc(p1)}</p><p>{esc(p2)}</p></div>
              <div class="rd-foot-inline"><span>{esc(BOOKS[locale][0][1])}</span><span>{esc(left_time)}</span></div>
            </div>
            <div class="mac-gutter"></div>
            <div class="mac-page right">
              <div class="rd-head-inline">{esc(chap)}</div>
              <div class="rd-body-flow {cjk}">{right_body}</div>
              <div class="rd-foot-inline">{right_foot}</div>
            </div>
          </div>
          {dock}
          <div class="page-curl"></div>
        </div>"""

    if watch_clear:
        # End chapter section cleanly above the bottom-right Watch companion so ZERO text or controls are covered!
        short_p2 = p2.split("。")[0] + "。" if locale == "zh-Hans" else (p2.split(".")[0] + ".")
        paras_html = f"<p>{esc(p1)}</p><p>{esc(short_p2)}</p><div class='fleuron'>❦</div>"
        foot_style = "right:46%"
        foot_left = left_time
    else:
        paras_html = f"<p>{esc(p1)}</p><p>{esc(p2)}</p><p>{esc(p3)}</p>"
        foot_style = ""
        foot_left = f"{BOOKS[locale][0][1]} · {left_time}"

    bot_px = 122 if show_themes else 66
    return f"""
    <div class="{cls}">
      {status_bar(night, ipad, mac)}
      {pill_html}
      <div class="rd-head" style="top:{98 if ipad else 108}px">{esc(title)}</div>
      <div class="rd-chap-top serif" style="top:{130 if ipad else 138}px">{esc(chap)}</div>
      <div class="rd-body {cjk} {'pad' if ipad else ''}" style="top:{184 if ipad else 186}px;bottom:{bot_px}px;overflow:hidden">
        {paras_html}
      </div>
      {dock}
      <div class="rd-foot" style="{foot_style}"><span>{esc(foot_left)}</span><span>73%</span></div>
      <div class="rd-ribbon"></div>
      <div class="page-curl"></div>
    </div>"""


def device_row(locale, active=0):
    icons = [I_WATCH, I_PHONE, I_SPEAKER, I_KEYB]
    cells = "".join(
        f'<div class="dv {"on" if i == active else ""}"><span>{icons[i]}</span><em>{esc(t)}</em></div>'
        for i, t in enumerate(DEVICE_ROW[locale])
    )
    return f'<div class="devrow">{cells}</div>'


def screen_turn_watch(locale, W, H, ipad=False, mac=False):
    if mac:
        return f"""
        <div class="mac-split">
          <div class="mac-left">{painting("TourTurnWatch.png", 500, H, pos_y=0.58, zoom=1.18, pos_x=0.58, fade=False)}</div>
          <div class="mac-right">
            {tabbar(locale, "turn", False, True)}
            <div class="mac-col">
              {device_row(locale, 0)}
              <div class="big serif center" style="margin-top:18px">{esc(S(locale, "turn_watch_title"))}</div>
              <div class="line center"><span class="dot-g"></span>{esc(S(locale, "turn_watch_ready_line"))}</div>
              <div class="btn-wide">{esc(S(locale, "turn_try_button"))}</div>
              <div class="card row" style="margin-top:18px"><span class="row-ic">{I_IPAD}</span>
                <div class="row-txt"><b>iPad Air</b><small>{esc(S(locale, "turn_nearby_line"))}</small></div>
                <span class="chip-blue">{esc(S(locale, "turn_connect_button"))}</span></div>
            </div>
          </div>
        </div>"""
    hero_h = 540 if ipad else 420
    right = f"{glass(I_Q)}{glass(I_GEAR)}"
    return f"""
    {painting("TourTurnWatch.png", W, hero_h, pos_y=0.62, zoom=1.30, pos_x=0.60)}
    {status_bar(True, ipad)}
    {tabbar(locale, "turn", True) if ipad else ""}
    {topbar(S(locale, "remote_tab"), right, ipad)}
    <div class="col" style="top:{hero_h - 38}px">
      {device_row(locale, 0)}
      <div class="big serif center">{esc(S(locale, "turn_watch_title"))}</div>
      <div class="line center"><span class="dot-g"></span>{esc(S(locale, "turn_watch_ready_line"))}</div>
      <div class="btn-wide">{esc(S(locale, "turn_try_button"))}</div>
      <div class="h2 serif">{esc(S(locale, "turn_screens_title"))}</div>
      <div class="card row"><span class="row-ic">{I_IPAD}</span>
        <div class="row-txt"><b>iPad</b><small>{esc(S(locale, "turn_nearby_line"))}</small></div>
        <span class="chip-blue">{esc(S(locale, "turn_connect_button"))}</span></div>
    </div>
    {"" if ipad else tabbar(locale, "turn")}
    """


def screen_turn_all(locale, W, H, ipad=False, mac=False):
    items = ALL_WAYS_ITEMS[locale]
    icons = [I_KEYB, I_CLOCK, I_WAVE]
    rows_html = "".join(
        f'<div class="li"><i class="li-ic">{icons[i]}</i>'
        f'<div><b>{esc(t)}</b><small>{esc(sub)}</small></div><span class="pill-on">ON</span></div>'
        for i, (t, sub) in enumerate(items)
    )
    if mac:
        return f"""
        <div class="mac-split">
          <div class="mac-left">{painting("TourTurnClicker.png", 500, H, pos_y=0.52, zoom=1.08, fade=False)}</div>
          <div class="mac-right">
            {tabbar(locale, "turn", False, True)}
            <div class="mac-col">
              {device_row(locale, 3)}
              <div class="big serif center" style="margin-top:16px">{esc(S(locale, "turn_clicker_title"))}</div>
              <div class="card list" style="margin-top:14px">{rows_html}</div>
            </div>
          </div>
        </div>"""
    hero_h = 500 if ipad else 382
    right = f"{glass(I_Q)}{glass(I_GEAR)}"
    return f"""
    {painting("TourTurnClicker.png", W, hero_h, pos_y=0.56, zoom=1.14, pos_x=0.52)}
    {status_bar(True, ipad)}
    {tabbar(locale, "turn", True) if ipad else ""}
    {topbar(S(locale, "remote_tab"), right, ipad)}
    <div class="col" style="top:{hero_h - 34}px">
      {device_row(locale, 3)}
      <div class="big serif center" style="font-size:27px;margin-top:10px">{esc(S(locale, "turn_clicker_title"))}</div>
      <div class="card list" style="margin-top:12px">{rows_html}</div>
    </div>
    {"" if ipad else tabbar(locale, "turn")}
    """


def screen_remote(locale, W=402, H=874):
    hero_h = 324
    title = READER[locale][0]
    right = f"{glass(I_MOON)}{glass(I_X)}"
    return f"""
    {painting("TourTurnWatchPad.png", W, hero_h, pos_y=0.20, zoom=2.0, pos_x=0.32)}
    {status_bar(True)}
    <div class="topbar"><div class="tb-title"></div><div class="tb-r">{right}</div></div>
    <div class="col" style="top:{hero_h - 24}px">
      <div class="big serif center">{esc(title)}</div>
      <div class="line center"><span class="dot-g"></span>PagePilot · {esc(REMOTE_DEVICE[locale])} <i class="tiny">{I_CHEV_D}</i></div>
      <div class="rm-prev"><i>{I_CHEV_L}</i>{esc(S(locale, "sc_prev_page"))}</div>
      <div class="rm-next">{esc(S(locale, "sc_next_page"))}<i>{I_CHEV_R}</i></div>
    </div>
    """


def calendar_overlay(locale):
    """Exact parchment overlay inside JournalWall.png (parchment spans x=23.0%..76.8%, y=36.6%..82.6%)."""
    month, year = MONTH[locale]
    lv = {1: 3, 2: 2, 3: 3, 4: 3, 5: 3, 8: 3, 9: 2, 10: 3, 11: 3, 12: 2, 13: 1, 14: 3, 15: 2, 16: 3}
    cells = ['<i class="cd e"></i>']
    for d in range(1, 32):
        level = lv.get(d, 0)
        today = " today" if d == 16 else ""
        dot = f'<b class="l{level}"></b>' if level else ""
        cells.append(f'<i class="cd{today}"><em>{d}</em>{dot}</i>')
    return (
        f'<div class="cal" style="left:24.4%;top:37.5%;width:51.2%;height:43.6%">'
        f'<div class="cal-h"><span>{esc(month)}</span><span>{year}</span></div>'
        f'<div class="cal-g">{"".join(cells)}</div></div>'
    )


def quote_postcard_card(locale, large=False):
    q, note, src = QUOTES[locale]
    cjk = "cjk" if locale == "zh-Hans" else ""
    cls = "postcard large" if large else "postcard"
    kicker = S(locale, "quote_postcard_kicker")
    if kicker == "quote_postcard_kicker":
        kicker = "EXCERPT · PAGEPILOT"
    return f"""
    <div class="{cls}">
      <div class="pc-top"><span>{esc(kicker)}</span><span class="pc-seal">✦</span></div>
      <div class="q-text {cjk}"><mark>{esc(q)}</mark></div>
      <div class="q-note">{esc(note)}</div>
      <div class="pc-foot">
        <span>{esc(src)}</span>
        <span class="pc-share"><i>{I_SHARE}</i>{esc(POSTCARD_SHARE[locale])}</span>
      </div>
    </div>"""


def screen_journal(locale, W, H, ipad=False, mac=False, postcard_focus=False):
    right = glass(I_GEAR)
    if mac:
        return f"""
        <div class="mac-split">
          <div class="mac-left">{painting("JournalWall.png", 520, H, pos_y=0.35, zoom=1.0, overlays=calendar_overlay(locale), fade=False)}</div>
          <div class="mac-right">
            {tabbar(locale, "jour", False, True)}
            <div class="mac-col">
              <div class="big serif center" style="margin-top:16px">{esc(S(locale, "journal_streak_format", 9))}</div>
              <div class="line center">{esc(S(locale, "journal_today_format", TODAY_MIN[locale]))} · <span class="blue">{esc(S(locale, "journal_view_full_stats"))}</span></div>
              <div class="sec-inline" style="margin-top:20px">
                <span class="sec-t serif">{esc(S(locale, "journal_quote_box_title"))}</span>
                <span class="badge">12</span>
              </div>
              {quote_postcard_card(locale, large=True)}
            </div>
          </div>
        </div>"""

    if ipad:
        # Full-bleed W=1024 painting (no side bands!) with wooden bar at y=201px (67px clear below topbar.pad at 134px)
        hero_h = 740
        hero_html = painting(
            "JournalWall.png",
            W,
            hero_h,
            pos_y=0.50,
            zoom=1.0,
            overlays=calendar_overlay(locale),
            fade_h=16,
        )
    else:
        # W=402, hero_h=482, pos_y=0.0 -> wooden bar at y=162px (56px clear below topbar at y=106px!)
        hero_h = 482
        hero_html = painting("JournalWall.png", W, hero_h, pos_y=0.0, zoom=1.0, overlays=calendar_overlay(locale))

    base_body = f"""
    {hero_html}
    {status_bar(True, ipad)}
    {tabbar(locale, "jour", True) if ipad else ""}
    {topbar(S(locale, "journal_title"), right, ipad)}
    <div class="col" style="top:{hero_h - 24}px">
      <div class="big serif center">{esc(S(locale, "journal_streak_format", 9))}</div>
      <div class="line center">{esc(S(locale, "journal_today_format", TODAY_MIN[locale]))} · <span class="blue">{esc(S(locale, "journal_view_full_stats"))}</span></div>
      <div class="sec-inline" style="margin-top:14px">
        <span class="sec-t serif">{esc(S(locale, "journal_quote_box_title"))}</span>
        <span class="badge">12</span>
        <span class="sec-r"><i>{I_SEARCH}</i><i>{I_MORE}</i></span>
      </div>
      {quote_postcard_card(locale, large=ipad)}
    </div>
    """

    if postcard_focus:
        return f"""
        <div class="dim-under">{base_body}</div>
        <div class="pc-modal" style="top:{240 if ipad else 168}px">
          <div class="pc-modal-hd">
            <span class="serif">{esc(S(locale, "quote_postcard_title"))}</span>
            <span class="glass dark-x">{I_X}</span>
          </div>
          {quote_postcard_card(locale, large=True)}
        </div>
        {"" if ipad else tabbar(locale, "jour")}
        """

    return f"""
    {base_body}
    {"" if ipad else tabbar(locale, "jour")}
    """


def stats_books_overlay(locale):
    # Resting directly on the wooden desk surface (y=68%..82%) in StatsDesk.png!
    b = BOOKS[locale]
    spines = [
        (b[1][0], 14, "#1F3550", -0.6, 40),
        (b[0][0], 22, "#2B4767", 1.1, 44),
        (b[2][0], 30, "#6E3529", -0.4, 48),
    ]
    out = []
    top = 56.5
    for i, (t, m, col, rot, w) in enumerate(spines):
        left = 56 - w / 2 + (i - 1) * 1.5
        out.append(
            f'<div class="spine" style="left:{left}%;top:{top}%;width:{w}%;background:{col};transform:rotate({rot}deg)">'
            f'<span>{esc(t)}</span><em>{esc(MINUTES_FMT[locale].format(m))}</em></div>'
        )
        top += 6.2
    return "".join(out)


def screen_stats(locale, W, H, ipad=False, mac=False):
    seg = "".join(
        f'<span class="{"on" if i == 0 else ""}">{esc(S(locale, k))}</span>'
        for i, k in enumerate(["stats_tab_day", "stats_tab_week", "stats_tab_month", "stats_tab_year"])
    )
    n1, u1, n2, u2 = STATS_BIG[locale]
    bars = [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 22, 35, 0, 0, 0, 0, 0, 0,
        0, 0, 28, 46, 0, 0, 0, 0, 0, 0, 0, 0, 18, 0, 62, 84, 100, 74, 48, 30, 0, 0, 0, 0,
    ]
    bar_html = "".join(f'<i style="height:{max(v, 4 if v else 0)}%"></i>' for v in bars)
    axis = HOURS_AXIS.get(locale, ["0:00", "6:00", "12:00", "18:00"])

    if mac:
        return f"""
        <div class="mac-split">
          <div class="mac-left">{painting("StatsDesk.png", 500, H, pos_y=0.72, zoom=1.06, overlays=stats_books_overlay(locale), fade=False)}</div>
          <div class="mac-right">
            <div class="mac-col" style="padding-top:34px">
              <div style="display:flex;justify-content:center"><div class="seg dark-seg">{seg}</div></div>
              <div class="navday" style="margin-top:24px"><i>{I_CHEV_L}</i><span>{esc(S(locale, "stats_nav_today"))}</span><i class="dim">{I_CHEV_R}</i></div>
              <div class="bignum serif center"><b>{n1}</b><small>{esc(u1)}</small><b>{n2}</b><small>{esc(u2)}</small></div>
              <div class="line center"><span class="dot-g"></span>{esc(S(locale, "stats_goal_complete_message"))}</div>
              <div class="chart" style="margin-top:26px">
                <div class="chart-cap">{esc(MINUTES_FMT[locale].format(36))}</div>
                <div class="chart-bars">{bar_html}</div>
                <div class="axis">{"".join(f"<span>{a}</span>" for a in axis)}</div>
              </div>
            </div>
          </div>
        </div>"""

    hero_h = 540 if ipad else 410
    return f"""
    {painting("StatsDesk.png", W, hero_h, pos_y=0.76, zoom=1.08, overlays=stats_books_overlay(locale))}
    {status_bar(True, ipad)}
    <div class="topbar {'pad' if ipad else ''}"><div class="tb-l">{glass(I_HIST)}</div><div class="seg">{seg}</div><div class="tb-r">{glass(I_X)}</div></div>
    <div class="col" style="top:{hero_h - 24}px">
      <div class="navday"><i>{I_CHEV_L}</i><span>{esc(S(locale, "stats_nav_today"))}</span><i class="dim">{I_CHEV_R}</i></div>
      <div class="bignum serif center"><b>{n1}</b><small>{esc(u1)}</small><b>{n2}</b><small>{esc(u2)}</small></div>
      <div class="line center"><span class="dot-g"></span>{esc(S(locale, "stats_goal_complete_message"))}</div>
      <div class="chart">
        <div class="chart-cap">{esc(MINUTES_FMT[locale].format(36))}</div>
        <div class="chart-bars">{bar_html}</div>
        <div class="axis">{"".join(f"<span>{a}</span>" for a in axis)}</div>
      </div>
    </div>
    """


def screen_library(locale, W, H, ipad=False, mac=False):
    assert locale != "zh-Hans", "China compliance: screen_library must never render for zh-Hans!"
    cats = [
        S(locale, LIB_FIRST_CAT[locale]),
        S(locale, "public_library_cat_popular"),
        S(locale, "public_library_cat_fiction"),
        S(locale, "public_library_cat_philosophy"),
    ]
    if cats[0] == cats[1]:
        cats = [
            cats[0],
            S(locale, "public_library_cat_fiction"),
            S(locale, "public_library_cat_scifi"),
            S(locale, "public_library_cat_philosophy"),
        ]
    chips = "".join(f'<span class="{"on" if i == 0 else ""}">{esc(c)}</span>' for i, c in enumerate(cats))
    lib_subline = {
        "en-US": "Timeless public-domain literature.",
        "de-DE": "Gemeinfreie Weltliteratur.",
        "fr-FR": "Chefs-d’œuvre du domaine public.",
        "es-ES": "Obras maestras de dominio público.",
    }.get(locale, S(locale, "public_library_headline"))

    if mac:
        cols = 4
        books = LIB_BOOKS[locale][:cols]
        cw = 112
        cells = "".join(
            f'<div class="cell" style="width:{cw}px">{cover_html(t, a, None, i + 3, locale)}'
            f'<div class="cell-t">{esc(t)}</div></div>'
            for i, (t, a) in enumerate(books)
        )
        return f"""
        <div class="mac-split">
          <div class="mac-left">{painting("LibraryGarden.png", 470, H, pos_y=0.46, zoom=1.08, fade=False)}</div>
          <div class="mac-right">
            {tabbar(locale, "lib", False, True)}
            <div class="mac-col">
              <div class="big serif center" style="margin-top:12px">{esc(S(locale, "public_library_headline"))}</div>
              <div class="line center">{esc(lib_subline)} · OPDS</div>
              <div class="search"><i>{I_SEARCH}</i>{esc(S(locale, "public_library_search_placeholder"))}</div>
              <div class="chips">{chips}</div>
              <div class="shelf libshelf" style="gap:18px;--ch:{cw * 1.38}px;justify-content:center">
                {cells}<div class="board" style="top:{cw * 1.38 + 6}px;left:10px;right:10px"></div>
              </div>
            </div>
          </div>
        </div>"""

    hero_h = 540 if ipad else 418
    cols = 5 if ipad else 3
    books = LIB_BOOKS[locale][:cols]
    gap = 22 if ipad else 14
    pad = 34 if ipad else 22
    avail = W - 44
    cw = (min(avail, 820 if ipad else avail) - 2 * pad - gap * (cols - 1)) / cols
    cells = "".join(
        f'<div class="cell" style="width:{cw}px">{cover_html(t, a, None, i + 3, locale)}'
        f'<div class="cell-t">{esc(t)}</div></div>'
        for i, (t, a) in enumerate(books)
    )
    return f"""
    {painting("LibraryGarden.png", W, hero_h, pos_y=0.46, zoom=1.10)}
    {status_bar(True, ipad)}
    {tabbar(locale, "lib", True) if ipad else ""}
    {topbar(S(locale, "public_library_tab"), glass(I_GEAR), ipad)}
    <div class="col" style="top:{hero_h - 32}px">
      <div class="big serif center">{esc(S(locale, "public_library_headline"))}</div>
      <div class="line center">{esc(lib_subline)} <i class="tiny">{I_INFO}</i></div>
      <div class="search"><i>{I_SEARCH}</i>{esc(S(locale, "public_library_search_placeholder"))}</div>
      <div class="chips">{chips}</div>
      <div class="shelf libshelf" style="gap:{gap}px;--ch:{cw * 1.38}px;justify-content:center">
        {cells}<div class="board" style="top:{cw * 1.38 + 6}px;left:0;right:0"></div>
      </div>
    </div>
    {"" if ipad else tabbar(locale, "lib")}
    """


AI_LISTENING_UI = {
    "zh-Hans": {
        "badge": "AI 朗读 · Azure 晓晓",
        "chapter": "第一章 · 月下漫步",
        "prev_line": "这几天心里颇不宁静。今晚在院子里坐着乘凉，",
        "active_prefix": "忽然想起日日走过的荷塘，",
        "active_sentence": "在这满月的光里，总该另有一番样子吧。",
        "active_suffix": "月亮渐渐地升高了，墙外马路上孩子们的欢笑，已经听不见了。",
        "next_line": "妻在屋里拍着闰儿，迷迷糊糊地哼着眠歌。我悄悄地披了大衫，带上门出去。",
        "speed": "1.0×",
        "sleep": "本章结束",
        "providers": ["Azure", "豆包", "ElevenLabs", "OpenAI", "MiniMax", "+5"],
        "progress_left": "12:18",
        "progress_right": "-08:42",
    },
    "en-US": {
        "badge": "AI Voice · ElevenLabs",
        "chapter": "Chapter 1 · On the Pond",
        "prev_line": "I lived alone, in the woods, a mile from any neighbor,",
        "active_prefix": "in a house which I had built myself, ",
        "active_sentence": "on the shore of Walden Pond, in Concord, Massachusetts.",
        "active_suffix": " I earned my living by the labor of my hands only.",
        "next_line": "I went to the woods because I wished to live deliberately, to front only the essential facts of life.",
        "speed": "1.0×",
        "sleep": "End of Ch.",
        "providers": ["ElevenLabs", "Azure", "OpenAI", "Google", "+6"],
        "progress_left": "12:18",
        "progress_right": "-08:42",
    },
    "de-DE": {
        "badge": "KI-Stimme · Azure",
        "chapter": "Kapitel 1 · Am See",
        "prev_line": "Ich lebte allein im Wald, eine Meile vom nächsten Nachbarn,",
        "active_prefix": "in einem Haus, das ich selbst erbaut hatte, ",
        "active_sentence": "am stillen Ufer des Walden-Sees im Morgenlicht.",
        "active_suffix": " Die Luft war kühl und klar über dem Wasser.",
        "next_line": "Ich ging in den Wald, weil ich bewusst leben und das Wesentliche erfahren wollte.",
        "speed": "1,0×",
        "sleep": "Kapitelende",
        "providers": ["ElevenLabs", "Azure", "OpenAI", "Google", "+6"],
        "progress_left": "12:18",
        "progress_right": "-08:42",
    },
    "fr-FR": {
        "badge": "Voix IA · ElevenLabs",
        "chapter": "Chapitre 1 · Au bord du lac",
        "prev_line": "Je vivais seul dans les bois, loin de tout voisinage,",
        "active_prefix": "dans une maison bâtie de mes mains, ",
        "active_sentence": "sur la rive paisible de l’étang de Walden.",
        "active_suffix": " La brise du soir effleurait la surface claire.",
        "next_line": "Je suis allé dans les bois pour vivre délibérément, face aux faits essentiels.",
        "speed": "1,0×",
        "sleep": "Fin chap.",
        "providers": ["ElevenLabs", "Azure", "OpenAI", "Google", "+6"],
        "progress_left": "12:18",
        "progress_right": "-08:42",
    },
    "es-ES": {
        "badge": "Voz IA · Azure",
        "chapter": "Capítulo 1 · Junto al lago",
        "prev_line": "Vivía solo en el bosque, a una milla de cualquier vecino,",
        "active_prefix": "en una casa que construí con mis manos, ",
        "active_sentence": "a orillas del estanque Walden bajo la luz cálida.",
        "active_suffix": " El agua reflejaba el cielo sereno de la tarde.",
        "next_line": "Fui a los bosques porque quería vivir con calma y afrontar lo esencial.",
        "speed": "1,0×",
        "sleep": "Fin cap.",
        "providers": ["ElevenLabs", "Azure", "OpenAI", "Google", "+6"],
        "progress_left": "12:18",
        "progress_right": "-08:42",
    },
}


def screen_ai_listening(locale, W, H, ipad=False, mac=False):
    """Apple-Music-style Lyrics AI Listening Player with Warm Cover Aura & 10 AI voices."""
    ui = AI_LISTENING_UI[locale]
    book = BOOKS[locale][0]
    cover_img = uri(OLD_ART / "covers" / book[2]) if book[2] else ""
    chips = "".join(
        f'<span class="tts-chip{" on" if i == 0 else ""}">{esc(p)}</span>'
        for i, p in enumerate(ui["providers"])
    )
    pad_cls = " pad" if ipad else (" mac" if mac else "")
    sb = status_bar(light=False, ipad=ipad, mac=mac)
    return f"""
    <div class="tts-scr{pad_cls}">
      <div class="tts-aura" style="background-image:url({cover_img})"></div>
      <div class="tts-scrim"></div>
      {sb}
      <div class="tts-body">
        <div class="tts-head">
          <div class="tts-cov" style="background-image:url({cover_img})"></div>
          <div class="tts-meta">
            <div class="tts-title serif">{esc(book[0])}</div>
            <div class="tts-chap">{esc(ui["chapter"])}</div>
            <div class="tts-voice-pill"><span class="tts-dot"></span>{esc(ui["badge"])}</div>
          </div>
          <div class="tts-close">{I_X}</div>
        </div>
        <div class="tts-providers">{chips}</div>
        <div class="tts-lyrics">
          <div class="tts-line dim">{esc(ui["prev_line"])}</div>
          <div class="tts-line active">
            <span class="tts-dim-in">{esc(ui["active_prefix"])}</span><span class="tts-ink">{esc(ui["active_sentence"])}</span><span class="tts-dim-in">{esc(ui["active_suffix"])}</span>
          </div>
          <div class="tts-line dim">{esc(ui["next_line"])}</div>
        </div>
        <div class="tts-dock">
          <div class="tts-prog-bar"><div class="tts-prog-fill" style="width:58%"></div></div>
          <div class="tts-prog-times"><span>{esc(ui["progress_left"])}</span><span>{esc(ui["progress_right"])}</span></div>
          <div class="tts-controls">
            <span class="tts-pill">{esc(ui["speed"])}</span>
            <span class="tts-skip">‹‹</span>
            <span class="tts-play">❚❚</span>
            <span class="tts-skip">››</span>
            <span class="tts-pill">☾ {esc(ui["sleep"])}</span>
          </div>
        </div>
      </div>
    </div>"""


def screen_import(locale, W, H, ipad=False, mac=False):
    webdav_t = WEBDAV_TITLE[locale]
    webdav_sub = S(locale, "add_content_webdav_subtitle")
    list_html = f"""
    <div class="card list">
      <div class="li"><i class="li-ic">{I_GLOBE}</i><div><b>{esc(S(locale, "add_content_web_title"))}</b><small>{esc(S(locale, "add_content_web_subtitle"))}</small></div><i class="chev">{I_CHEV_R}</i></div>
      <div class="li"><i class="li-ic">{I_LAPTOP}</i><div><b>{esc(S(locale, "add_content_wifi_title"))}</b><small>{esc(S(locale, "add_content_wifi_subtitle"))}</small></div><i class="chev">{I_CHEV_R}</i></div>
      <div class="li"><i class="li-ic">{I_CLOUD}</i><div><b>{esc(webdav_t)}</b><small>{esc(webdav_sub)}</small></div><i class="chev">{I_CHEV_R}</i></div>
    </div>"""

    if mac:
        return f"""
        <div class="mac-split">
          <div class="mac-left">{painting("ImportParcel.png", 500, H, pos_y=0.55, zoom=1.04, fade=False)}</div>
          <div class="mac-right">
            {tabbar(locale, "desk", False, True)}
            <div class="mac-col">
              <div class="big serif center" style="margin-top:12px">{esc(S(locale, "add_content_sheet_title"))}</div>
              <div class="line center">{esc(S(locale, "add_content_local_subtitle"))}</div>
              <div class="btn-wide"><i class="btn-ic">{I_FOLDER}</i>{esc(S(locale, "add_content_files_button"))}</div>
              {list_html}
            </div>
          </div>
        </div>"""

    base = screen_desk(locale, W, H, ipad)
    sheet_top = 136 if ipad else 62
    sw = 680 if ipad else W
    sl = (W - sw) / 2 if ipad else 0
    hero_h = 410 if ipad else 348
    return f"""
    <div class="dim-under">{base}</div>
    <div class="sheet" style="top:{sheet_top}px;left:{sl}px;width:{sw}px">
      {painting("ImportParcel.png", sw, hero_h, pos_y=0.56, zoom=1.0)}
      <span class="glass sheet-x">{I_X}</span>
      <div class="col" style="top:{hero_h - 32}px">
        <div class="big serif center">{esc(S(locale, "add_content_sheet_title"))}</div>
        <div class="line center">{esc(S(locale, "add_content_local_subtitle"))}</div>
        <div class="btn-wide"><i class="btn-ic">{I_FOLDER}</i>{esc(S(locale, "add_content_files_button"))}</div>
        {list_html}
      </div>
    </div>"""


SCREEN_CSS = r"""
.scr{position:absolute;inset:0;overflow:hidden;background:#F7F2EA;color:#1D1A16;font-family:-apple-system,"SF Pro Text","PingFang SC",sans-serif;-webkit-font-smoothing:antialiased}
.serif{font-family:"Literata",Georgia,serif;font-weight:700}
:lang(zh-Hans) .serif{font-family:"PagePilotSong","Songti SC","Literata",serif;font-weight:700}
.hero{position:absolute;left:0;right:0;top:0;overflow:hidden}
.sq{position:absolute;background-size:100% 100%;background-repeat:no-repeat}
.fade{position:absolute;left:0;right:0;bottom:-1px;height:36%;background:linear-gradient(180deg,rgba(247,242,234,0) 0%,rgba(247,242,234,.82) 66%,#F7F2EA 100%)}
.sb{position:absolute;left:0;right:0;top:0;height:54px;display:flex;align-items:center;justify-content:space-between;padding:6px 34px 0 46px;font:600 17px -apple-system;z-index:5}
.sb.light{color:#fff;text-shadow:0 1px 6px rgba(0,0,0,.28)}.sb.dark{color:#1D1A16}
.sb.pad{height:30px;padding:4px 22px 0;font-size:13px}.sb.pad .sb-mid{margin-right:auto;margin-left:10px;font-weight:600}
.sb-r{display:flex;align-items:center;gap:6px}
.bars{display:flex;gap:2px;align-items:flex-end;height:12px}.bars b{width:3px;background:currentColor;border-radius:1px}
.bars b:nth-child(1){height:4px}.bars b:nth-child(2){height:6.5px}.bars b:nth-child(3){height:9px}.bars b:nth-child(4){height:12px}
.wifi{width:16px;height:12px;background:currentColor;clip-path:polygon(50% 100%,0 30%,10% 18%,30% 8%,50% 4%,70% 8%,90% 18%,100% 30%)}
.bat{width:26px;height:12px;border:1.6px solid currentColor;border-radius:4px;padding:1.5px;opacity:.95}.bat b{display:block;height:100%;width:82%;background:currentColor;border-radius:1.5px}
.topbar{position:absolute;left:0;right:0;top:56px;height:48px;display:flex;align-items:center;justify-content:space-between;padding:0 18px 0 22px;z-index:6}
.topbar.pad{top:84px;padding:0 30px}
/* AI Lyrics Listening Player */
.tts-scr{position:absolute;inset:0;background:#F6F0E6;color:#1D1A16;overflow:hidden}
.tts-aura{position:absolute;inset:-40px;background-size:cover;background-position:center;filter:blur(46px) saturate(1.25);opacity:.26;transform:scale(1.15)}
.tts-scrim{position:absolute;inset:0;background:linear-gradient(180deg,rgba(247,241,232,.72) 0%,rgba(247,241,232,.88) 42%,rgba(247,241,232,.97) 100%)}
.tts-body{position:relative;z-index:4;height:100%;display:flex;flex-direction:column;padding:64px 22px 26px;gap:14px}
.tts-scr.pad .tts-body{padding:72px 72px 44px;gap:22px}
.tts-scr.mac .tts-body{padding:26px 86px 26px;gap:14px}
.tts-head{display:flex;align-items:center;gap:13px}
.tts-cov{width:54px;height:74px;border-radius:10px;background-size:cover;background-position:center;box-shadow:0 8px 20px rgba(20,12,4,.22);flex-shrink:0}
.tts-scr.pad .tts-cov{width:76px;height:104px;border-radius:14px}
.tts-meta{flex:1;min-width:0}
.tts-title{font-size:19px;color:#1A1612;line-height:1.2}
.tts-scr.pad .tts-title{font-size:28px}
.tts-chap{font-size:12.5px;color:#6E655A;margin-top:3px;font-weight:500}
.tts-scr.pad .tts-chap{font-size:16px}
.tts-voice-pill{display:inline-flex;align-items:center;gap:5px;margin-top:6px;padding:3px 9px;border-radius:99px;background:rgba(43,92,230,.12);color:#2B5CE6;font-size:11px;font-weight:700}
.tts-scr.pad .tts-voice-pill{font-size:14px;padding:5px 13px}
.tts-dot{width:6px;height:6px;border-radius:50%;background:#2B5CE6}
.tts-close{width:30px;height:30px;border-radius:50%;background:rgba(29,26,22,.08);display:flex;align-items:center;justify-content:center;color:#524A40;flex-shrink:0}
.tts-providers{display:flex;flex-wrap:wrap;gap:6px}
.tts-chip{padding:4px 9px;border-radius:99px;background:rgba(29,26,22,.06);color:#5A5147;font-size:11px;font-weight:600}
.tts-chip.on{background:#1D1A16;color:#FFF6E8}
.tts-scr.pad .tts-chip{font-size:14px;padding:6px 14px}
.tts-lyrics{flex:1;display:flex;flex-direction:column;justify-content:center;gap:18px;padding:4px 2px}
.tts-scr.pad .tts-lyrics{gap:28px}
.tts-line{font-family:"PagePilotSong","Literata",Georgia,serif;font-size:21px;line-height:1.52;font-weight:700}
.tts-scr.pad .tts-line{font-size:32px;line-height:1.5}
.tts-scr.mac .tts-line{font-size:24px;line-height:1.45}
.tts-line.dim{color:rgba(29,26,22,.28);font-size:17.5px}
.tts-scr.pad .tts-line.dim{font-size:25px}
.tts-dim-in{color:rgba(29,26,22,.38)}
.tts-ink{color:#2B5CE6;background:rgba(43,92,230,.11);border-radius:6px;padding:1px 4px}
.tts-dock{background:rgba(255,252,246,.82);border:1px solid rgba(29,26,22,.08);border-radius:24px;padding:14px 16px;box-shadow:0 10px 28px rgba(24,14,4,.08)}
.tts-scr.pad .tts-dock{padding:20px 28px;border-radius:28px}
.tts-prog-bar{height:4px;border-radius:2px;background:rgba(29,26,22,.12);overflow:hidden}
.tts-prog-fill{height:100%;background:#2B5CE6;border-radius:2px}
.tts-prog-times{display:flex;justify-content:space-between;font-size:10.5px;color:#7D7367;font-weight:600;margin-top:6px;font-variant-numeric:tabular-nums}
.tts-controls{display:flex;align-items:center;justify-content:space-between;margin-top:12px}
.tts-pill{padding:6px 11px;border-radius:99px;background:rgba(29,26,22,.07);color:#2D2721;font-size:12px;font-weight:700}
.tts-scr.pad .tts-pill{font-size:15px;padding:9px 16px}
.tts-skip{font-size:22px;color:#3A332C;font-weight:700;padding:0 6px}
.tts-play{width:52px;height:52px;border-radius:50%;background:#1D1A16;color:#FFF6E8;display:flex;align-items:center;justify-content:center;font-size:18px;font-weight:700;box-shadow:0 8px 20px rgba(20,14,6,.24)}
.tts-scr.pad .tts-play{width:64px;height:64px;font-size:22px}
.topbar.mac-tb{top:20px;padding:0 28px}
.tb-title{font-family:"Literata",Georgia,serif;font-weight:700;font-size:34px;color:#fff;text-shadow:0 2px 14px rgba(0,0,0,.42);letter-spacing:.4px}
:lang(zh-Hans) .tb-title{font-family:"PagePilotSong","Songti SC","Literata",serif}
.tb-r,.tb-l{display:flex;gap:9px;align-items:center}
.glass{width:42px;height:42px;border-radius:50%;display:inline-flex;align-items:center;justify-content:center;color:#fff;background:rgba(50,32,18,.32);
 box-shadow:inset 0 0 0 1px rgba(255,255,255,.36),0 4px 14px rgba(0,0,0,.14);backdrop-filter:blur(10px)}
.glass.dark-x{background:rgba(40,30,20,.12);color:#3A3026;box-shadow:none;width:36px;height:36px}
.glass svg{width:20px;height:20px}
.pill{height:42px;padding:0 14px;border-radius:21px;display:inline-flex;align-items:center;gap:6px;color:#fff;font:600 15px -apple-system,"PingFang SC";background:rgba(50,32,18,.32);box-shadow:inset 0 0 0 1px rgba(255,255,255,.36)}
.now{position:absolute;left:22px;right:20px;display:flex;align-items:center;justify-content:space-between;gap:10px;z-index:4}
.now-t{font:700 25px -apple-system,"PingFang SC";letter-spacing:.2px;max-width:190px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.now-m{font:500 14px -apple-system,"PingFang SC";color:#7B7368;margin-top:3px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:195px}
.now-btns{display:flex;align-items:center;gap:8px}
.btn-micro{height:48px;padding:0 14px;border-radius:24px;background:rgba(45,99,224,.11);color:#2557C7;font:600 14px -apple-system,"PingFang SC";display:inline-flex;align-items:center;white-space:nowrap}
.btn-micro.hi{background:#2D63E0;color:#fff;box-shadow:0 6px 16px rgba(45,99,224,.32)}
.btn-black{height:50px;padding:0 22px;border-radius:25px;background:#141312;color:#fff;font:600 16.5px -apple-system,"PingFang SC";display:inline-flex;align-items:center;white-space:nowrap;box-shadow:0 8px 18px rgba(0,0,0,.16)}
.sec,.sec-inline{position:absolute;left:22px;right:20px;display:flex;align-items:center;gap:10px}
.sec-inline{position:relative;left:auto;right:auto;margin-top:16px}
.sec-t{font-size:22px}
.badge{font:600 12.5px -apple-system;color:#2F63D8;background:rgba(47,99,216,.12);padding:3px 9px;border-radius:10px}
.sec-r{margin-left:auto;display:flex;gap:20px;color:#6E675E}.sec-r i svg{width:20px;height:20px;display:block}
.shelves{position:absolute;left:0;right:0}
.shelf{position:relative;display:flex;margin-bottom:24px}
.board{position:absolute;height:11px;background:linear-gradient(180deg,#9A5A2A,#6E3A18);border-radius:2px;box-shadow:0 5px 8px rgba(70,35,10,.28)}
.cell{position:relative;z-index:1}
.cv{position:relative;width:100%;aspect-ratio:1/1.38;border-radius:3px;overflow:hidden;background-size:cover;background-position:center;box-shadow:0 5px 12px rgba(40,25,10,.25)}
.cv .crease{position:absolute;left:0;top:0;bottom:0;width:6px;background:linear-gradient(90deg,rgba(0,0,0,.18),rgba(255,255,255,.18),rgba(0,0,0,0))}
.cv-ink{position:absolute;left:0;right:0;top:0;padding:10% 9% 0;color:#3a2a1a;text-shadow:0 1px 0 rgba(255,255,255,.35)}
.painted .cv-ink{background:linear-gradient(180deg,rgba(255,250,240,.76),rgba(255,250,240,0));padding-bottom:18%}
.cv-t{font-family:"New York","Songti SC",Georgia,serif;font-weight:700;font-size:12px;line-height:1.15}
.cv-a{font-size:7.5px;margin-top:4px;opacity:.82}
.cv-frame{position:absolute;inset:7%;border:1px solid currentColor;opacity:.92;padding:12% 8%}
.cv-frame .cv-t{font-size:11px}
.cv-deco{position:absolute;left:50%;bottom:-18%;width:70%;aspect-ratio:1;transform:translateX(-50%);border-radius:50%;border:1px dashed currentColor;opacity:.35}
.cv-vert{position:absolute;right:14%;top:12%;writing-mode:vertical-rl;font-family:"Songti SC",serif;font-weight:700;font-size:13px;border:1px solid currentColor;padding:6px 3px;letter-spacing:2px}
.cv-a.bottom{position:absolute;left:10%;bottom:8%;font-size:7px}
.cell-t{font:600 13px -apple-system,"PingFang SC";margin-top:17px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.cell-m{font:500 11px -apple-system;color:#9A9186;margin-top:2px}
.stand-book{position:absolute;transform:rotate(-0.4deg);filter:drop-shadow(0 10px 14px rgba(35,16,4,.42))}
.stand-book .cv{border-radius:3px;box-shadow:inset 0 0 0 2.5px #f3eadb}
.stand-book .cv-t{font-size:14.5px}.stand-book .cv-a{font-size:8px}
.tabbar{position:absolute;left:16px;right:16px;bottom:20px;height:64px;border-radius:32px;display:flex;align-items:center;justify-content:space-around;padding:0 6px;z-index:8;
 background:rgba(252,249,244,.84);backdrop-filter:blur(18px) saturate(1.4);box-shadow:inset 0 0 0 1px rgba(255,255,255,.85),0 10px 28px rgba(60,40,20,.14)}
.tab{display:flex;flex-direction:column;align-items:center;gap:3px;color:#1D1A16;font:600 11px -apple-system,"PingFang SC";min-width:70px;padding:6px 0;border-radius:24px}
.tab svg{width:26px;height:23px}
.tab.on{color:#2D63E0;background:rgba(45,99,224,.11)}
.padtabs{position:absolute;left:50%;transform:translateX(-50%);display:flex;gap:4px;padding:5px;border-radius:23px;z-index:9;
 background:rgba(252,249,244,.76);backdrop-filter:blur(16px);box-shadow:inset 0 0 0 1px rgba(255,255,255,.78),0 4px 14px rgba(30,18,8,.10)}
.ptab{font:600 14.5px -apple-system,"PingFang SC";padding:7px 15px;border-radius:17px;color:#1D1A16;white-space:nowrap}.ptab.on{color:#2D63E0;background:rgba(45,99,224,.13)}.ptab.side{color:#555}
.col{position:absolute;left:22px;right:22px;z-index:4;display:flex;flex-direction:column}
.big{font-size:29px;line-height:1.18;letter-spacing:.2px;margin-top:6px}
.center{text-align:center}
.line{font:500 15px -apple-system,"PingFang SC";color:#70685D;margin-top:8px;line-height:1.4}
.blue{color:#2D63E0;font-weight:600}
.dot-g{display:inline-block;width:8px;height:8px;border-radius:50%;background:#2BB673;margin-right:7px;vertical-align:1px}
.btn-wide{margin-top:16px;height:54px;border-radius:27px;background:#141312;color:#fff;font:600 17px -apple-system,"PingFang SC";display:flex;align-items:center;justify-content:center;gap:8px;box-shadow:0 8px 20px rgba(20,14,8,.16)}
.btn-ic svg{width:21px;height:21px;display:block}
.h2{font-size:20px;margin-top:22px}
.card{background:#fff;border-radius:22px;box-shadow:0 4px 18px rgba(60,40,20,.06)}
.card.row{margin-top:10px;display:flex;align-items:center;gap:13px;padding:14px 16px}
.row-ic svg{width:27px;height:27px;color:#2D63E0;display:block}
.row-txt{flex:1;display:flex;flex-direction:column}.row-txt b{font:600 16.5px -apple-system}.row-txt small{font:500 13px -apple-system,"PingFang SC";color:#8B8378;margin-top:2px}
.chip-blue{font:600 14.5px -apple-system,"PingFang SC";color:#2D63E0;background:rgba(45,99,224,.11);padding:8px 15px;border-radius:16px}
.devrow{background:rgba(255,255,255,.95);border-radius:26px;display:flex;justify-content:space-around;padding:12px 6px 10px;box-shadow:0 8px 24px rgba(60,40,20,.10)}
.dv{display:flex;flex-direction:column;align-items:center;gap:5px;color:#2A2622;min-width:68px}
.dv span{width:46px;height:46px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:#fff;box-shadow:0 3px 10px rgba(0,0,0,.09)}
.dv span svg{width:23px;height:23px}.dv em{font:600 11.5px -apple-system,"PingFang SC";font-style:normal;color:#5E574E}
.dv.on span{background:#2D63E0;color:#fff;box-shadow:0 6px 14px rgba(45,99,224,.35)}.dv.on em{color:#2D63E0}
.rm-prev{margin-top:24px;height:84px;border-radius:26px;background:#fff;display:flex;align-items:center;justify-content:center;gap:10px;font:600 18.5px -apple-system,"PingFang SC";box-shadow:0 4px 16px rgba(0,0,0,.06)}
.rm-next{margin-top:14px;height:272px;border-radius:30px;background:#141312;color:#fff;display:flex;align-items:center;justify-content:center;gap:12px;font:600 24px -apple-system,"PingFang SC";box-shadow:0 14px 30px rgba(20,12,6,.22)}
.rm-prev svg,.rm-next svg{width:24px;height:24px;display:block}
.tiny svg{width:13px;height:13px;vertical-align:-1px}
.reader{position:absolute;inset:0;background:#F8F2E7;color:#25211C}
.reader.night{background:#13161E;color:#E6EAF2}
.rd-pill{position:absolute;top:56px;left:50%;transform:translateX(-50%);padding:7px 14px;border-radius:20px;background:rgba(43,182,115,.13);border:1px solid rgba(43,182,115,.34);color:#1B734B;font:600 12.8px -apple-system,"PingFang SC";white-space:nowrap;max-width:80%;overflow:hidden;text-overflow:ellipsis;z-index:4}
.rd-pill.night{background:rgba(43,182,115,.20);border-color:rgba(82,216,150,.40);color:#8AF0BE}
.mac-rd .rd-pill{top:18px}
.rd-head{position:absolute;left:0;right:0;text-align:center;font:600 13px -apple-system,"PingFang SC";color:#A29788;letter-spacing:1.2px;text-transform:uppercase}
.rd-chap-top{position:absolute;left:9%;right:9%;text-align:center;font-size:21px;color:#3A3128}
.reader.night .rd-chap-top{color:#F2F5FA}
.rd-body{position:absolute;left:9%;right:9%;font-family:"New York","Songti SC",Georgia,serif;font-size:21px;line-height:1.72;text-align:justify;hyphens:auto}
.rd-body.pad{left:12%;right:12%;font-size:25px;line-height:1.8}
.rd-body.cjk{font-family:"Songti SC",serif;line-height:1.88}
.rd-body p{margin:0 0 18px;text-indent:1.8em}
.fleuron{text-align:center;font-size:22px;color:#B8AB96;margin-top:16px;letter-spacing:4px}
.reader.night .fleuron{color:#5A6378}
.rd-foot{position:absolute;bottom:24px;left:9%;right:14%;display:flex;justify-content:space-between;font:500 12.5px -apple-system,"PingFang SC";color:#9D9385;z-index:3}
.rd-ribbon{position:absolute;top:54px;right:20px;width:14px;height:40px;background:#21695F;clip-path:polygon(0 0,100% 0,100% 100%,50% 82%,0 100%);z-index:3}
.mac-rd .rd-ribbon{top:0;right:10%;width:16px;height:82px;clip-path:polygon(0 0,100% 0,100% 100%,50% 86%,0 100%)}
.page-curl{position:absolute;right:0;bottom:0;width:88px;height:88px;background:linear-gradient(135deg,rgba(248,242,231,0) 46%,rgba(218,205,184,.55) 50%,#EFE5D2 56%,#DFD2BC 100%);border-top-left-radius:18px;box-shadow:-6px -6px 16px rgba(60,40,15,.10);pointer-events:none}
.reader.night .page-curl{background:linear-gradient(135deg,rgba(19,22,30,0) 46%,rgba(45,52,68,.65) 50%,#232938 56%,#1A1F2B 100%)}
.paper-dock{position:absolute;left:50%;bottom:58px;transform:translateX(-50%);display:flex;gap:10px;padding:10px 16px;border-radius:26px;background:rgba(255,252,246,.92);box-shadow:0 12px 32px rgba(45,30,12,.16),inset 0 0 0 1px rgba(120,95,65,.18);backdrop-filter:blur(14px);z-index:5}
.reader.night .paper-dock{background:rgba(28,33,44,.92);box-shadow:0 12px 32px rgba(0,0,0,.45),inset 0 0 0 1px rgba(255,255,255,.14)}
.pt-chip{display:flex;align-items:center;gap:7px;padding:6px 12px 6px 7px;border-radius:18px;font:600 13px -apple-system,"PingFang SC";color:#4B433A;white-space:nowrap}
.reader.night .pt-chip{color:#D4DAE6}
.pt-chip i{width:28px;height:28px;border-radius:50%;border:1.5px solid rgba(0,0,0,.15);display:inline-flex;align-items:center;justify-content:center;font:700 12px "New York",Georgia,serif;font-style:normal;color:#2A241E}
.pt-chip:nth-child(4) i{color:#E8ECF4}
.pt-chip.on{background:rgba(45,99,224,.13);color:#2D63E0;box-shadow:inset 0 0 0 1.5px rgba(45,99,224,.45)}
.cal{position:absolute;color:#3D3226;display:flex;flex-direction:column;padding:3.2% 4% 2.5%}
.cal-h{display:flex;justify-content:space-between;font-family:"Songti SC","New York",serif;font-weight:700;font-size:14px;padding:0 3% 4.5%;color:#4A3723}
.cal-g{display:grid;grid-template-columns:repeat(7,1fr);gap:3.8% 2.8%;flex:1;align-content:start}
.cd{position:relative;aspect-ratio:1;border-top:1px solid rgba(90,65,38,.16);font-style:normal}
.cd em{position:absolute;left:4%;top:2%;font-size:6.5px;font-style:normal;color:#7D6B55;font-weight:600}
.cd b{position:absolute;left:50%;top:58%;transform:translate(-50%,-50%);border-radius:50%;background:radial-gradient(circle at 35% 30%,#5C8BF2,#2855D0)}
.cd b.l3{width:70%;height:70%}.cd b.l2{width:54%;height:54%;opacity:.86}.cd b.l1{width:40%;height:40%;opacity:.72}
.cd.today{outline:2px solid #2855D0;outline-offset:-1px;border-radius:3px}
.postcard{margin-top:10px;padding:15px 18px;border-radius:20px;background:linear-gradient(180deg,#FFFDF8 0%,#F5EDE0 100%);box-shadow:0 8px 24px rgba(60,38,16,.09),inset 0 0 0 1px rgba(165,135,95,.25)}
.postcard.large{padding:20px 22px}
.pc-top{display:flex;justify-content:space-between;align-items:center;font:700 10.5px -apple-system;letter-spacing:1.4px;color:#9C7B52;margin-bottom:8px}
.pc-seal{width:22px;height:22px;border-radius:50%;background:rgba(178,76,52,.14);color:#A8432B;display:inline-flex;align-items:center;justify-content:center;font-size:11px}
.q-text{font-family:"New York","Songti SC",serif;font-size:17.5px;line-height:1.55;color:#221D17}
.postcard.large .q-text{font-size:20px}
.q-text.cjk{font-family:"Songti SC",serif;font-weight:700}
mark{background:linear-gradient(transparent 54%,rgba(248,210,98,.58) 54%);color:inherit;padding:0 2px}
.q-note{font:500 13.5px -apple-system,"PingFang SC";color:#6F665B;margin-top:7px}
.pc-foot{display:flex;justify-content:space-between;align-items:center;font:600 12px -apple-system,"PingFang SC";color:#8D8274;margin-top:11px;padding-top:9px;border-top:1px dashed rgba(150,125,95,.26)}
.pc-share{display:inline-flex;align-items:center;gap:5px;color:#2D63E0;background:rgba(45,99,224,.10);padding:5px 11px;border-radius:13px;font-weight:600}
.pc-share svg{width:14px;height:14px;display:block}
.pc-modal{position:absolute;left:22px;right:22px;z-index:7;background:#FBF7EF;border-radius:28px;padding:20px;box-shadow:0 24px 60px rgba(15,8,2,.35)}
.pc-modal-hd{display:flex;justify-content:space-between;align-items:center;font-size:22px;margin-bottom:10px}
.seg{display:flex;background:rgba(50,32,18,.32);border-radius:21px;padding:4px;box-shadow:inset 0 0 0 1px rgba(255,255,255,.32)}
.seg.dark-seg{background:rgba(60,40,20,.10);box-shadow:none}
.seg span{color:#fff;font:600 14.5px -apple-system,"PingFang SC";padding:8px 16px;border-radius:17px}
.seg.dark-seg span{color:#4B4238}
.seg span.on{background:#fff;color:#1D1A16;box-shadow:0 2px 8px rgba(0,0,0,.10)}
.spine{position:absolute;height:5.8%;border-radius:3px;display:flex;align-items:center;justify-content:space-between;padding:0 3.2%;color:#F4EBDD;box-shadow:0 5px 10px rgba(25,12,4,.42),inset 0 0 0 1px rgba(255,255,255,.16)}
.spine span{font-family:"New York","Songti SC",serif;font-weight:700;font-size:11px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:70%}
.spine em{font-style:normal;font:600 9.5px -apple-system;opacity:.88}
.navday{display:flex;justify-content:center;align-items:center;gap:28px;font:600 16.5px -apple-system,"PingFang SC";color:#3A342D}.navday svg{width:20px;height:20px;display:block}.navday .dim{opacity:.3}
.bignum{margin-top:10px;display:flex;justify-content:center;align-items:baseline;gap:4px}
.bignum b{font-size:58px;font-weight:700}.bignum small{font-size:21px;margin-right:10px;font-family:-apple-system,"PingFang SC";font-weight:600}
.chart{margin-top:16px;position:relative;background:#fff;padding:18px 16px 12px;border-radius:20px;box-shadow:0 4px 16px rgba(60,40,20,.05)}
.chart-cap{position:absolute;right:16px;top:12px;font:600 12px -apple-system,"PingFang SC";color:#2D63E0}
.chart-bars{height:112px;display:flex;align-items:flex-end;gap:2px;border-bottom:1px solid #E6DEC8;padding-top:16px}
.chart-bars i{flex:1;background:linear-gradient(180deg,#4D7FF0,#2D5FD8);border-radius:2px 2px 0 0}
.axis{display:flex;justify-content:space-between;font:500 11.5px -apple-system,"PingFang SC";color:#9A9186;margin-top:6px}
.search{margin-top:14px;height:48px;border-radius:16px;background:#fff;display:flex;align-items:center;gap:10px;padding:0 16px;color:#A79F94;font:500 15.5px -apple-system;box-shadow:0 2px 10px rgba(60,40,20,.05)}
.search svg{width:18px;height:18px;display:block}
.chips{margin-top:12px;display:flex;gap:7px;overflow:hidden;justify-content:flex-start}
.chips span{white-space:nowrap;padding:7px 12px;border-radius:17px;background:#fff;font:600 12.5px -apple-system;color:#5B544B;box-shadow:0 1px 6px rgba(60,40,20,.06)}
.chips span.on{background:#141312;color:#fff}
.libshelf{margin-top:18px}
.dim-under{position:absolute;inset:0}
.dim-under::after{content:"";position:absolute;inset:0;background:rgba(20,12,6,.36);z-index:5}
.sheet{position:absolute;bottom:0;border-radius:32px 32px 0 0;overflow:hidden;background:#F7F2EA;box-shadow:0 -12px 40px rgba(0,0,0,.28);z-index:6}
.sheet .hero{border-radius:32px 32px 0 0}
.sheet-x{position:absolute;top:16px;right:16px;z-index:7}
.card.list{margin-top:14px;padding:2px 0}
.li{display:flex;align-items:center;gap:13px;padding:12px 16px}.li+.li{border-top:1px solid #EFE8DD}
.li div{flex:1;display:flex;flex-direction:column}.li b{font:600 15px -apple-system,"PingFang SC"}.li small{font:500 12.5px -apple-system,"PingFang SC";color:#867E73;margin-top:2px;line-height:1.3}
.li-ic svg{width:23px;height:23px;color:#2D63E0;display:block}.chev svg{width:16px;height:16px;color:#BDB5A9}
.pill-on{font:700 11px -apple-system;color:#1E7E52;background:rgba(43,182,115,.15);padding:4px 9px;border-radius:10px}
/* Mac native 2-column & open-spread layouts */
.mac-split{position:absolute;inset:0;display:flex;background:#F7F2EA}
.mac-left{position:relative;width:490px;height:100%;overflow:hidden;flex-shrink:0}
.mac-right{position:relative;flex:1;height:100%;overflow:hidden}
.mac-col{position:absolute;left:34px;right:34px;top:68px;display:flex;flex-direction:column}
.mac-spread{position:absolute;inset:54px 44px 72px;display:flex;background:#FBF7EF;border-radius:12px;box-shadow:0 10px 30px rgba(50,32,12,.08),inset 0 0 0 1px rgba(140,115,80,.18)}
.reader.night .mac-spread{background:#181C26;box-shadow:0 10px 30px rgba(0,0,0,.35),inset 0 0 0 1px rgba(255,255,255,.08)}
.mac-page{flex:1;padding:28px 38px;display:flex;flex-direction:column;position:relative}
.mac-gutter{width:2px;background:linear-gradient(90deg,rgba(120,95,65,.05),rgba(120,95,65,.22),rgba(120,95,65,.05))}
.rd-head-inline{font:600 12px -apple-system,"PingFang SC";color:#9E9486;letter-spacing:1px;text-align:center}
.rd-chap{font-size:21px;text-align:center;margin:10px 0 16px}
.rd-body-flow{font-family:"New York","Songti SC",Georgia,serif;font-size:17.5px;line-height:1.72;text-align:justify;flex:1;overflow:hidden}
.rd-body-flow.cjk{font-family:"Songti SC",serif;line-height:1.85}
.rd-body-flow p{margin:0 0 14px;text-indent:1.8em}
.rd-foot-inline{display:flex;justify-content:space-between;font:500 12px -apple-system,"PingFang SC";color:#9E9486;padding-top:8px}
"""


# ---------------------------------------------------------------------------
# Device Hardware Frames & Crisp Vector watchOS Companion
# ---------------------------------------------------------------------------
def phone(inner_html, W=402, H=874, width_css=440, cls=""):
    scale = (width_css - 22) / W
    sh = H * scale
    return (
        f'<div class="phone {cls}" style="width:{width_css}px;height:{sh + 22}px">'
        f'<div class="phone-in" style="width:{width_css - 22}px;height:{sh}px">'
        f'<div class="scr" style="width:{W}px;height:{H}px;transform:scale({scale})">{inner_html}</div>'
        f'<div class="island"></div></div></div>'
    )


def tablet(inner_html, W=1024, H=1366, width_css=820, cls=""):
    scale = (width_css - 28) / W
    sh = H * scale
    return (
        f'<div class="tablet {cls}" style="width:{width_css}px;height:{sh + 28}px">'
        f'<div class="tablet-in" style="width:{width_css - 28}px;height:{sh}px">'
        f'<div class="scr" style="width:{W}px;height:{H}px;transform:scale({scale})">{inner_html}</div>'
        f'</div></div>'
    )


def watch_html(locale, target="phone", scale=1.0, show_stats=False):
    """100% vector Retina watchOS PagePilot 3.0.3 OLED Darkroom Blind-Tap Remote UI."""
    wui = WATCH_UI[locale]
    book_title = READER[locale][0]
    link_label = wui["link_mac"] if target == "mac" else (wui["link_pad"] if target == "ipad" else wui["link_phone"])
    stats_bar = (
        '<div class="w-prog"><div class="w-prog-fill" style="width:73%"></div></div>'
        if show_stats
        else ""
    )
    return f"""
    <div class="watch" style="transform:scale({scale})">
      <div class="w-band top"></div>
      <div class="w-band bot"></div>
      <div class="w-crown"></div>
      <div class="w-btn"></div>
      <div class="w-case">
        <div class="w-glass">
          <div class="w-ui">
            <div class="w-top">
              <span class="w-link"><i></i>{esc(link_label)}</span>
              <span class="w-time">9:41</span>
            </div>
            <div class="w-book">{esc(book_title)}</div>
            {stats_bar}
            <div class="w-blind-pad">
              <div class="w-blind-ring">›</div>
              <div class="w-blind-lbl">{esc(wui["next"])}</div>
            </div>
            <div class="w-foot">↓ {esc(wui["prev"])} · ⟳ {esc(wui["crown"])}</div>
          </div>
        </div>
      </div>
    </div>"""


FRAME_CSS = r"""
*{box-sizing:border-box;margin:0;padding:0}
html,body{overflow:hidden}
@font-face{font-family:"PagePilotSong";src:url(%(song)s)}
@font-face{font-family:"Literata";src:url(%(literata)s);font-weight:200 900}
.canvas{position:relative;overflow:hidden;display:flex;flex-direction:column;align-items:center;background:#1A110B}
.bgimg{position:absolute;inset:0;background-size:cover;background-repeat:no-repeat;filter:brightness(.94) saturate(1.06)}
.scrim-warm{position:absolute;inset:0;background:linear-gradient(180deg,rgba(20,11,5,.86) 0%%,rgba(24,13,6,.62) 15%%,rgba(24,13,6,.16) 30%%,rgba(20,11,5,.02) 64%%,rgba(14,8,3,.34) 100%%)}
.scrim-garden{position:absolute;inset:0;background:linear-gradient(180deg,rgba(7,13,26,.86) 0%%,rgba(8,15,30,.58) 16%%,rgba(8,15,30,.12) 31%%,rgba(8,15,30,0) 64%%,rgba(6,10,20,.34) 100%%)}
.hdr{position:relative;z-index:4;text-align:center;display:flex;flex-direction:column;align-items:center;width:100%%}
.kicker{display:inline-flex;align-items:center;gap:6px;padding:6px 16px;border-radius:999px;
 background:rgba(246,204,132,.17);border:1px solid rgba(248,214,152,.46);color:#FADBA0;
 font:700 13px -apple-system,"SF Pro Text","PingFang SC",sans-serif;letter-spacing:1.3px;text-transform:uppercase;
 box-shadow:0 4px 16px rgba(0,0,0,.22);backdrop-filter:blur(8px);margin-bottom:13px}
.headline{font-family:"Literata","PagePilotSong","Songti SC",Georgia,serif;font-weight:700;font-variation-settings:"opsz" 72;
 color:#FFF6E8;letter-spacing:-.5px;line-height:1.10;text-wrap:balance;text-shadow:0 3px 20px rgba(12,6,2,.62)}
:lang(zh-Hans) .headline{font-family:"PagePilotSong","Songti SC","Literata",serif;font-weight:800;letter-spacing:1px;line-height:1.14}
.sub{font-family:-apple-system,"SF Pro Text","PingFang SC",sans-serif;font-weight:500;color:rgba(253,243,228,.90);
 line-height:1.36;text-wrap:balance;margin-top:11px;text-shadow:0 2px 12px rgba(10,5,2,.58)}
.stage{position:relative;z-index:3;flex:1;width:100%%;display:flex;justify-content:center;align-items:flex-start}
.phone{position:relative;border-radius:64px;padding:11px;background:linear-gradient(145deg,#46423E,#151312 45%%,#322F2C);
 box-shadow:0 38px 86px rgba(8,4,1,.55),0 10px 26px rgba(8,4,1,.32),inset 0 0 0 1.5px rgba(255,244,228,.28),inset 0 0 0 4px rgba(0,0,0,.65)}
.phone-in{position:relative;border-radius:53px;overflow:hidden;background:#F7F2EA}
.phone .scr{transform-origin:0 0}
.island{position:absolute;top:12px;left:50%%;transform:translateX(-50%%);width:112px;height:32px;border-radius:18px;background:#000;z-index:20}
.tablet{position:relative;border-radius:44px;padding:14px;background:linear-gradient(145deg,#46423E,#151312 45%%,#322F2C);
 box-shadow:0 42px 96px rgba(8,4,1,.54),0 12px 28px rgba(8,4,1,.30),inset 0 0 0 1.5px rgba(255,244,228,.26),inset 0 0 0 4px rgba(0,0,0,.65)}
.tablet-in{position:relative;border-radius:31px;overflow:hidden;background:#F7F2EA}.tablet .scr{transform-origin:0 0}
/* Crisp Retina Apple Watch Series 10 frame */
.watch{position:relative;z-index:8;width:216px;transform-origin:center center}
.w-case{position:relative;width:216px;height:258px;border-radius:58px;padding:12px;background:linear-gradient(145deg,#7A7E88,#24272F 44%%,#525662);
 box-shadow:0 32px 64px rgba(4,4,8,.62),0 8px 20px rgba(0,0,0,.38),inset 0 0 0 1.8px rgba(255,255,255,.38),inset 0 0 0 4px rgba(0,0,0,.62)}
.w-glass{width:100%%;height:100%%;border-radius:46px;overflow:hidden;background:#040405;box-shadow:inset 0 0 0 1px rgba(198,156,109,.18)}
.w-crown{position:absolute;right:-9px;top:62px;width:12px;height:46px;border-radius:5px;background:linear-gradient(180deg,#B4B9C6,#4D525F,#9CA1AE);box-shadow:2px 2px 6px rgba(0,0,0,.4)}
.w-btn{position:absolute;right:-6px;top:128px;width:7px;height:56px;border-radius:3px;background:linear-gradient(180deg,#8D929F,#3A3E48)}
.w-band{position:absolute;left:36px;right:36px;height:82px;background:linear-gradient(180deg,#2D5B52,#1C3B35);z-index:-1;box-shadow:0 12px 26px rgba(0,0,0,.38)}
.w-band.top{top:-62px;border-radius:20px 20px 0 0}.w-band.bot{bottom:-62px;border-radius:0 0 20px 20px}
.w-ui{width:100%%;height:100%%;padding:14px 12px 11px;display:flex;flex-direction:column;justify-content:space-between;color:#E8DFD2;font-family:-apple-system,"SF Pro Text","PingFang SC",sans-serif}
.w-top{display:flex;justify-content:space-between;align-items:center;font-size:10px;font-weight:600;padding:0 3px}
.w-link{display:inline-flex;align-items:center;gap:4px;color:#7AE8B4;background:rgba(43,182,115,.16);padding:2px 7px;border-radius:99px}
.w-link i{width:5.5px;height:5.5px;border-radius:50%%;background:#2EE089;display:inline-block}
.w-time{color:rgba(232,223,210,.72);font-weight:700}
.w-book{font-size:12.5px;font-weight:700;text-align:center;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;padding:0 4px;color:#EFE6D8}
.w-prog{height:4px;border-radius:2px;background:rgba(198,156,109,.18);margin:0 8px;overflow:hidden}
.w-prog-fill{height:100%%;background:#C69C6D;border-radius:2px}
.w-blind-pad{flex:1;margin:5px 4px;border-radius:28px;background:radial-gradient(circle at 50%% 46%%,rgba(198,156,109,.22),rgba(198,156,109,.04) 70%%);border:1.2px solid rgba(198,156,109,.36);display:flex;flex-direction:column;align-items:center;justify-content:center;gap:3px}
.w-blind-ring{width:52px;height:52px;border-radius:50%%;background:rgba(198,156,109,.18);border:1.5px solid rgba(198,156,109,.65);color:#F3D4A7;display:flex;align-items:center;justify-content:center;font-size:32px;font-weight:600;padding-left:3px;line-height:1}
.w-blind-lbl{font-size:11.5px;font-weight:700;color:#E6C99E;letter-spacing:.3px}
.w-foot{text-align:center;font-size:9.5px;color:rgba(232,223,210,.48);font-weight:500;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
/* Mac Window */
.mac{position:relative;border-radius:16px;overflow:hidden;contain:paint;background:#F7F2EA;box-shadow:0 42px 96px rgba(8,4,1,.54),0 0 0 1.5px rgba(255,245,230,.32)}
.mac-bar{height:32px;background:#EAE2D5;display:flex;align-items:center;padding:0 14px;gap:8px;border-bottom:1px solid rgba(0,0,0,.07)}
.mac-bar i{width:11.5px;height:11.5px;border-radius:50%%;display:block}
.mac-bar span{margin:0 auto;padding-right:42px;font:600 12.5px -apple-system,"PingFang SC";color:#6B6257}
.mac-body{position:relative;overflow:hidden;contain:paint;background:#F7F2EA}.mac-body .scr{transform-origin:0 0}
"""


# ---------------------------------------------------------------------------
# Stage Composition per Scene & Device Family
# ---------------------------------------------------------------------------
def build_stage(scene: str, locale: str, fam: str, cw: int, ch: int, variant: dict | None = None) -> str:
    variant = variant or {}
    night = bool(variant.get("night", False))
    show_watch_stats = bool(variant.get("watch_stats", False))
    postcard_focus = bool(variant.get("postcard_focus", False))

    if fam == "iphone":
        W, H = 402, 874
        pw = 486 if cw <= 625 else 504
        mt = 26 if cw <= 625 else 30

        if scene == "watch_hero":
            inner = screen_reader(locale, W, H, ipad=False, pill_kind="watch", show_themes=False, night=night, watch_clear=True)
            return (
                f'<div class="stage" style="margin-top:{mt}px">'
                f'<div style="position:relative;transform:translateX(-28px)">{phone(inner, W, H, pw)}'
                f'<div style="position:absolute;right:-74px;bottom:76px">{watch_html(locale, "phone", 0.88, show_watch_stats)}</div>'
                f'</div></div>'
            )

        if scene == "watch_setup":
            inner = screen_turn_watch(locale, W, H, ipad=False)
            return (
                f'<div class="stage" style="margin-top:{mt}px">'
                f'<div style="position:relative;transform:translateX(-22px)">{phone(inner, W, H, pw)}'
                f'<div style="position:absolute;right:-68px;top:210px">{watch_html(locale, "phone", 0.82, False)}</div>'
                f'</div></div>'
            )

        if scene == "ipad_watch_hero":
            # For CPP-iPad on iPhone display sizes: lead prominently with iPad on stand + floating Watch/iPhone!
            pad_inner = screen_reader(locale, 1024, 1366, ipad=True, pill_kind="relay", show_themes=False, watch_clear=True)
            pad = tablet(pad_inner, 1024, 1366, 510)
            return (
                f'<div class="stage" style="margin-top:{mt + 12}px">'
                f'<div style="position:relative;transform:translateX(-18px)">{pad}'
                f'<div style="position:absolute;right:-52px;bottom:48px">{watch_html(locale, "ipad", 0.86, True)}</div>'
                f'</div></div>'
            )

        if scene == "reader_remote":
            pad_inner = screen_reader(locale, 1024, 1366, ipad=True, pill_kind="relay", show_themes=True)
            pad = tablet(pad_inner, 1024, 1366, 520)
            rem = phone(screen_remote(locale, W, H), W, H, 376)
            return (
                f'<div class="stage" style="margin-top:{mt}px">'
                f'<div style="position:absolute;left:-118px;top:92px;transform:rotate(-3deg)">{pad}</div>'
                f'<div style="position:absolute;right:26px;top:26px">{rem}</div>'
                f'</div>'
            )

        if scene == "paper_themes":
            inner = screen_reader(locale, W, H, ipad=False, pill_kind="relay", show_themes=True, night=night)
            return f'<div class="stage" style="margin-top:{mt}px">{phone(inner, W, H, pw)}</div>'

        if scene == "study_desk":
            inner = screen_desk(locale, W, H, ipad=False)
            return f'<div class="stage" style="margin-top:{mt}px">{phone(inner, W, H, pw)}</div>'

        if scene == "free_library":
            inner = screen_library(locale, W, H, ipad=False)
            return f'<div class="stage" style="margin-top:{mt}px">{phone(inner, W, H, pw)}</div>'

        if scene == "local_import":
            inner = screen_import(locale, W, H, ipad=False)
            return f'<div class="stage" style="margin-top:{mt}px">{phone(inner, W, H, pw)}</div>'

        if scene in ("wall_journal", "quote_postcard"):
            inner = screen_journal(locale, W, H, ipad=False, postcard_focus=(scene == "quote_postcard" or postcard_focus))
            return f'<div class="stage" style="margin-top:{mt}px">{phone(inner, W, H, pw)}</div>'

        if scene == "stats_desk":
            inner = screen_stats(locale, W, H, ipad=False)
            return f'<div class="stage" style="margin-top:{mt}px">{phone(inner, W, H, pw)}</div>'

        if scene == "all_ways_turn":
            inner = screen_turn_all(locale, W, H, ipad=False)
            return f'<div class="stage" style="margin-top:{mt}px">{phone(inner, W, H, pw)}</div>'

        if scene == "ai_listening":
            inner = screen_ai_listening(locale, W, H, ipad=False)
            return f'<div class="stage" style="margin-top:{mt}px">{phone(inner, W, H, pw)}</div>'

    elif fam == "ipad":
        W, H = 1024, 1366
        tw = 816
        mt = 34

        if scene in ("watch_hero", "ipad_watch_hero"):
            inner = screen_reader(locale, W, H, ipad=True, pill_kind="watch", show_themes=False, night=night, watch_clear=True)
            return (
                f'<div class="stage" style="margin-top:{mt}px">'
                f'<div style="position:relative;transform:translateX(-24px)">{tablet(inner, W, H, tw)}'
                f'<div style="position:absolute;right:-64px;bottom:76px">{watch_html(locale, "ipad", 0.98, show_watch_stats)}</div>'
                f'</div></div>'
            )

        if scene == "watch_setup":
            inner = screen_turn_watch(locale, W, H, ipad=True)
            return (
                f'<div class="stage" style="margin-top:{mt}px">'
                f'<div style="position:relative;transform:translateX(-18px)">{tablet(inner, W, H, tw)}'
                f'<div style="position:absolute;right:-58px;bottom:84px">{watch_html(locale, "ipad", 0.94, False)}</div>'
                f'</div></div>'
            )

        if scene == "reader_remote":
            pad_inner = screen_reader(locale, W, H, ipad=True, pill_kind="relay", show_themes=True)
            pad = tablet(pad_inner, W, H, 736)
            rem = phone(screen_remote(locale, 402, 874), 402, 874, 356)
            return (
                f'<div class="stage" style="margin-top:{mt}px">'
                f'<div style="position:absolute;left:54px;top:0">{pad}</div>'
                f'<div style="position:absolute;right:46px;top:248px">{rem}</div>'
                f'</div>'
            )

        if scene == "paper_themes":
            inner = screen_reader(locale, W, H, ipad=True, pill_kind="relay", show_themes=True, night=night)
            return f'<div class="stage" style="margin-top:{mt}px">{tablet(inner, W, H, tw)}</div>'

        if scene == "study_desk":
            inner = screen_desk(locale, W, H, ipad=True)
            return f'<div class="stage" style="margin-top:{mt}px">{tablet(inner, W, H, tw)}</div>'

        if scene == "free_library":
            inner = screen_library(locale, W, H, ipad=True)
            return f'<div class="stage" style="margin-top:{mt}px">{tablet(inner, W, H, tw)}</div>'

        if scene == "local_import":
            inner = screen_import(locale, W, H, ipad=True)
            return f'<div class="stage" style="margin-top:{mt}px">{tablet(inner, W, H, tw)}</div>'

        if scene in ("wall_journal", "quote_postcard"):
            inner = screen_journal(locale, W, H, ipad=True, postcard_focus=(scene == "quote_postcard" or postcard_focus))
            return f'<div class="stage" style="margin-top:{mt}px">{tablet(inner, W, H, tw)}</div>'

        if scene == "stats_desk":
            inner = screen_stats(locale, W, H, ipad=True)
            return f'<div class="stage" style="margin-top:{mt}px">{tablet(inner, W, H, tw)}</div>'

        if scene == "all_ways_turn":
            inner = screen_turn_all(locale, W, H, ipad=True)
            return f'<div class="stage" style="margin-top:{mt}px">{tablet(inner, W, H, tw)}</div>'

        if scene == "ai_listening":
            inner = screen_ai_listening(locale, W, H, ipad=True)
            return f'<div class="stage" style="margin-top:{mt}px">{tablet(inner, W, H, tw)}</div>'

    else:  # mac (1440 x 900 logical @2x = 2880 x 1800)
        W, H = 1100, 620
        mt = 22

        def mac_win(inner_html, win_w=1100, body_h=620, shift_x=0):
            scale = win_w / W
            pos = f"left:{shift_x}px;" if shift_x else ""
            return (
                f'<div class="mac" style="width:{win_w}px;height:{body_h + 32}px;{pos}">'
                f'<div class="mac-bar"><i style="background:#FF5F57"></i><i style="background:#FEBC2E"></i>'
                f'<i style="background:#28C840"></i><span>PagePilot 3.0</span></div>'
                f'<div class="mac-body" style="height:{body_h}px">'
                f'<div class="scr" style="width:{W}px;height:{H}px;transform:scale({scale})">{inner_html}</div>'
                f'</div></div>'
            )

        if scene == "watch_hero":
            inner = screen_reader(locale, W, H, mac=True, pill_kind="watch", show_themes=False, night=night, watch_clear=True)
            return (
                f'<div class="stage" style="margin-top:{mt}px">'
                f'<div style="position:relative">{mac_win(inner, 1050, 592, -46)}'
                f'<div style="position:absolute;right:-84px;bottom:24px">{watch_html(locale, "mac", 0.90, show_watch_stats)}</div>'
                f'</div></div>'
            )

        if scene == "reader_remote":
            inner = screen_reader(locale, W, H, mac=True, pill_kind="relay", show_themes=True)
            rem = phone(screen_remote(locale, 402, 874), 402, 874, 264)
            return (
                f'<div class="stage" style="margin-top:{mt}px">'
                f'<div style="position:relative">{mac_win(inner, 960, 542, -124)}'
                f'<div style="position:absolute;right:-146px;top:18px">{rem}</div>'
                f'</div></div>'
            )

        if scene == "study_desk":
            return f'<div class="stage" style="margin-top:{mt}px">{mac_win(screen_desk(locale, W, H, mac=True))}</div>'

        if scene == "free_library":
            return f'<div class="stage" style="margin-top:{mt}px">{mac_win(screen_library(locale, W, H, mac=True))}</div>'

        if scene == "local_import":
            return f'<div class="stage" style="margin-top:{mt}px">{mac_win(screen_import(locale, W, H, mac=True))}</div>'

        if scene in ("wall_journal", "quote_postcard"):
            return f'<div class="stage" style="margin-top:{mt}px">{mac_win(screen_journal(locale, W, H, mac=True))}</div>'

        if scene == "stats_desk":
            return f'<div class="stage" style="margin-top:{mt}px">{mac_win(screen_stats(locale, W, H, mac=True))}</div>'

        if scene == "all_ways_turn":
            return f'<div class="stage" style="margin-top:{mt}px">{mac_win(screen_turn_all(locale, W, H, mac=True))}</div>'

        if scene == "ai_listening":
            return f'<div class="stage" style="margin-top:{mt}px">{mac_win(screen_ai_listening(locale, W, H, mac=True))}</div>'

    raise KeyError(f"Unsupported scene {scene!r} for family {fam!r}")


def assert_cn_compliance(locale: str, html_str: str, context: str):
    if locale == "zh-Hans":
        for bad in CN_FORBIDDEN:
            if bad in html_str:
                raise ValueError(f"CHINA COMPLIANCE VIOLATION ({bad!r}) in {context}!")
    for bad_micro in MICRO_FORBIDDEN:
        if bad_micro in html_str:
            raise ValueError(f"REMOVED FEATURE VIOLATION ({bad_micro!r}) in {context}!")


def build_slide_html(
    locale: str,
    device: str,
    scene: str,
    copy_tuple: tuple[str, str, str],
    backdrop_override: tuple[str, str, str, str] | None = None,
    variant: dict | None = None,
) -> str:
    spec = DEVICES[device]
    fam = spec["family"]
    cw, ch = spec["w"] // 2, spec["h"] // 2
    badge, head, sub = copy_tuple

    if backdrop_override:
        bg_src, bg_file, bg_tone, bg_pos = backdrop_override
    else:
        bg_map = BACKDROP_DESKTOP if fam == "mac" else BACKDROP_PORTRAIT
        bg_src, bg_file, bg_tone, bg_pos = bg_map[scene]

    bg_url = backdrop_uri(bg_src, bg_file)
    scrim_cls = "scrim-garden" if bg_tone == "garden" else "scrim-warm"

    css = FRAME_CSS % {
        "song": uri(FONTS / "PagePilotSong.ttf"),
        "literata": uri(FONTS / "Literata-VariableFont_opsz,wght.ttf"),
    }

    if fam == "iphone":
        hdr_pad = "46px 30px 0" if cw <= 625 else "50px 34px 0"
        h_size, s_size, maxw = (48, 20.5, 560) if cw <= 625 else (50, 21.5, 580)
    elif fam == "ipad":
        hdr_pad, h_size, s_size, maxw = "54px 80px 0", 56, 23, 860
    else:
        hdr_pad, h_size, s_size, maxw = "30px 110px 0", 46, 19.5, 1120

    stage_html = build_stage(scene, locale, fam, cw, ch, variant=variant)
    lang = "zh-Hans" if locale == "zh-Hans" else locale.split("-")[0]

    doc = f"""<!DOCTYPE html><html lang="{lang}"><head><meta charset="utf-8"><style>
{css}
html,body{{width:{cw}px;height:{ch}px}}
.canvas{{width:{cw}px;height:{ch}px}}
.headline{{font-size:{h_size}px;max-width:{maxw}px}}
.sub{{font-size:{s_size}px;max-width:{maxw - 20}px}}
.hdr{{padding:{hdr_pad}}}
{SCREEN_CSS}
</style></head><body><div class="canvas">
<div class="bgimg" style="background-image:url({bg_url});background-position:{bg_pos}"></div>
<div class="{scrim_cls}"></div>
<div class="hdr">
  <div class="kicker">{esc(badge)}</div>
  <div class="headline" id="hl">{esc(head)}</div>
  <div class="sub" id="sb">{esc(sub)}</div>
</div>
{stage_html}
</div>
<script>
const hl=document.getElementById('hl');
let fs=parseFloat(getComputedStyle(hl).fontSize);
const lh=()=>parseFloat(getComputedStyle(hl).lineHeight);
while(hl.getBoundingClientRect().height>lh()*2.08&&fs>28){{fs-=1;hl.style.fontSize=fs+'px';}}
const sb=document.getElementById('sb');
let sfs=parseFloat(getComputedStyle(sb).fontSize);
const slh=()=>parseFloat(getComputedStyle(sb).lineHeight);
while(sb.getBoundingClientRect().height>slh()*2.15&&sfs>15){{sfs-=0.5;sb.style.fontSize=sfs+'px';}}
</script></body></html>"""

    assert_cn_compliance(locale, doc, f"store-3.0/{locale}/{device}/{scene}")
    return doc


def render(job):
    html_str, out_path, spec, tmp = job
    cw, ch = spec["w"] // 2, spec["h"] // 2
    name = f"{out_path.parent.parent.name}_{out_path.parent.name}_{out_path.stem}_{abs(hash(str(out_path))) & 0xFFFFF}"
    hf = tmp / f"{name}.html"
    raw = tmp / f"{name}.png"
    hf.write_text(html_str, encoding="utf-8")
    err = ""
    for attempt in range(5):
        prof = tmp / f"prof_{name}_{attempt}"
        prof.mkdir(parents=True, exist_ok=True)
        cmd = [
            CHROME,
            "--headless=new",
            f"--user-data-dir={prof}",
            "--disable-gpu",
            "--hide-scrollbars",
            "--no-sandbox",
            "--no-first-run",
            "--no-default-browser-check",
            "--disable-extensions",
            "--disable-background-networking",
            "--force-device-scale-factor=2",
            f"--window-size={cw},{ch}",
            "--virtual-time-budget=1800",
            f"--screenshot={raw}",
            hf.as_uri(),
        ]
        try:
            r = subprocess.run(cmd, capture_output=True, timeout=120)
            if r.returncode == 0 and raw.exists() and raw.stat().st_size > 10_000:
                break
            err = r.stderr.decode(errors="ignore")[:300]
        finally:
            shutil.rmtree(prof, ignore_errors=True)
        time.sleep(0.8 * (attempt + 1))
    else:
        raise RuntimeError(f"chrome failed {out_path}: {err}")
    im = Image.open(raw).convert("RGB")
    if im.size != (spec["w"], spec["h"]):
        im = im.resize((spec["w"], spec["h"]), Image.Resampling.LANCZOS)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    kw = {"format": "PNG", "optimize": True}
    if SRGB_ICC.exists():
        kw["icc_profile"] = SRGB_ICC.read_bytes()
    im.save(out_path, **kw)
    return str(out_path)


def main():
    global BG_DIR
    ap = argparse.ArgumentParser()
    ap.add_argument("--locales", nargs="*", default=LOCALES)
    ap.add_argument("--devices", nargs="*", default=list(DEVICES))
    ap.add_argument("--slides", nargs="*", default=None, help="Filter by slide number (01..06) or scene key")
    ap.add_argument("--bg-dir", default=str(DEFAULT_BG_DIR))
    ap.add_argument("--out", default=str(OUT_ROOT))
    ap.add_argument("--workers", type=int, default=6)
    a = ap.parse_args()

    BG_DIR = Path(a.bg_dir)
    out_root = Path(a.out)
    tmp = Path(tempfile.mkdtemp(prefix="pp_store3_"))
    try:
        jobs = []
        for loc in a.locales:
            for dev in a.devices:
                for num, scene in slides_for(loc):
                    if a.slides and num not in a.slides and scene not in a.slides:
                        continue
                    copy_tuple = copy_for(loc, scene, dev)
                    html_doc = build_slide_html(loc, dev, scene, copy_tuple)
                    out_file = out_root / loc / dev / f"{num}.png"
                    jobs.append((html_doc, out_file, DEVICES[dev], tmp))
        print(f"Rendering {len(jobs)} Main Store 3.0 screenshots -> {out_root}", flush=True)
        with concurrent.futures.ThreadPoolExecutor(max_workers=a.workers) as ex:
            for i, p in enumerate(ex.map(render, jobs), 1):
                if i % 12 == 0 or i == len(jobs):
                    print(f"  [{i}/{len(jobs)}] {p}", flush=True)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
