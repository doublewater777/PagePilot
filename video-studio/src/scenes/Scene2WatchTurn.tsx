import React from "react";
import { Video } from "@remotion/media";
import {
  AbsoluteFill,
  Easing,
  interpolate,
  staticFile,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import { ReaderCard } from "../components/ReaderCard";
import { Watch } from "../components/Watch";
import {
  ACCENT,
  Locale,
  PRESETS,
  SANS,
  TEAL_LIGHT,
  VIDEO_COPY,
} from "../theme";

export const Scene2WatchTurn: React.FC<{ readonly locale: Locale }> = ({
  locale,
}) => {
  const frame = useCurrentFrame();
  const { fps, durationInFrames } = useVideoConfig();
  const vcopy = VIDEO_COPY[locale];

  // Veo clip4 trimmed at 0.7s (21 frames @ 30fps):
  //   frame 39 (2.0s in source) -> real index finger taps Watch screen
  //   frame 102 (4.1s in source) -> real fingers roll Digital Crown
  const bgScale = interpolate(frame, [0, durationInFrames], [1.01, 1.06], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
  });

  // Entrance for ReaderCard + Watch HUD
  const uiEnter = interpolate(frame, [0, 22], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.16, 1, 0.3, 1),
  });

  // --- BEAT 1: Watch Tap at frame 39 ---
  const tapPress =
    frame >= 37 && frame <= 48
      ? Math.sin(((frame - 37) / 11) * Math.PI)
      : 0;
  const tapRipple =
    frame >= 38 && frame <= 62
      ? interpolate(frame, [38, 62], [0, 1], {
          extrapolateLeft: "clamp",
          extrapolateRight: "clamp",
          easing: Easing.out(Easing.cubic),
        })
      : -1;
  const signal1 =
    frame >= 39 && frame <= 66
      ? interpolate(frame, [39, 66], [0, 1], {
          extrapolateLeft: "clamp",
          extrapolateRight: "clamp",
        })
      : -1;
  const turn1 = interpolate(frame, [41, 71], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.32, 0.04, 0.18, 1),
  });

  // --- BEAT 2: Digital Crown roll at frame 96..136 ---
  const crownOffset = interpolate(frame, [96, 134], [0, 56], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.25, 0.1, 0.25, 1),
  });
  const crownGlow =
    frame >= 94 && frame <= 138
      ? Math.sin(((frame - 94) / 44) * Math.PI)
      : 0;
  const signal2 =
    frame >= 102 && frame <= 130
      ? interpolate(frame, [102, 130], [0, 1], {
          extrapolateLeft: "clamp",
          extrapolateRight: "clamp",
        })
      : -1;
  const turn2 = interpolate(frame, [104, 136], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.32, 0.04, 0.18, 1),
  });

  const turnCount = turn1 + turn2;
  const activeSignal = signal2 >= 0 ? signal2 : signal1;

  // "Page turned via Watch" pill pulses cleanly on BOTH turns
  const pill1 =
    frame >= 44 && frame <= 92
      ? interpolate(frame, [44, 52, 82, 92], [0, 1, 1, 0], {
          extrapolateLeft: "clamp",
          extrapolateRight: "clamp",
        })
      : 0;
  const pill2 =
    frame >= 106 && frame <= 168
      ? interpolate(frame, [106, 114, 154, 168], [0, 1, 1, 0], {
          extrapolateLeft: "clamp",
          extrapolateRight: "clamp",
        })
      : 0;
  const pill = Math.max(pill1, pill2);

  // Reading progress updates smoothly with each page turn
  const progress = 0.42 + 0.04 * turn1 + 0.05 * turn2;
  const statusRight =
    turn2 > 0.55
      ? vcopy.pageTurnCount[2]
      : turn1 > 0.55
        ? vcopy.pageTurnCount[1]
        : vcopy.pageTurnCount[0];

  // Top-left live gesture cue pill switches from Tap -> Digital Crown
  const showCrownCue = frame >= 90;
  const cueHighlight = showCrownCue
    ? interpolate(frame, [90, 102, 146, 162], [0.4, 1, 1, 0.55], {
        extrapolateLeft: "clamp",
        extrapolateRight: "clamp",
      })
    : interpolate(frame, [30, 42, 74, 86], [0.45, 1, 1, 0.45], {
        extrapolateLeft: "clamp",
        extrapolateRight: "clamp",
      });

  // Gentle organic hover for floating hardware
  const floatY = Math.sin((frame / 45) * Math.PI) * 5;

  return (
    <AbsoluteFill style={{ backgroundColor: "#0A0D16", overflow: "hidden" }}>
      {/* Macro Watch tap + Digital Crown live footage, shifted to frame wrist in lower-left */}
      <div
        style={{
          position: "absolute",
          left: -260,
          top: 0,
          width: 2276,
          height: 1280,
          scale: `${bgScale}`,
          transformOrigin: "36% 62%",
        }}
      >
        <Video
          src={staticFile("veo/clip4_Woman_tapping_smartwatch_screen.mp4")}
          trimBefore={Math.round(0.7 * fps)}
          playbackRate={1}
          muted
          style={{ width: "100%", height: "100%" }}
          objectFit="cover"
        />
      </div>

      {/* Subtle cinema scrim: keeps real hand & Watch vibrant on left, cradles floating Reader on right */}
      <AbsoluteFill
        style={{
          background:
            "linear-gradient(95deg, rgba(10,13,22,0.14) 0%, rgba(10,13,22,0.20) 42%, rgba(10,13,22,0.72) 64%, rgba(10,13,22,0.86) 100%)",
        }}
      />
      <AbsoluteFill
        style={{
          background:
            "linear-gradient(180deg, rgba(10,13,22,0.45) 0%, rgba(10,13,22,0.0) 32%, rgba(10,13,22,0.0) 75%, rgba(10,13,22,0.38) 100%)",
        }}
      />

      {/* Top-Left Live Gesture Indicator Pill (sits in clean bokeh above wrist) */}
      <div
        style={{
          position: "absolute",
          left: 88,
          top: 86,
          display: "flex",
          flexDirection: "column",
          gap: 16,
          opacity: uiEnter,
          translate: `0px ${(1 - uiEnter) * 16}px`,
        }}
      >
        <div
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 14,
            padding: "16px 28px",
            borderRadius: 999,
            backgroundColor: "rgba(16, 20, 32, 0.72)",
            border: `1.5px solid ${showCrownCue ? "rgba(92,216,199,0.55)" : "rgba(59,116,240,0.58)"}`,
            boxShadow: `0 18px 44px rgba(0,0,0,0.45), 0 0 ${26 * cueHighlight}px ${showCrownCue ? "rgba(92,216,199,0.28)" : "rgba(59,116,240,0.32)"}`,
          }}
        >
          <span
            style={{
              width: 14,
              height: 14,
              borderRadius: 7,
              backgroundColor: showCrownCue ? TEAL_LIGHT : ACCENT,
              boxShadow: `0 0 14px ${showCrownCue ? TEAL_LIGHT : ACCENT}`,
            }}
          />
          <span
            style={{
              fontFamily: SANS,
              fontSize: 28,
              fontWeight: 680,
              color: "#FFFFFF",
              letterSpacing: -0.2,
            }}
          >
            {showCrownCue ? vcopy.crownCue : vcopy.tapCue}
          </span>
        </div>

        {/* Two-step progress dots */}
        <div style={{ display: "flex", gap: 10, paddingLeft: 12 }}>
          <div
            style={{
              height: 6,
              width: showCrownCue ? 24 : 54,
              borderRadius: 3,
              backgroundColor: showCrownCue
                ? "rgba(255,255,255,0.32)"
                : ACCENT,
            }}
          />
          <div
            style={{
              height: 6,
              width: showCrownCue ? 54 : 24,
              borderRadius: 3,
              backgroundColor: showCrownCue
                ? TEAL_LIGHT
                : "rgba(255,255,255,0.32)",
            }}
          />
        </div>
      </div>

      {/* Right-Side Live 3D Page-Turning ReaderCard (Sepia Bedside Mode) */}
      <ReaderCard
        locale={locale}
        colors={PRESETS.sepia}
        turnCount={turnCount}
        pill={pill}
        progress={progress}
        statusRight={statusRight}
        showBedsideLock
        width={820}
        height={1020}
        style={{
          right: 92,
          top: 130,
          opacity: uiEnter,
          translate: `${(1 - uiEnter) * 44}px ${floatY}px`,
          scale: `${0.96 + 0.04 * uiEnter}`,
        }}
      />

      {/* Overlapping Live Apple Watch HUD synced with real finger tap & crown rotation */}
      <Watch
        locale={locale}
        screenWidth={174}
        tap={tapRipple}
        press={tapPress}
        crown={crownOffset}
        crownGlow={crownGlow}
        signal={activeSignal}
        style={{
          left: 804,
          bottom: 112,
          opacity: uiEnter,
          translate: `0px ${(1 - uiEnter) * 26 - floatY * 0.6}px`,
          rotate: "-4deg",
        }}
      />
    </AbsoluteFill>
  );
};
