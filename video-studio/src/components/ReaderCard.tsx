import React from "react";
import {
  ACCENT,
  getCopy,
  Locale,
  PRESET_ORDER,
  PRESETS,
  ReaderColors,
  SANS,
  SERIF,
  TEAL,
} from "../theme";

type PageIndex = 0 | 1 | 2;

const PageBody: React.FC<{
  locale: Locale;
  colors: ReaderColors;
  page: PageIndex;
}> = ({ locale, colors, page }) => {
  const { ui } = getCopy(locale);
  const book = ui.books[0];
  const isCjk = locale === "zh-Hans";

  const pStyle: React.CSSProperties = {
    margin: "0 0 28px",
    fontFamily: SERIF,
    fontSize: isCjk ? 31 : 29,
    lineHeight: isCjk ? 1.85 : 1.72,
    color: colors.ink,
    textAlign: isCjk ? "justify" : "left",
    hyphens: "none",
  };

  return (
    <div
      style={{
        position: "absolute",
        inset: 0,
        padding: "108px 74px 110px",
        backgroundColor: colors.bg,
      }}
    >
      {/* Subtle running header */}
      <div
        style={{
          textAlign: "center",
          fontFamily: SANS,
          fontSize: 18,
          fontWeight: 560,
          letterSpacing: 0.4,
          color: colors.muted,
          marginBottom: 34,
          opacity: 0.88,
        }}
      >
        {book.title}
      </div>

      {page === 0 ? (
        <>
          <div
            style={{
              fontFamily: SERIF,
              fontSize: isCjk ? 40 : 38,
              fontWeight: 650,
              color: colors.ink,
              marginBottom: 30,
              letterSpacing: isCjk ? 0.6 : -0.3,
            }}
          >
            {ui.reader_heading}
          </div>
          <p style={pStyle}>{ui.reader_p1}</p>
          <p style={pStyle}>
            <span
              style={{
                backgroundColor: colors.highlight,
                borderRadius: 7,
                padding: "2px 6px",
                boxDecorationBreak: "clone",
                WebkitBoxDecorationBreak: "clone",
              }}
            >
              {ui.reader_highlight}
            </span>{" "}
            {ui.reader_p2}
          </p>
        </>
      ) : page === 1 ? (
        <>
          <p style={pStyle}>{ui.reader_p3}</p>
          <p style={pStyle}>
            <span
              style={{
                backgroundColor: colors.highlight,
                borderRadius: 7,
                padding: "2px 6px",
                boxDecorationBreak: "clone",
                WebkitBoxDecorationBreak: "clone",
              }}
            >
              {ui.postcard_quote}
            </span>
          </p>
          <p style={pStyle}>{ui.reader_p1}</p>
        </>
      ) : (
        <>
          <p style={pStyle}>{ui.reader_p2}</p>
          <p style={pStyle}>{ui.reader_p3}</p>
          <p style={pStyle}>{ui.reader_p1}</p>
        </>
      )}

      {/* Subtle tactile center gutter crease (evokes open paper book / Duo) */}
      <div
        style={{
          position: "absolute",
          top: 0,
          bottom: 0,
          left: "50%",
          width: 48,
          marginLeft: -24,
          background:
            "linear-gradient(90deg, rgba(0,0,0,0) 0%, rgba(0,0,0,0.032) 48%, rgba(255,255,255,0.03) 53%, rgba(0,0,0,0) 100%)",
          pointerEvents: "none",
        }}
      />
    </div>
  );
};

export type ReaderCardProps = {
  locale: Locale;
  colors: ReaderColors;
  /** 0..2 continuous turn value: 0..1 turns page 0->1, 1..2 turns page 1->2 */
  turnCount?: number;
  /** 0..1 opacity/presence of the "Page turned via Watch" toast pill */
  pill?: number;
  /** 0..1 reading progress bar */
  progress?: number;
  /** Right-side status bar text override */
  statusRight?: string;
  /** Show Bedside Lock bottom pill */
  showBedsideLock?: boolean;
  /** Show Floating Paper Style Dock at bottom */
  showStyleDock?: boolean;
  /** Active preset index 0..3 (continuous for smooth indicator glide) */
  activePreset?: number;
  width: number;
  height: number;
  style?: React.CSSProperties;
};

