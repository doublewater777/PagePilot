import React from "react";
import { Img, staticFile } from "remotion";
import { Locale, TEAL_LIGHT } from "../theme";

type WatchProps = {
  locale: Locale;
  /** Screen width in px; height follows the 416x496 source ratio */
  screenWidth: number;
  /** 0..1 ripple progress on the Next button, <0 hides it */
  tap: number;
  /** 0..1 press amount for the Next button */
  press: number;
  /** px offset for scrolling Digital Crown ridges */
  crown?: number;
  /** 0..1 glowing rim around the Digital Crown when turning */
  crownGlow?: number;
  /** 0..1 wireless signal wave pulse toward the reader, <0 hides it */
  signal?: number;
  style?: React.CSSProperties;
};

export const Watch: React.FC<WatchProps> = ({
  locale,
  screenWidth,
  tap,
  press,
  crown = 0,
  crownGlow = 0,
  signal = -1,
  style,
}) => {
  const ratio = 496 / 416;
  const sw = screenWidth;
  const sh = sw * ratio;
  const pad = sw * 0.085;
  const caseW = sw + pad * 2;
  const caseH = sh + pad * 2;
  // Next button center in source pixels: (208, 332)
  const nextX = (208 / 416) * sw;
  const nextY = (332 / 496) * sh;

  return (
    <div
      style={{
        position: "absolute",
        width: caseW,
        height: caseH,
        ...style,
      }}
    >
      {/* Animated wireless signal arcs radiating right/up toward the Reader */}
      {signal >= 0 && signal <= 1 ? (
        <svg
          width={caseW * 0.9}
          height={caseH * 0.9}
          viewBox="0 0 120 120"
          fill="none"
          style={{
            position: "absolute",
            right: -caseW * 0.42,
            top: caseH * 0.08,
            pointerEvents: "none",
            overflow: "visible",
          }}
        >
          {[0, 0.22, 0.44].map((delay, i) => {
            const p = Math.max(0, Math.min(1, (signal - delay) / 0.56));
            const op = p > 0 && p < 1 ? Math.sin(Math.PI * p) * 0.85 : 0;
            const r = 24 + p * 56;
            return (
              <path
                key={i}
                d={`M ${18 + r * 0.45} ${60 - r * 0.55} A ${r} ${r} 0 0 1 ${18 + r * 0.45} ${60 + r * 0.55}`}
                stroke={TEAL_LIGHT}
                strokeWidth={3.5 - i * 0.5}
                strokeLinecap="round"
                opacity={op}
              />
            );
          })}
        </svg>
      ) : null}

      {/* Digital Crown with tactile ridge scroll & subtle glow */}
      <div
        style={{
          position: "absolute",
          right: -sw * 0.062,
          top: caseH * 0.21,
          width: sw * 0.088,
          height: caseH * 0.18,
          borderRadius: sw * 0.03,
          background:
            "repeating-linear-gradient(0deg, #525764 0px, #525764 3px, #252830 3px, #252830 6px)",
          backgroundPositionY: `${crown}px`,
          boxShadow:
            crownGlow > 0.01
              ? `0 0 ${22 * crownGlow}px rgba(92,216,199,${0.95 * crownGlow}), inset 0 0 0 1.5px rgba(92,216,199,${0.7 * crownGlow})`
              : "inset 0 0 0 1.5px rgba(255,255,255,0.16)",
        }}
      />
      {/* Side button */}
      <div
        style={{
          position: "absolute",
          right: -sw * 0.032,
          top: caseH * 0.49,
          width: sw * 0.052,
          height: caseH * 0.22,
          borderRadius: sw * 0.024,
          backgroundColor: "#292C34",
        }}
      />

      {/* Titanium / Midnight Watch Case */}
      <div
        style={{
          position: "absolute",
          inset: 0,
          borderRadius: sw * 0.31,
          background:
            "linear-gradient(150deg, #565B68 0%, #1C1E25 46%, #343842 100%)",
          boxShadow:
            "0 40px 90px rgba(0,0,0,0.68), 0 12px 26px rgba(0,0,0,0.45), inset 0 1.5px 0 rgba(255,255,255,0.22), inset 0 0 0 2px rgba(255,255,255,0.10)",
        }}
      />
      {/* Inner black bezel */}
      <div
        style={{
          position: "absolute",
          left: pad * 0.52,
          top: pad * 0.52,
          right: pad * 0.52,
          bottom: pad * 0.52,
          borderRadius: sw * 0.255,
          backgroundColor: "#000",
        }}
      />

      {/* OLED Screen */}
      <div
        style={{
          position: "absolute",
          left: pad,
          top: pad,
          width: sw,
          height: sh,
          borderRadius: sw * 0.205,
          overflow: "hidden",
          backgroundColor: "#000",
        }}
      >
        <Img
          src={staticFile(`watch/${locale}/02_turn_page.png`)}
          style={{ width: sw, height: sh, display: "block" }}
        />

        {/* Press highlight on Next button */}
        {press > 0.01 ? (
          <div
            style={{
              position: "absolute",
              left: (30 / 416) * sw,
              top: (276 / 496) * sh,
              width: (356 / 416) * sw,
              height: (112 / 496) * sh,
              borderRadius: sw,
              backgroundColor: `rgba(255,255,255,${0.28 * press})`,
              scale: `${1 - 0.045 * press}`,
            }}
          />
        ) : null}

        {/* Touch ripple */}
        {tap >= 0 && tap <= 1 ? (
          <div
            style={{
              position: "absolute",
              left: nextX,
              top: nextY,
              width: sw * 0.95,
              height: sw * 0.95,
              marginLeft: -sw * 0.475,
              marginTop: -sw * 0.475,
              borderRadius: "50%",
              border: `${sw * 0.015}px solid rgba(255,255,255,${0.85 * (1 - tap)})`,
              scale: `${0.16 + 0.84 * tap}`,
            }}
          />
        ) : null}
      </div>
    </div>
  );
};
