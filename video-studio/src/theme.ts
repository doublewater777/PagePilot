import copyJson from "./copy.json";

export const LOCALES = ["zh-Hans", "en-US", "de-DE", "es-ES", "fr-FR"] as const;
export type Locale = (typeof LOCALES)[number];

type Slide = { title: string; subtitle: string };
type Ui = {
  watch_turned: string;
  handsfree_unlock: string;
  remaining_time: string;
  presets: string[];
  dock_actions: string[];
  reader_heading: string;
  reader_p1: string;
  reader_p2: string;
  reader_p3: string;
  reader_highlight: string;
  postcard_kicker: string;
  postcard_quote: string;
  postcard_book: string;
  postcard_author: string;
  books: { title: string; author: string }[];
};
type LocaleCopy = {
  lang: string;
  slides: Record<string, Slide>;
  ui: Ui;
};

export const getCopy = (locale: Locale): LocaleCopy =>
  (copyJson as unknown as Record<string, LocaleCopy>)[locale];

export type VideoCopy = {
  brandBadge: string;
  tapCue: string;
  crownCue: string;
  presetsBadge: string;
  finaleTagline: string;
  ecosystem: string[];
  pageTurnCount: [string, string, string];
};

export const VIDEO_COPY: Record<Locale, VideoCopy> = {
  "zh-Hans": {
    brandBadge: "PAGEPILOT 2.0 · 枕边免触阅读",
    tapCue: "轻点手表翻页",
    crownCue: "旋转数码表冠翻页",
    presetsBadge: "四套护眼纸感",
    finaleTagline: "抬手翻页，专注每一页好书",
    ecosystem: ["iPhone", "iPad", "Mac", "Apple Watch"],
    pageTurnCount: ["~12 分钟 · 42%", "~11 分钟 · 46%", "~10 分钟 · 51%"],
  },
  "en-US": {
    brandBadge: "PAGEPILOT 2.0 · HANDS-FREE READING",
    tapCue: "Tap Watch to turn",
    crownCue: "Roll Digital Crown",
    presetsBadge: "FOUR PAPER PRESETS",
    finaleTagline: "Hands-free reading, crafted like paper.",
    ecosystem: ["iPhone", "iPad", "Mac", "Apple Watch"],
    pageTurnCount: ["~12 min left · 42%", "~11 min left · 46%", "~10 min left · 51%"],
  },
  "de-DE": {
    brandBadge: "PAGEPILOT 2.0 · FREIHÄNDIG LESEN",
    tapCue: "Tippen zum Umblättern",
    crownCue: "Digital Crown drehen",
    presetsBadge: "VIER PAPIER-THEMEN",
    finaleTagline: "Freihändig lesen, so ruhig wie Papier.",
    ecosystem: ["iPhone", "iPad", "Mac", "Apple Watch"],
    pageTurnCount: ["~12 Min. · 42 %", "~11 Min. · 46 %", "~10 Min. · 51 %"],
  },
  "es-ES": {
    brandBadge: "PAGEPILOT 2.0 · LECTURA SIN TOCAR",
    tapCue: "Toca el Watch para pasar",
    crownCue: "Gira la Digital Crown",
    presetsBadge: "CUATRO ESTILOS DE PAPEL",
    finaleTagline: "Lee sin tocar, con la calma del papel.",
    ecosystem: ["iPhone", "iPad", "Mac", "Apple Watch"],
    pageTurnCount: ["~12 min · 42 %", "~11 min · 46 %", "~10 min · 51 %"],
  },
  "fr-FR": {
    brandBadge: "PAGEPILOT 2.0 · LECTURE MAINS LIBRES",
    tapCue: "Touchez la Watch",
    crownCue: "Tournez la Digital Crown",
    presetsBadge: "QUATRE PAPIERS SUR MESURE",
    finaleTagline: "Lisez les mains libres, l’âme du papier.",
    ecosystem: ["iPhone", "iPad", "Mac", "Apple Watch"],
    pageTurnCount: ["~12 min · 42 %", "~11 min · 46 %", "~10 min · 51 %"],
  },
};

export const SANS =
  '-apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "Hiragino Sans GB", "Helvetica Neue", sans-serif';
export const SERIF =
  '"New York", "Songti SC", "STSong", "Iowan Old Style", Georgia, serif';

export type PresetName = "paper" | "sepia" | "eink" | "midnight";

export const PRESET_ORDER: PresetName[] = ["paper", "sepia", "eink", "midnight"];

export type ReaderColors = {
  bg: string;
  ink: string;
  muted: string;
  highlight: string;
  chrome: string;
  dockBg: string;
  dockBorder: string;
  pillBg: string;
  pillText: string;
};

export const PRESETS: Record<PresetName, ReaderColors> = {
  paper: {
    bg: "#FBFAF6",
    ink: "#232323",
    muted: "#84847E",
    highlight: "rgba(96, 186, 166, 0.34)",
    chrome: "rgba(0,0,0,0.06)",
    dockBg: "rgba(255,255,255,0.90)",
    dockBorder: "rgba(0,0,0,0.09)",
    pillBg: "rgba(0,0,0,0.055)",
    pillText: "#363636",
  },
  sepia: {
    bg: "#F3E9D4",
    ink: "#3C2F22",
    muted: "#95836B",
    highlight: "rgba(102, 178, 152, 0.36)",
    chrome: "rgba(65,45,15,0.09)",
    dockBg: "rgba(250,243,228,0.92)",
    dockBorder: "rgba(90,65,30,0.13)",
    pillBg: "rgba(90,65,30,0.08)",
    pillText: "#4A3A28",
  },
  eink: {
    bg: "#E6E6E1",
    ink: "#151515",
    muted: "#70706B",
    highlight: "rgba(0,0,0,0.11)",
    chrome: "rgba(0,0,0,0.09)",
    dockBg: "rgba(238,238,233,0.94)",
    dockBorder: "rgba(0,0,0,0.14)",
    pillBg: "rgba(0,0,0,0.07)",
    pillText: "#1E1E1E",
  },
  midnight: {
    bg: "#13161E",
    ink: "#DDD6C7",
    muted: "#767B8C",
    highlight: "rgba(78, 154, 218, 0.30)",
    chrome: "rgba(255,255,255,0.09)",
    dockBg: "rgba(26,30,40,0.92)",
    dockBorder: "rgba(255,255,255,0.12)",
    pillBg: "rgba(255,255,255,0.08)",
    pillText: "#D4CFC2",
  },
};

export const ACCENT = "#3B74F0";
export const TEAL = "#1F9A8B";
export const TEAL_LIGHT = "#5CD8C7";
