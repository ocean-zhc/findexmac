import React from 'react';
import { AbsoluteFill, Easing, Img, interpolate, staticFile, useCurrentFrame } from 'remotion';
import { EASE, FONT, SpeedBlur, ramp, velocity } from '../lib/Polish';
import { Dust, EASE_LOOK, FINDEX_LOOK, Stage } from './theme';

export const S08_DURATION = 185; // 6.17s @ 30fps (last 50f full steady hold!)

export const S08_DEFAULTS = {
  brandTitle: 'Findex 寻迹',
  tagline: 'Mac 上的本地多模态极速搜索',
  urlLabel: 'findex.app · Apple Silicon',
};

export interface S08Props {
  brandTitle?: string;
  tagline?: string;
  urlLabel?: string;
}

const SURFACES = [
  {
    id: 'main',
    src: 'textures/live/findex-results-dark.png',
    left: 160,
    top: 132,
    width: 1020,
    radius: 22,
    fromX: -480,
    fromY: 0,
    delay: 0,
    rot: -2.0,
    border: true,
  },
  {
    id: 'panel',
    src: 'textures/live/findex-panel-dark.png',
    left: 84,
    top: 610,
    width: 620,
    radius: 20,
    fromX: -280,
    fromY: 280,
    delay: 10,
    rot: 1.4,
    border: false,
  },
  {
    id: 'settings',
    src: 'textures/live/findex-settings-dark.png',
    left: 1120,
    top: 470,
    width: 660,
    radius: 20,
    fromX: 440,
    fromY: 180,
    delay: 18,
    rot: 1.8,
    border: true,
  },
  {
    id: 'tray',
    src: 'textures/live/findex-tray-dark.png',
    left: 1510,
    top: 68,
    width: 310,
    radius: 20,
    fromX: 260,
    fromY: -260,
    delay: 24,
    rot: -1.2,
    border: true,
  },
];

export const S08LaunchFinale: React.FC<S08Props> = ({
  brandTitle = S08_DEFAULTS.brandTitle,
  tagline = S08_DEFAULTS.tagline,
  urlLabel = S08_DEFAULTS.urlLabel,
}) => {
  const frame = useCurrentFrame();

  const enterFade = ramp(frame, 0, 8, EASE.out);
  // Subtle crane pull-back over the whole group photo
  const craneScale = interpolate(frame, [0, 120], [1.06, 0.94], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
    easing: Easing.bezier(0.25, 0.1, 0.25, 1),
  });

  // Dim backdrop gently starting at f92 so brand lockup reads cleanly and holds 50+ frames steady!
  const veilT = ramp(frame, 90, 26, EASE.smooth);
  const lockIn = ramp(frame, 102, 26, EASE.snappy);
  const tagIn = ramp(frame, 114, 22, EASE.out);
  const urlIn = ramp(frame, 122, 20, EASE.out);

  return (
    <AbsoluteFill style={{ backgroundColor: '#06070d', opacity: enterFade }}>
      <Stage
        look={FINDEX_LOOK}
        keyLight={{ x: 0.5, y: 0.34 }}
        fill={{ x: 0.78, y: 0.85 }}
        intensity={1.1}
        grain={0.07}
        vignette={0.5}
      >
        <Dust look={FINDEX_LOOK} count={34} seed={31} drift={0.25} opacity={0.48} color="#a897f3" />
      </Stage>

      {/* Group photo surfaces flying in from 4 sides under crane camera */}
      <AbsoluteFill
        style={{
          transform: `scale(${craneScale.toFixed(4)})`,
          transformOrigin: 'center center',
        }}
      >
        {SURFACES.map((s) => {
          const moveAt = (f: number) =>
            interpolate(f, [s.delay, s.delay + 28], [0, 1], {
              extrapolateLeft: 'clamp',
              extrapolateRight: 'clamp',
              easing: EASE.snappy,
            });
          const t = moveAt(frame);
          const vx = velocity((f) => (1 - moveAt(f)) * s.fromX, frame);
          const vy = velocity((f) => (1 - moveAt(f)) * s.fromY, frame);
          const dx = (1 - t) * s.fromX;
          const dy = (1 - t) * s.fromY;
          return (
            <SpeedBlur key={s.id} vx={vx} vy={vy} amount={0.14} max={10}>
              <div
                style={{
                  position: 'absolute',
                  left: s.left,
                  top: s.top,
                  width: s.width,
                  borderRadius: s.radius,
                  overflow: 'hidden',
                  border: s.border ? '1.5px solid rgba(255,255,255,0.2)' : 'none',
                  boxShadow: s.border
                    ? '0 34px 88px rgba(0,0,0,0.68), 0 0 0 1px rgba(10,132,255,0.16)'
                    : '0 28px 72px rgba(0,0,0,0.62)',
                  transform: `translate3d(${dx.toFixed(1)}px, ${dy.toFixed(1)}px, 0px) rotate(${s.rot}deg)`,
                  opacity: interpolate(t, [0, 0.25], [0, 1], { extrapolateRight: 'clamp' }),
                }}
              >
                <Img
                  src={staticFile(s.src)}
                  style={{ width: '100%', height: 'auto', display: 'block' }}
                />
              </div>
            </SpeedBlur>
          );
        })}
      </AbsoluteFill>

      {/* Atmospheric dim veil behind final brand lockup */}
      <AbsoluteFill
        style={{
          background:
            'radial-gradient(ellipse 68% 68% at 50% 50%, rgba(6,9,18,0.86) 0%, rgba(6,7,13,0.92) 78%)',
          opacity: veilT,
          pointerEvents: 'none',
        }}
      />

      {/* Brand Lockup Finale (fully settled by f135 -> holds 50f = 1.67s >= R1 30f!) */}
      <AbsoluteFill
        style={{
          justifyContent: 'center',
          alignItems: 'center',
          flexDirection: 'column',
          fontFamily: EASE_LOOK.displayFont,
        }}
      >
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: 28,
            opacity: lockIn,
            transform: `translateY(${((1 - lockIn) * 28).toFixed(1)}px) scale(${(0.94 + 0.06 * lockIn).toFixed(4)})`,
          }}
        >
          <Img
            src={staticFile('textures/findex-icon.png')}
            style={{
              width: 108,
              height: 108,
              borderRadius: 26,
              boxShadow:
                '0 22px 58px rgba(10,132,255,0.42), 0 0 0 1.5px rgba(255,255,255,0.28)',
            }}
          />
          <span
            style={{
              fontSize: 98,
              fontWeight: 750,
              color: '#f2f5ff',
              letterSpacing: '-0.03em',
            }}
          >
            {brandTitle}
          </span>
        </div>

        <div
          style={{
            marginTop: 34,
            fontSize: 44,
            fontWeight: 550,
            color: '#dce5f8',
            opacity: tagIn,
            transform: `translateY(${((1 - tagIn) * 18).toFixed(1)}px)`,
          }}
        >
          {tagline}
        </div>

        <div
          style={{
            marginTop: 30,
            padding: '12px 30px',
            borderRadius: 999,
            background: 'rgba(10,132,255,0.18)',
            border: '1.5px solid rgba(10,132,255,0.52)',
            fontFamily: FONT.mono,
            fontSize: 34,
            fontWeight: 600,
            color: '#e6f1ff',
            opacity: urlIn,
            transform: `translateY(${((1 - urlIn) * 14).toFixed(1)}px)`,
          }}
        >
          {urlLabel}
        </div>
      </AbsoluteFill>
    </AbsoluteFill>
  );
};
