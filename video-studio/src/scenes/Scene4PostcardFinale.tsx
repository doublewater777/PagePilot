import React from "react";
import { Video } from "@remotion/media";
import {
  AbsoluteFill,
  Easing,
  Img,
  interpolate,
  staticFile,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import { Postcard } from "../components/Postcard";
import { getCopy, Locale, SANS, TEAL_LIGHT, VIDEO_COPY } from "../theme";

export const Scene4PostcardFinale: React.FC<{ readonly locale: Locale }> = ({
  locale,
}) => {
  const frame = useCurrentFrame();
  const { fps, durationInFrames } = useVideoConfig();
  const copy = getCopy(locale);
  const vcopy = VIDEO_COPY[locale];
  const postcardSlide = copy.slides["04_journal_postcard"];
  const isCjk = locale === "zh-Hans";

  // Bookend footage: her peaceful closing smile from clip6 (4.9s -> 7.9s slow-mo)
  const bgScale = interpolate(frame, [0, durationInFrames], [1.03, 1.075], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
  });

  // Postcard crisp spring-like arrival
  const cardIn = interpolate(frame, [0, 26], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.16, 1, 0.3, 1),
  });

  // Brand lockup staggered arrival
  const brandIn = interpolate(frame, [8, 34], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.16, 1, 0.3, 1),
  });

  const floatY = Math.sin((frame / 44) * Math.PI) * 6;

  return (
    <AbsoluteFill style={{ backgroundColor: "#0B0F1A", overflow: "hidden" }}>
      {/* Warm bookend footage softly defocused for shallow-DOF Apple keynote slate */}
      <div
        style={{
          position: "absolute",
          left: -24,
          top: 0,
          width: 2276,
          height: 1280,
          scale: `${bgScale}`,
          transformOrigin: "44% 50%",
          filter: "blur(7px) saturate(1.08)",
        }}
      >
        <Video
          src={staticFile("veo/clip6_Woman_reading_tablet_in_bed.mp4")}
          trimBefore={Math.round(4.9 * fps)}
          playbackRate={0.66}
          muted
          style={{ width: "100%", height: "100%" }}
          objectFit="cover"
        />
      </div>

      {/* Rich midnight-amber studio vignette: lets warm human glow breathe while hero elements command focus */}
      <AbsoluteFill
        style={{
          background:
            "radial-gradient(ellipse 95% 88% at 50% 45%, rgba(12,17,30,0.58) 0%, rgba(9,13,24,0.82) 65%, rgba(7,10,18,0.92) 100%)",
        }}
      />
      {/* Subtle warm editorial halo behind postcard */}
      <div
        style={{
          position: "absolute",
          left: 110,
          top: 170,
          width: 680,
          height: 760,
          borderRadius: "50%",
          background:
            "radial-gradient(circle, rgba(240,196,130,0.16) 0%, rgba(240,196,130,0) 70%)",
          pointerEvents: "none",
        }}
      />

      {/* Left: Tactile Warm-Paper Quote Postcard */}
      <Postcard
        locale={locale}
        width={650}
        style={{
          left: 112,
          top: 230,
          opacity: cardIn,
          translate: `${(1 - cardIn) * -46}px ${floatY + (1 - cardIn) * 20}px`,
          rotate: `${-2.8 + (1 - cardIn) * -2.2}deg`,
          scale: `${0.94 + 0.06 * cardIn}`,
        }}
      />

      {/* Right: Iconic PagePilot 2.0 Brand Finale Lockup */}
      <div
        style={{
          position: "absolute",
          left: 870,
          right: 92,
          top: 0,
          bottom: 0,
          display: "flex",
          flexDirection: "column",
          justifyContent: "center",
          alignItems: "flex-start",
          opacity: brandIn,
          translate: `0px ${(1 - brandIn) * 24}px`,
        }}
      >
        {/* App Icon + Wordmark Row */}
        <div style={{ display: "flex", alignItems: "center", gap: 30 }}>
          {/* Authentic PagePilot App Icon clipped to clean Apple squircle */}
          <div
            style={{
              width: 136,
              height: 136,
              borderRadius: 32,
              overflow: "hidden",
              boxShadow:
                "0 24px 60px rgba(24, 62, 168, 0.48), 0 8px 20px rgba(0,0,0,0.45), inset 0 0 0 1.5px rgba(255,255,255,0.22)",
              backgroundColor: "#142A73",
              flexShrink: 0,
            }}
          >
            <Img
              src={staticFile("art/app-icon.png")}
              style={{
                width: "100%",
                height: "100%",
                objectFit: "cover",
                scale: "1.06",
              }}
            />
          </div>

          <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
            <div style={{ display: "flex", alignItems: "center", gap: 18 }}>
              <span
                style={{
                  fontFamily: SANS,
                  fontSize: 82,
                  fontWeight: 780,
                  letterSpacing: -2.4,
                  color: "#FFFFFF",
                  lineHeight: 1,
                }}
              >
                PagePilot
              </span>
              <span
                style={{
                  padding: "8px 18px",
                  borderRadius: 999,
                  backgroundColor: "rgba(92, 216, 199, 0.18)",
                  border: "1.5px solid rgba(92, 216, 199, 0.45)",
                  fontFamily: SANS,
                  fontSize: 28,
                  fontWeight: 720,
                  color: TEAL_LIGHT,
                  lineHeight: 1,
                }}
              >
                2.0
              </span>
            </div>

            <span
              style={{
                fontFamily: SANS,
                fontSize: 24,
                fontWeight: 600,
                color: "rgba(218, 226, 240, 0.78)",
                letterSpacing: 0.4,
              }}
            >
              {postcardSlide.title}
            </span>
          </div>
        </div>

        {/* Hero Finale Tagline */}
        <h2
          style={{
            margin: "42px 0 0",
            fontFamily: SANS,
            fontSize: isCjk ? 56 : 52,
            fontWeight: 680,
            lineHeight: 1.24,
            letterSpacing: isCjk ? -0.3 : -1.2,
            color: "#F6F2EA",
            maxWidth: 880,
            textShadow: "0 10px 30px rgba(0,0,0,0.45)",
          }}
        >
          {vcopy.finaleTagline}
        </h2>

        {/* Native Apple Ecosystem Strip */}
        <div
          style={{
            marginTop: 44,
            display: "flex",
            flexWrap: "wrap",
            gap: 14,
          }}
        >
          {vcopy.ecosystem.map((device) => (
            <div
              key={device}
              style={{
                padding: "13px 24px",
                borderRadius: 999,
                backgroundColor: "rgba(255,255,255,0.09)",
                border: "1.5px solid rgba(255,255,255,0.18)",
                fontFamily: SANS,
                fontSize: 23,
                fontWeight: 620,
                color: "rgba(255,255,255,0.92)",
                letterSpacing: 0.2,
              }}
            >
              {device}
            </div>
          ))}
        </div>
      </div>
    </AbsoluteFill>
  );
};
