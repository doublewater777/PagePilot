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
import { getCopy, Locale, SANS, TEAL_LIGHT, VIDEO_COPY } from "../theme";

export type SceneProps = {
  readonly locale: Locale;
};

export const Scene1BedsideHero: React.FC<SceneProps> = ({ locale }) => {
  const frame = useCurrentFrame();
  const { durationInFrames } = useVideoConfig();
  const copy = getCopy(locale);
  const vcopy = VIDEO_COPY[locale];
  const slide = copy.slides["01_handsfree_watch"];
  const isCjk = locale === "zh-Hans";

  // Subtle slow cinema push-in across 4.5s
  const bgScale = interpolate(frame, [0, durationInFrames], [1.02, 1.075], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
  });

  // Frame 0 is ALREADY fully legible for App Store poster frame; subtle organic settle
  const textDriftY = interpolate(frame, [0, 32], [8, 0], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.16, 1, 0.3, 1),
  });

  // Live Watch toast pill gently animates in at t = 1.1s (frame 33); hidden at frame 0 for clean poster frame
  const toastIn = interpolate(frame, [32, 52], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.16, 1, 0.3, 1),
  });

  // Gentle pulse on the teal live indicator dot
  const dotPulse = 0.72 + 0.28 * Math.sin((frame / 18) * Math.PI);

  return (
    <AbsoluteFill style={{ backgroundColor: "#0B0F19", overflow: "hidden" }}>
      {/* Full-bleed Veo bedside reading footage (0.0s -> 2.8s slow-mo) */}
      <div
        style={{
          position: "absolute",
          left: -120,
          top: 0,
          width: 2276,
          height: 1280,
          scale: `${bgScale}`,
          transformOrigin: "34% 48%",
        }}
      >
        <Video
          src={staticFile("veo/clip6_Woman_reading_tablet_in_bed.mp4")}
          playbackRate={0.62}
          muted
          style={{ width: "100%", height: "100%" }}
          objectFit="cover"
        />
      </div>

      {/* Directional editorial scrim: preserves warm lamp & woman on left, deepens right for crisp type */}
      <AbsoluteFill
        style={{
          background:
            "linear-gradient(95deg, rgba(10,14,24,0.04) 0%, rgba(10,14,24,0.14) 44%, rgba(10,14,24,0.78) 68%, rgba(10,14,24,0.94) 100%)",
        }}
      />
      {/* Subtle cinematic top & bottom vignette */}
      <AbsoluteFill
        style={{
          background:
            "radial-gradient(ellipse 88% 82% at 34% 48%, rgba(0,0,0,0) 45%, rgba(8,11,20,0.52) 100%)",
        }}
      />

      {/* Right editorial hero lockup */}
      <div
        style={{
          position: "absolute",
          right: 76,
          top: 0,
          bottom: 0,
          width: 725,
          display: "flex",
          flexDirection: "column",
          justifyContent: "center",
          alignItems: "flex-start",
          translate: `0px ${textDriftY}px`,
        }}
      >
        {/* Luminous Eyebrow Pill */}
        <div
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 12,
            padding: "11px 22px",
            borderRadius: 999,
            backgroundColor: "rgba(255,255,255,0.10)",
            border: "1.5px solid rgba(255,255,255,0.18)",
            boxShadow: "0 12px 32px rgba(0,0,0,0.28)",
            marginBottom: 32,
          }}
        >
          <span
            style={{
              width: 10,
              height: 10,
              borderRadius: 5,
              backgroundColor: TEAL_LIGHT,
              opacity: dotPulse,
              boxShadow: `0 0 12px ${TEAL_LIGHT}`,
            }}
          />
          <span
            style={{
              fontFamily: SANS,
              fontSize: 21,
              fontWeight: 700,
              letterSpacing: isCjk ? 2.2 : 1.6,
              color: "rgba(246, 242, 234, 0.92)",
            }}
          >
            {vcopy.brandBadge}
          </span>
        </div>

        {/* Main Display Headline */}
        <h1
          style={{
            margin: 0,
            fontFamily: SANS,
            fontSize: isCjk ? 80 : 76,
            fontWeight: 760,
            lineHeight: isCjk ? 1.18 : 1.07,
            letterSpacing: isCjk ? -0.5 : -2.0,
            color: "#FFFFFF",
            textShadow: "0 14px 40px rgba(0,0,0,0.45)",
            textWrap: "balance",
          }}
        >
          {slide.title.replace(/-/g, "\u2011")}
        </h1>

        {/* Concise Subtitle */}
        <p
          style={{
            margin: "26px 0 0",
            fontFamily: SANS,
            fontSize: isCjk ? 32 : 31,
            fontWeight: 480,
            lineHeight: 1.46,
            color: "rgba(238, 232, 222, 0.88)",
            maxWidth: 700,
            textShadow: "0 6px 22px rgba(0,0,0,0.45)",
            textWrap: "balance",
          }}
        >
          {slide.subtitle}
        </p>

        {/* Subtle Live Watch Status Chip */}
        <div
          style={{
            marginTop: 44,
            opacity: toastIn,
            translate: `0px ${(1 - toastIn) * 20}px`,
            display: "inline-flex",
            alignItems: "center",
            gap: 14,
            padding: "16px 28px",
            borderRadius: 999,
            backgroundColor: "rgba(31, 154, 139, 0.20)",
            border: "1.5px solid rgba(92, 216, 199, 0.44)",
            boxShadow: "0 16px 40px rgba(0,0,0,0.34)",
          }}
        >
          <span
            style={{
              width: 12,
              height: 12,
              borderRadius: 6,
              backgroundColor: TEAL_LIGHT,
              boxShadow: `0 0 14px ${TEAL_LIGHT}`,
            }}
          />
          <span
            style={{
              fontFamily: SANS,
              fontSize: 24,
              fontWeight: 640,
              color: "#E8FAF7",
            }}
          >
            {copy.ui.watch_turned}
          </span>
        </div>
      </div>
    </AbsoluteFill>
  );
};
