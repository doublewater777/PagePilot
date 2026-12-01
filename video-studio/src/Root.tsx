import React from "react";
import { Composition, Folder } from "remotion";
import { SearchShowcase, TOTAL_DURATION_FRAMES } from "./SearchShowcase";

const WIDTH = 1920;
const HEIGHT = 1280;
const FPS = 30;

export const RemotionRoot: React.FC = () => {
  return (
    <Folder name="Search-Results-2-0-1">
      <Composition
        id="SearchVideo-zh-Hans"
        component={SearchShowcase}
        durationInFrames={TOTAL_DURATION_FRAMES}
        fps={FPS}
        width={WIDTH}
        height={HEIGHT}
        defaultProps={{ locale: "zh-Hans" }}
      />
      <Composition
        id="SearchVideo-en-US"
        component={SearchShowcase}
        durationInFrames={TOTAL_DURATION_FRAMES}
        fps={FPS}
        width={WIDTH}
        height={HEIGHT}
        defaultProps={{ locale: "en-US" }}
      />
      <Composition
        id="SearchVideo-de-DE"
        component={SearchShowcase}
        durationInFrames={TOTAL_DURATION_FRAMES}
        fps={FPS}
        width={WIDTH}
        height={HEIGHT}
        defaultProps={{ locale: "de-DE" }}
      />
      <Composition
        id="SearchVideo-es-ES"
        component={SearchShowcase}
        durationInFrames={TOTAL_DURATION_FRAMES}
        fps={FPS}
        width={WIDTH}
        height={HEIGHT}
        defaultProps={{ locale: "es-ES" }}
      />
      <Composition
        id="SearchVideo-fr-FR"
        component={SearchShowcase}
        durationInFrames={TOTAL_DURATION_FRAMES}
        fps={FPS}
        width={WIDTH}
        height={HEIGHT}
        defaultProps={{ locale: "fr-FR" }}
      />
    </Folder>
  );
};
