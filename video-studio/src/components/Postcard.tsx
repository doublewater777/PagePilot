import React from "react";
import { Img, staticFile } from "remotion";
import { getCopy, Locale, SANS, SERIF, TEAL } from "../theme";

export const Postcard: React.FC<{
  locale: Locale;
  width: number;
  style?: React.CSSProperties;
}> = ({ locale, width, style }) => {
  const { ui } = getCopy(locale);
  const s = width / 640;
  return (
    <div
      style={{
        position: "absolute",
        width,
        borderRadius: 44 * s,
        padding: `${52 * s}px ${54 * s}px ${44 * s}px`,
        background: "linear-gradient(170deg, #FBF5E8 0%, #F1E6D0 100%)",
        boxShadow:
          "0 50px 110px rgba(0,0,0,0.5), 0 14px 30px rgba(0,0,0,0.3), inset 0 0 0 1.5px rgba(255,255,255,0.6)",
        ...style,
      }}
    >
      <div
        style={{
          fontFamily: SANS,
          fontSize: 18 * s,
          fontWeight: 700,
          letterSpacing: 2.4 * s,
          color: "#A08E70",
          marginBottom: 28 * s,
        }}
      >
        {ui.postcard_kicker}
      </div>
      <div style={{ display: "flex", alignItems: "center", gap: 22 * s }}>
        <Img
          src={staticFile("art/cover.jpg")}
          style={{
            width: 78 * s,
            height: 104 * s,
            borderRadius: 10 * s,
            objectFit: "cover",
            boxShadow: "0 8px 18px rgba(0,0,0,0.25)",
          }}
        />
        <div>
          <div
            style={{
              fontFamily: SANS,
              fontSize: 30 * s,
              fontWeight: 720,
              color: "#22201C",
            }}
          >
            {ui.postcard_book}
          </div>
          <div
            style={{
              fontFamily: SANS,
              fontSize: 22 * s,
              fontWeight: 500,
              color: "#8A7D68",
              marginTop: 6 * s,
            }}
          >
            {ui.postcard_author}
          </div>
        </div>
      </div>
      <div
        style={{
          fontFamily: SERIF,
          fontSize: 84 * s,
          lineHeight: 0.6,
          color: TEAL,
          marginTop: 40 * s,
          height: 40 * s,
        }}
      >
        “
      </div>
      <div
        style={{
          fontFamily: SERIF,
          fontSize: 36 * s,
          lineHeight: 1.6,
          color: "#2E2A24",
        }}
      >
        {ui.postcard_quote}
      </div>
      <div
        style={{
          height: 1.5 * s,
          backgroundColor: "rgba(80,60,30,0.15)",
          margin: `${36 * s}px 0 ${24 * s}px`,
        }}
      />
      <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
        <div
          style={{
            fontFamily: SERIF,
            fontSize: 22 * s,
            fontStyle: "italic",
            color: "#9A8B74",
          }}
        >
          PagePilot
        </div>
        <div style={{ display: "flex", gap: 10 * s }}>
          {["#FBFAF6", "#14161C", "#F2C9A0"].map((c) => (
            <div
              key={c}
              style={{
                width: 22 * s,
                height: 22 * s,
                borderRadius: 11 * s,
                backgroundColor: c,
                border: `${1.5 * s}px solid rgba(0,0,0,0.18)`,
              }}
            />
          ))}
        </div>
      </div>
    </div>
  );
};
