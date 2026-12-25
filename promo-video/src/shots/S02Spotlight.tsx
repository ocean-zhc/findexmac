import React from 'react';
import { AbsoluteFill, Easing, Img, interpolate, staticFile, useCurrentFrame } from 'remotion';
import { PageCam2D, type CamKey2D } from '../lib/PageCam2D';
import { Sheen } from '../lib/Look';
import { EASE, FONT, ramp } from '../lib/Polish';
import layout from '../live-layout.json';
import { EASE_LOOK } from './theme';

export const S02_DURATION = 140; // 4.67s @ 30fps

const sessionRow = layout.rows[layout.sessionIdx] ?? layout.rows[0];
const CARD = {
  x: sessionRow.x,
  y: sessionRow.y,
  w: sessionRow.w,
  h: sessionRow.h,
};

export const S02_DEFAULTS = {
  peakZoom: 1.48,
  rotY: 14,
  badgeLabel: 'RRF k=60 · 第 142 行定义',
  caption: '代码、文档与画面，一搜直达定义行',
};

export interface S02Props {
  peakZoom?: number;
  rotY?: number;
  badgeLabel?: string;
  caption?: string;
}

export const S02Spotlight: React.FC<S02Props> = ({
  peakZoom = S02_DEFAULTS.peakZoom,
  rotY = S02_DEFAULTS.rotY,
  badgeLabel = S02_DEFAULTS.badgeLabel,
  caption = S02_DEFAULTS.caption,
}) => {
  const frame = useCurrentFrame();

  const focusCx = CARD.x + 560;
  const focusCy = CARD.y + CARD.h / 2 + 54;

  // Hold full authentic Findex window for 22f, then push smoothly into 2.5D hero focus and hold >= 36f
  const CAM_KEYS: CamKey2D[] = [
    { frame: 0, cx: 960, cy: 540, zoom: 1.0, rotY: 0, rotX: 0, persp: 1500 },
    { frame: 22, cx: 960, cy: 540, zoom: 1.0, rotY: 0, rotX: 0, persp: 1500 },
    { frame: 74, cx: focusCx, cy: focusCy, zoom: peakZoom, rotY, rotX: 4, persp: 1350 },
    { frame: 122, cx: focusCx, cy: focusCy, zoom: peakZoom, rotY, rotX: 4, persp: 1350 },
    { frame: S02_DURATION - 1, cx: focusCx + 40, cy: focusCy, zoom: peakZoom * 1.04, rotY: rotY * 0.65, rotX: 2, persp: 1350 },
  ];

  const liftT = ramp(frame, 36, 36, EASE.snappy);
  const bgDim = interpolate(liftT, [0, 1], [0, 0.78]);
  const liftZ = 22 * liftT;
  const sheenProgress = interpolate(frame, [62, 102], [0, 1], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
    easing: Easing.bezier(0.35, 0, 0.2, 1),
  });

  // Page-space callout floats below the lifted hero card (effective size >= 36px at peak zoom)
  const calloutIn = ramp(frame, 66, 20, EASE.snappy);
  const capIn = ramp(frame, 74, 22, EASE.snappy);
  const capOut = ramp(frame, S02_DURATION - 12, 12, EASE.smooth);
  const enterFade = ramp(frame, 0, 10, EASE.out);
  const exitFade = ramp(frame, S02_DURATION - 8, 8, EASE.smooth);

  return (
    <AbsoluteFill style={{ backgroundColor: '#0b0e18', opacity: enterFade * (1 - exitFade) }}>
      <PageCam2D
        src="textures/live/findex-results-dark.png"
        pageH={layout.pageH}
        keys={CAM_KEYS}
        bg="#0b0e18"
      >
        {/* Subtle dim veil over non-hero window area with soft blur to eliminate tangent distraction */}
        <div
          style={{
            position: 'absolute',
            inset: 0,
            background: `rgba(6, 9, 18, ${bgDim.toFixed(3)})`,
            backdropFilter: liftT > 0.05 ? `blur(${(3.5 * liftT).toFixed(1)}px)` : undefined,
            WebkitBackdropFilter: liftT > 0.05 ? `blur(${(3.5 * liftT).toFixed(1)}px)` : undefined,
            pointerEvents: 'none',
          }}
        />

        {/* 4x Hero Card Cutout lifted along Z axis */}
        <div
          style={{
            position: 'absolute',
            left: CARD.x - 4,
            top: CARD.y - 4,
            width: CARD.w + 8,
            height: CARD.h + 8,
            borderRadius: 18,
            overflow: 'hidden',
            transform: `translateZ(${liftZ.toFixed(1)}px) scale(${(1 + 0.025 * liftT).toFixed(4)})`,
            transformOrigin: 'left center',
            border: `${(2 * liftT).toFixed(2)}px solid rgba(10,132,255,${(0.92 * liftT).toFixed(3)})`,
            boxShadow: `0 ${Math.round(18 + 26 * liftT)}px ${Math.round(48 + 44 * liftT)}px rgba(0,0,0,${(0.32 + 0.36 * liftT).toFixed(3)}), 0 0 ${Math.round(52 * liftT)}px rgba(10,132,255,${(0.38 * liftT).toFixed(3)})`,
            background: '#131d32',
          }}
        >
          <Img
            src={staticFile('textures/live/card-session-4x.png')}
            style={{ width: '100%', height: '100%', display: 'block' }}
          />
          <Sheen progress={sheenProgress} color="#cfe4ff" width={0.22} angle={18} strength={0.34} />
        </div>

        {/* 3D Page-space engineering annotation badge */}
        <div
          style={{
            position: 'absolute',
            left: CARD.x + 28,
            top: CARD.y + CARD.h + 36,
            transform: `translateZ(36px) translateY(${((1 - calloutIn) * 18).toFixed(1)}px)`,
            opacity: calloutIn,
            display: 'inline-flex',
            alignItems: 'center',
            gap: 14,
            padding: '14px 26px',
            borderRadius: 16,
            background: 'rgba(10, 15, 29, 0.96)',
            border: '1.5px solid rgba(10, 132, 255, 0.72)',
            boxShadow: '0 22px 54px rgba(0,0,0,0.68), 0 0 32px rgba(10,132,255,0.28)',
            fontFamily: FONT.mono,
            fontSize: 28,
            fontWeight: 600,
            color: '#eaf2ff',
            whiteSpace: 'nowrap',
          }}
        >
          <span
            style={{
              width: 10,
              height: 10,
              borderRadius: '50%',
              background: '#0a84ff',
              boxShadow: '0 0 12px #0a84ff',
            }}
          />
          <span>{badgeLabel}</span>
        </div>
      </PageCam2D>

      {/* Screen-space bottom narration caption (56px per Q11) */}
      <div
        style={{
          position: 'absolute',
          left: 0,
          right: 0,
          bottom: 58,
          display: 'flex',
          justifyContent: 'center',
          pointerEvents: 'none',
          opacity: capIn * (1 - capOut),
          transform: `translateY(${((1 - capIn) * 18).toFixed(1)}px)`,
        }}
      >
        <div
          style={{
            padding: '14px 34px',
            borderRadius: 999,
            background: 'rgba(8, 11, 22, 0.82)',
            border: '1px solid rgba(255,255,255,0.16)',
            boxShadow: '0 16px 40px rgba(0,0,0,0.45)',
            fontFamily: EASE_LOOK.displayFont,
            fontSize: 56,
            fontWeight: 650,
            letterSpacing: '-0.015em',
            color: '#f2f5ff',
          }}
        >
          {caption}
        </div>
      </div>
    </AbsoluteFill>
  );
};
