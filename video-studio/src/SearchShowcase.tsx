import React from "react";
import { Audio } from "@remotion/media";
import { linearTiming, TransitionSeries } from "@remotion/transitions";
import { fade } from "@remotion/transitions/fade";
import { AbsoluteFill, staticFile, useVideoConfig } from "remotion";
import { Scene1BedsideHero } from "./scenes/Scene1BedsideHero";
import { Scene2WatchTurn } from "./scenes/Scene2WatchTurn";
import { Scene3PaperPresets } from "./scenes/Scene3PaperPresets";
import { Scene4PostcardFinale } from "./scenes/Scene4PostcardFinale";
import { Locale } from "./theme";

export type SearchShowcaseProps = {
  readonly locale: Locale;
};

export const TOTAL_DURATION_FRAMES = 540; // 18.0s @ 30fps

export const SearchShowcase: React.FC<SearchShowcaseProps> = ({ locale }) => {
  const { fps } = useVideoConfig();
  const transitionFrames = Math.round(0.5 * fps); // 15 frames

  return (
    <AbsoluteFill style={{ backgroundColor: "#0B0F19" }}>
      <Audio src={staticFile("audio/soundscape.wav")} volume={0.85} />

      <TransitionSeries>
        <TransitionSeries.Sequence
          name="Bedside Hero"
          durationInFrames={Math.round(4.5 * fps)}
        >
          <Scene1BedsideHero locale={locale} />
        </TransitionSeries.Sequence>

        <TransitionSeries.Transition
          presentation={fade()}
          timing={linearTiming({ durationInFrames: transitionFrames })}
        />

        <TransitionSeries.Sequence
          name="Watch Tap & Digital Crown"
          durationInFrames={Math.round(6.0 * fps)}
        >
          <Scene2WatchTurn locale={locale} />
        </TransitionSeries.Sequence>

        <TransitionSeries.Transition
          presentation={fade()}
          timing={linearTiming({ durationInFrames: transitionFrames })}
        />

        <TransitionSeries.Sequence
          name="Paper Presets Day to Night"
          durationInFrames={Math.round(4.5 * fps)}
        >
          <Scene3PaperPresets locale={locale} />
        </TransitionSeries.Sequence>

        <TransitionSeries.Transition
          presentation={fade()}
          timing={linearTiming({ durationInFrames: transitionFrames })}
        />

        <TransitionSeries.Sequence
          name="Quote Postcard & Brand Finale"
          durationInFrames={Math.round(4.5 * fps)}
        >
          <Scene4PostcardFinale locale={locale} />
        </TransitionSeries.Sequence>
      </TransitionSeries>
    </AbsoluteFill>
  );
};
