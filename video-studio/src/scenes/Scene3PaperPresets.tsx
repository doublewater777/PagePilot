import React from "react";
import { Video } from "@remotion/media";
import {
  AbsoluteFill,
  Easing,
  interpolate,
  interpolateColors,
  staticFile,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import { ReaderCard } from "../components/ReaderCard";
import {
  getCopy,
  Locale,
  PRESET_ORDER,
  PRESETS,
  ReaderColors,
  SANS,
  TEAL_LIGHT,
  VIDEO_COPY,
} from "../theme";

const lerpColorKey = (
  t: number,
  key: keyof ReaderColors
): string => {
  return interpolateColors(
    t,
    [0, 1, 2, 3],
    PRESET_ORDER.map((name) => PRESETS[name][key])
  );
};

export const Scene3PaperPresets: React.FC<{ readonly locale: Locale }> = ({
  locale,
}) => {
  const frame = useCurrentFrame();
  const { durationInFrames } = useVideoConfig();
  const copy = getCopy(locale);
  const vcopy = VIDEO_COPY[locale];
  const slide = copy.slides["03_paper_presets"];
  const isCjk = locale === "zh-Hans";

  // Smooth step-and-hold progression across 4 paper presets over 135 frames (4.5s)
  const step1 = interpolate(frame, [28, 39], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.22, 1, 0.36, 1),
  });
  const step2 = interpolate(frame, [62, 73], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.22, 1, 0.36, 1),
  });
  const step3 = interpolate(frame, [96, 108], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.22, 1, 0.36, 1),
  });
  const activePreset = step1 + step2 + step3;

  const colors: ReaderColors = {
    bg: lerpColorKey(activePreset, "bg"),
    ink: lerpColorKey(activePreset, "ink"),
    muted: lerpColorKey(activePreset, "muted"),
    highlight: lerpColorKey(activePreset, "highlight"),
    chrome: lerpColorKey(activePreset, "chrome"),
    dockBg: lerpColorKey(activePreset, "dockBg"),
    dockBorder: lerpColorKey(activePreset, "dockBorder"),
    pillBg: lerpColorKey(activePreset, "pillBg"),
    pillText: lerpColorKey(activePreset, "pillText"),
  };

  // Ambient world shifts from bright golden morning -> warm amber afternoon -> crisp twilight -> serene midnight
  const ambientTint = interpolateColors(
    activePreset,
    [0, 1, 2, 3],
    [
      "rgba(24, 30, 42, 0.14)",
      "rgba(48, 30, 12, 0.30)",
      "rgba(20, 26, 36, 0.44)",
      "rgba(8, 12, 26, 0.76)",
    ]
  );

  const bgScale = interpolate(frame, [0, durationInFrames], [1.08, 1.13], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
  });

  const uiEnter = interpolate(frame, [0, 22], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.16, 1, 0.3, 1),
  });

  const floatY = Math.sin((frame / 42) * Math.PI) * 5;

  return (
    <AbsoluteFill style={{ backgroundColor: "#10141F", overflow: "hidden" }}>
      {/* Sunlit morning coffee reading footage (0.0s -> 2.7s slow-mo) */}
      <div
        style={{
          position: "absolute",
          left: -405,
          top: 0,
          width: 2276,
          height: 1280,
          scale: `${bgScale}`,
          transformOrigin: "44% 42%",
        }}
      >
        <Video
          src={staticFile("veo/clip2_Man_reading_tablet_holding_coffee.mp4")}
          playbackRate={0.6}
          muted
          style={{ width: "100%", height: "100%" }}
          objectFit="cover"
        />
      </div>

      {/* Day-to-night ambient color-grade layer synced to active paper preset */}
      <AbsoluteFill style={{ backgroundColor: ambientTint }} />

      {/* Bottom-left & right gradient scrims for ultra-legible editorial copy and floating tablet */}
      <AbsoluteFill
        style={{
          background:
            "linear-gradient(180deg, rgba(10,14,24,0.08) 0%, rgba(10,14,24,0.12) 48%, rgba(10,14,24,0.82) 82%, rgba(10,14,24,0.92) 100%)",
        }}
      />
      <AbsoluteFill
        style={{
          background:
            "linear-gradient(90deg, rgba(10,14,24,0.18) 0%, rgba(10,14,24,0.10) 46%, rgba(10,14,24,0.58) 72%, rgba(10,14,24,0.74) 100%)",
        }}
      />

      {/* Bottom-Left Editorial Copy (leaves sunlit window & reader face completely clear!) */}
      <div
        style={{
          position: "absolute",
          left: 88,
          bottom: 88,
          width: 820,
          display: "flex",
          flexDirection: "column",
          alignItems: "flex-start",
          opacity: uiEnter,
          translate: `0px ${(1 - uiEnter) * 20}px`,
        }}
      >
        <div
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 10,
            padding: "10px 20px",
            borderRadius: 999,
            backgroundColor: "rgba(16, 20, 32, 0.65)",
            border: "1.5px solid rgba(255,255,255,0.22)",
            marginBottom: 22,
          }}
        >
          <span
            style={{
              width: 9,
              height: 9,
              borderRadius: 5,
              backgroundColor: TEAL_LIGHT,
            }}
          />
          <span
            style={{
              fontFamily: SANS,
              fontSize: 19,
              fontWeight: 700,
              letterSpacing: isCjk ? 2 : 1.5,
              color: "rgba(255,255,255,0.92)",
            }}
          >
            {vcopy.presetsBadge}
          </span>
        </div>

        <h2
          style={{
            margin: 0,
            fontFamily: SANS,
            fontSize: isCjk ? 76 : 68,
            fontWeight: 760,
            lineHeight: isCjk ? 1.16 : 1.08,
            letterSpacing: isCjk ? -0.5 : -1.8,
            color: "#FFFFFF",
            textShadow: "0 12px 32px rgba(0,0,0,0.5)",
          }}
        >
          {slide.title}
        </h2>

        <p
          style={{
            margin: "18px 0 0",
            fontFamily: SANS,
            fontSize: isCjk ? 30 : 28,
            fontWeight: 480,
            lineHeight: 1.44,
            color: "rgba(240, 236, 228, 0.88)",
            maxWidth: 760,
            textShadow: "0 6px 20px rgba(0,0,0,0.55)",
            textWrap: "balance",
          }}
        >
          {slide.subtitle}
        </p>
      </div>

      {/* Right Hero ReaderCard with live Floating Style Dock cycling all 4 presets */}
      <ReaderCard
        locale={locale}
        colors={colors}
        turnCount={0}
        pill={0}
        progress={0.42}
        showStyleDock
        activePreset={activePreset}
        width={850}
        height={1040}
        style={{
          right: 84,
          top: 120,
          opacity: uiEnter,
          translate: `${(1 - uiEnter) * 42}px ${floatY}px`,
          scale: `${0.96 + 0.04 * uiEnter}`,
        }}
      />
    </AbsoluteFill>
  );
};
