import React from 'react';
import {
  AbsoluteFill,
  Audio,
  Sequence,
  interpolate,
  staticFile,
  useCurrentFrame,
} from 'remotion';
import { S01HeroPill, S01_DURATION, S01_DEFAULTS } from './shots/S01HeroPill';
import { S02Spotlight, S02_DURATION, S02_DEFAULTS } from './shots/S02Spotlight';
import { S03TitleSpeed, S03_DURATION, S03_DEFAULTS } from './shots/S03TitleSpeed';
import { S04TypeFilter, S04_DURATION, S04_DEFAULTS } from './shots/S04TypeFilter';
import { S05DetailEmbed, S05_DURATION, S05_DEFAULTS } from './shots/S05DetailEmbed';
import { S06ThemeSweep, S06_DURATION, S06_DEFAULTS } from './shots/S06ThemeSweep';
import { S07Converge, S07_DURATION, S07_DEFAULTS } from './shots/S07Converge';
import { S08LaunchFinale, S08_DURATION, S08_DEFAULTS } from './shots/S08LaunchFinale';
import {
  SFX_ASSETS,
  sfxDurationFrames,
  sfxStartFrame,
  type SfxCue,
} from './audio/sfxCues';

export const SHOTS = {
  s01: { from: 0, duration: S01_DURATION },
  s02: { from: S01_DURATION, duration: S02_DURATION },
  s03: { from: S01_DURATION + S02_DURATION, duration: S03_DURATION },
  s04: { from: S01_DURATION + S02_DURATION + S03_DURATION, duration: S04_DURATION },
  s05: {
    from: S01_DURATION + S02_DURATION + S03_DURATION + S04_DURATION,
    duration: S05_DURATION,
  },
  s06: {
    from: S01_DURATION + S02_DURATION + S03_DURATION + S04_DURATION + S05_DURATION,
    duration: S06_DURATION,
  },
  s07: {
    from:
      S01_DURATION +
      S02_DURATION +
      S03_DURATION +
      S04_DURATION +
      S05_DURATION +
      S06_DURATION,
    duration: S07_DURATION,
  },
  s08: {
    from:
      S01_DURATION +
      S02_DURATION +
      S03_DURATION +
      S04_DURATION +
      S05_DURATION +
      S06_DURATION +
      S07_DURATION,
    duration: S08_DURATION,
  },
} as const;

export const PROMO_TOTAL = SHOTS.s08.from + SHOTS.s08.duration; // 1060f = 35.33s @ 30fps

// Single source of truth for SFX cues tied directly to SHOTS.<key>.from
export const SFX_CUES: SfxCue[] = [
  // S01: Glass pill rises + sparse crisp typing taps
  { id: 's01-pill-whoosh', asset: 'whooshShort', targetPeakFrame: SHOTS.s01.from + 26, volume: 0.34 },
  ...[0, 2, 5, 8, 11, 14, 16].map((idx, i) => ({
    id: `s01-key-${i}`,
    asset: 'key' as const,
    targetPeakFrame: SHOTS.s01.from + S01_DEFAULTS.typeStart + idx * S01_DEFAULTS.typeStep,
    volume: i % 2 === 0 ? 0.24 : 0.19,
  })),

  // S02: Push into real Search Window + card lift chime
  { id: 's02-push-whoosh', asset: 'whooshLong', targetPeakFrame: SHOTS.s02.from + 50, volume: 0.3 },
  { id: 's02-card-lift', asset: 'thud', targetPeakFrame: SHOTS.s02.from + 60, volume: 0.28 },

  // S03: Title speed card chime accent (boosted for -14.6 dBFS source peak per A6)
  { id: 's03-accent', asset: 'chime', targetPeakFrame: SHOTS.s03.from + 14, volume: 0.78 },

  // S04: Typing taps + filter swoosh + pointer click + FlashCut handoff
  ...[0, 2, 4, 6, 9, 10].map((idx, i) => ({
    id: `s04-key-${i}`,
    asset: 'key' as const,
    targetPeakFrame: SHOTS.s04.from + S04_DEFAULTS.typeStart + idx * S04_DEFAULTS.typeStep,
    volume: i % 2 === 0 ? 0.22 : 0.18,
  })),
  { id: 's04-filter-swoosh', asset: 'swoosh', targetPeakFrame: SHOTS.s04.from + S04_DEFAULTS.filterStart + 6, volume: 0.34 },
  { id: 's04-row-click', asset: 'click', targetPeakFrame: SHOTS.s04.from + S04_DEFAULTS.clickFrame, volume: 0.88 },
  { id: 's04-flash-whoosh', asset: 'whooshShort', targetPeakFrame: SHOTS.s04.from + S04_DURATION - 4, volume: 0.32 },

  // S05: Three real UI cards dropping into place
  { id: 's05-preview-thud', asset: 'thud', targetPeakFrame: SHOTS.s05.from + S05_DEFAULTS.previewDelay + 14, volume: 0.32 },
  { id: 's05-filters-thud', asset: 'thud', targetPeakFrame: SHOTS.s05.from + S05_DEFAULTS.filtersDelay + 13, volume: 0.3 },
  { id: 's05-index-thud', asset: 'thud', targetPeakFrame: SHOTS.s05.from + S05_DEFAULTS.indexDelay + 14, volume: 0.34 },

  // S06: Theme sweep + tray glide (click boosted for -12.2 dBFS source peak per A6)
  { id: 's06-sweep-click', asset: 'click', targetPeakFrame: SHOTS.s06.from + S06_DEFAULTS.sweepStart - 2, volume: 0.82 },
  { id: 's06-sweep-whoosh', asset: 'whooshLong', targetPeakFrame: SHOTS.s06.from + S06_DEFAULTS.sweepStart + 18, volume: 0.38 },
  { id: 's06-tray-swoosh', asset: 'swoosh', targetPeakFrame: SHOTS.s06.from + S06_DEFAULTS.trayStart + 10, volume: 0.24 },

  // S07: Bezier convergence + local hub chime (convergeEnd=56; boosted per A6)
  { id: 's07-converge-whoosh', asset: 'whooshLong', targetPeakFrame: SHOTS.s07.from + 50, volume: 0.34 },
  { id: 's07-hub-chime', asset: 'chime', targetPeakFrame: SHOTS.s07.from + 56, volume: 0.96 },

  // S08: Four surfaces flying in + final brand lockup chime (boosted per A6)
  { id: 's08-fly-main', asset: 'whooshShort', targetPeakFrame: SHOTS.s08.from + 12, volume: 0.28 },
  { id: 's08-fly-panel', asset: 'whooshShort', targetPeakFrame: SHOTS.s08.from + 22, volume: 0.24 },
  { id: 's08-fly-settings', asset: 'thud', targetPeakFrame: SHOTS.s08.from + 38, volume: 0.28 },
  { id: 's08-finale-chime', asset: 'chime', targetPeakFrame: SHOTS.s08.from + 108, volume: 0.98 },
];