export const ReaderCard: React.FC<ReaderCardProps> = ({
  locale,
  colors,
  turnCount = 0,
  pill = 0,
  progress = 0.42,
  statusRight,
  showBedsideLock = false,
  showStyleDock = false,
  activePreset = 0,
  width,
  height,
  style,
}) => {
  const { ui } = getCopy(locale);
  const clampedTurn = Math.max(0, Math.min(2, turnCount));
  const basePage: PageIndex = clampedTurn < 1 ? 0 : clampedTurn < 2 ? 1 : 2;
  const nextPage: PageIndex = clampedTurn < 1 ? 1 : 2;
  const localTurn = clampedTurn < 1 ? clampedTurn : clampedTurn < 2 ? clampedTurn - 1 : 0;

  // Full 0..1 sweep from flat (0deg) to left-hinge exit (-92deg) so the entire turn duration is visible
  const angle = -92 * localTurn;
  const shade = Math.sin(Math.PI * Math.min(1, localTurn * 1.05));
  const leafOpacity = localTurn < 0.88 ? 1 : Math.max(0, (1 - localTurn) / 0.12);
  const bezel = 18;
  const roundedActive = Math.round(Math.max(0, Math.min(3, activePreset)));

  return (
    <div
      style={{
        position: "absolute",
        width,
        height,
        borderRadius: 56,
        padding: bezel,
        background:
          "linear-gradient(155deg, #353A46 0%, #14161D 48%, #222630 100%)",
        boxShadow:
          "0 55px 120px rgba(0,0,0,0.62), 0 18px 36px rgba(0,0,0,0.42), inset 0 1.5px 0 rgba(255,255,255,0.20), inset 0 0 0 1.5px rgba(255,255,255,0.08)",
        ...style,
      }}
    >
      <div
        style={{
          position: "relative",
          width: "100%",
          height: "100%",
          borderRadius: 40,
          overflow: "hidden",
          backgroundColor: colors.bg,
          perspective: 2600,
        }}
      >
        {/* Underneath: destination page */}
        <PageBody locale={locale} colors={colors} page={basePage === 2 ? 2 : nextPage} />

        {/* Dynamic page-turn cast shadow onto destination page */}
        {localTurn > 0.001 && localTurn < 0.999 ? (
          <div
            style={{
              position: "absolute",
              inset: 0,
              background: `linear-gradient(90deg, rgba(0,0,0,${0.34 * shade}) 0%, rgba(0,0,0,${0.12 * shade}) ${Math.max(12, 72 * (1 - localTurn))}%, rgba(0,0,0,0) 100%)`,
              pointerEvents: "none",
            }}
          />
        ) : null}

        {/* Turning top leaf */}
        {basePage < 2 ? (
          <div
            style={{
              position: "absolute",
              inset: 0,
              transformOrigin: "left center",
              rotate: `y ${angle}deg`,
              backfaceVisibility: "hidden",
              opacity: leafOpacity,
              borderRight:
                localTurn > 0.01 && localTurn < 0.96
                  ? `2px solid rgba(0,0,0,${0.14 * shade})`
                  : "none",
              boxShadow:
                localTurn > 0.01 && localTurn < 0.96
                  ? `16px 0 38px rgba(0,0,0,${0.26 * shade})`
                  : "none",
            }}
          >
            <PageBody locale={locale} colors={colors} page={basePage} />
            {/* Specular sheen & curl shading on the turning page */}
            {localTurn > 0.001 ? (
              <div
                style={{
                  position: "absolute",
                  inset: 0,
                  background: `linear-gradient(270deg, rgba(0,0,0,${0.24 * shade}) 0%, rgba(255,255,255,${0.22 * shade}) 32%, rgba(0,0,0,${0.05 * shade}) 100%)`,
                  pointerEvents: "none",
                }}
              />
            ) : null}
          </div>
        ) : null}

        {/* Status bar */}
        <div
          style={{
            position: "absolute",
            top: 22,
            left: 38,
            right: 38,
            display: "flex",
            justifyContent: "space-between",
            alignItems: "center",
            fontFamily: SANS,
            fontSize: 20,
            fontWeight: 620,
            color: colors.muted,
          }}
        >
          <span>9:41</span>
          <span>{statusRight ?? ui.remaining_time}</span>
        </div>

        {/* Watch confirmation toast pill */}
        {pill > 0.005 ? (
          <div
            style={{
              position: "absolute",
              top: 52,
              left: "50%",
              translate: `-50% ${(1 - pill) * -14}px`,
              scale: `${0.92 + 0.08 * pill}`,
              opacity: pill,
              display: "flex",
              alignItems: "center",
              gap: 10,
              padding: "9px 22px",
              borderRadius: 999,
              backgroundColor: "rgba(31, 154, 139, 0.16)",
              border: "1.5px solid rgba(31, 154, 139, 0.42)",
              boxShadow: "0 10px 26px rgba(15, 80, 72, 0.14)",
              fontFamily: SANS,
              fontSize: 20,
              fontWeight: 660,
              color: TEAL,
              whiteSpace: "nowrap",
            }}
          >
            <span
              style={{
                width: 9,
                height: 9,
                borderRadius: 5,
                backgroundColor: TEAL,
              }}
            />
            {ui.watch_turned}
          </div>
        ) : null}

        {/* Bedside Lock pill (bottom-right so floating Watch HUD on bottom-left never overlaps it) */}
        {showBedsideLock ? (
          <div
            style={{
              position: "absolute",
              right: 38,
              bottom: 30,
              display: "flex",
              alignItems: "center",
              gap: 10,
              padding: "10px 20px",
              borderRadius: 999,
              backgroundColor: colors.pillBg,
              border: `1.2px solid ${colors.dockBorder}`,
              fontFamily: SANS,
              fontSize: 19,
              fontWeight: 580,
              color: colors.muted,
            }}
          >
            <svg width="17" height="17" viewBox="0 0 24 24" fill="none">
              <rect
                x="5"
                y="11"
                width="14"
                height="10"
                rx="3"
                stroke={colors.muted}
                strokeWidth="2.2"
              />
              <path
                d="M8 11V8a4 4 0 1 1 8 0v3"
                stroke={colors.muted}
                strokeWidth="2.2"
                strokeLinecap="round"
              />
            </svg>
            <span>{ui.handsfree_unlock}</span>
          </div>
        ) : null}

        {/* Floating Style Dock for Scene 3 (Four Paper Presets) */}
        {showStyleDock ? (
          <div
            style={{
              position: "absolute",
              left: 28,
              right: 28,
              bottom: 24,
              borderRadius: 28,
              padding: "14px 18px",
              backgroundColor: colors.dockBg,
              border: `1.5px solid ${colors.dockBorder}`,
              boxShadow: "0 16px 40px rgba(0,0,0,0.14)",
              display: "flex",
              alignItems: "center",
              justifyContent: "space-between",
              gap: 10,
            }}
          >
            <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
              {PRESET_ORDER.map((key, idx) => {
                const isSelected = idx === roundedActive;
                const swatch = PRESETS[key];
                const label = ui.presets[idx] ?? key;
                return (
                  <div
                    key={key}
                    style={{
                      display: "flex",
                      alignItems: "center",
                      gap: 8,
                      padding: "10px 16px",
                      borderRadius: 999,
                      backgroundColor: isSelected
                        ? "rgba(59, 116, 240, 0.14)"
                        : colors.pillBg,
                      border: isSelected
                        ? `2px solid ${ACCENT}`
                        : `1.5px solid ${colors.dockBorder}`,
                      boxShadow: isSelected
                        ? "0 4px 14px rgba(59,116,240,0.22)"
                        : "none",
                      scale: isSelected ? "1.04" : "1",
                    }}
                  >
                    <span
                      style={{
                        width: 22,
                        height: 22,
                        borderRadius: 11,
                        backgroundColor: swatch.bg,
                        color: swatch.ink,
                        border: "1.2px solid rgba(128,128,128,0.35)",
                        display: "flex",
                        alignItems: "center",
                        justifyContent: "center",
                        fontFamily: SERIF,
                        fontSize: 11,
                        fontWeight: 700,
                      }}
                    >
                      Aa
                    </span>
                    <span
                      style={{
                        fontFamily: SANS,
                        fontSize: 18,
                        fontWeight: isSelected ? 700 : 560,
                        color: isSelected ? ACCENT : colors.pillText,
                        whiteSpace: "nowrap",
                      }}
                    >
                      {label}
                    </span>
                  </div>
                );
              })}
            </div>
            <div
              style={{
                fontFamily: SANS,
                fontSize: 17,
                fontWeight: 600,
                color: colors.muted,
                whiteSpace: "nowrap",
              }}
            >
              42%
            </div>
          </div>
        ) : null}

        {/* Bottom reading progress hairline */}
        <div
          style={{
            position: "absolute",
            left: 0,
            right: 0,
            bottom: 0,
            height: 7,
            backgroundColor: colors.chrome,
          }}
        >
          <div
            style={{
              width: `${progress * 100}%`,
              height: "100%",
              background: `linear-gradient(90deg, ${ACCENT}, ${TEAL})`,
            }}
          />
        </div>
      </div>
    </div>
  );
};