export const SHOT_DEFAULTS = {
  s01: S01_DEFAULTS,
  s02: S02_DEFAULTS,
  s03: S03_DEFAULTS,
  s04: S04_DEFAULTS,
  s05: S05_DEFAULTS,
  s06: S06_DEFAULTS,
  s07: S07_DEFAULTS,
  s08: S08_DEFAULTS,
};

export interface FindexPromoProps {
  bgm?: boolean;
}

const BgmBed: React.FC = () => {
  const frame = useCurrentFrame();
  const vol = interpolate(
    frame,
    [0, 18, PROMO_TOTAL - 52, PROMO_TOTAL],
    [0, 0.18, 0.18, 0],
    { extrapolateLeft: 'clamp', extrapolateRight: 'clamp' },
  );
  return <Audio src={staticFile('audio/bgm/house-vibez.mp3')} volume={vol} />;
};

export const FindexMain: React.FC<FindexPromoProps> = ({ bgm = true }) => {
  return (
    <AbsoluteFill style={{ backgroundColor: '#06070d' }}>
      {bgm ? <BgmBed /> : null}

      <Sequence from={SHOTS.s01.from} durationInFrames={SHOTS.s01.duration}>
        <S01HeroPill />
      </Sequence>
      <Sequence from={SHOTS.s02.from} durationInFrames={SHOTS.s02.duration}>
        <S02Spotlight />
      </Sequence>
      <Sequence from={SHOTS.s03.from} durationInFrames={SHOTS.s03.duration}>
        <S03TitleSpeed />
      </Sequence>
      <Sequence from={SHOTS.s04.from} durationInFrames={SHOTS.s04.duration}>
        <S04TypeFilter />
      </Sequence>
      <Sequence from={SHOTS.s05.from} durationInFrames={SHOTS.s05.duration}>
        <S05DetailEmbed />
      </Sequence>
      <Sequence from={SHOTS.s06.from} durationInFrames={SHOTS.s06.duration}>
        <S06ThemeSweep />
      </Sequence>
      <Sequence from={SHOTS.s07.from} durationInFrames={SHOTS.s07.duration}>
        <S07Converge />
      </Sequence>
      <Sequence from={SHOTS.s08.from} durationInFrames={SHOTS.s08.duration}>
        <S08LaunchFinale />
      </Sequence>

      {SFX_CUES.map((cue) => (
        <Sequence
          key={cue.id}
          from={sfxStartFrame(cue)}
          durationInFrames={sfxDurationFrames(cue)}
        >
          <Audio
            src={staticFile(SFX_ASSETS[cue.asset].src)}
            volume={cue.volume}
            playbackRate={cue.playbackRate ?? 1}
          />
        </Sequence>
      ))}
    </AbsoluteFill>
  );
};
