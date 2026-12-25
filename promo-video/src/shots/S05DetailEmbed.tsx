import React from 'react';
import { AbsoluteFill, Easing, Img, interpolate, staticFile, useCurrentFrame } from 'remotion';
import { EASE, ramp } from '../lib/Polish';
import layout from '../live-layout.json';
import { EASE_LOOK } from './theme';

export const S05_DURATION = 145; // 4.83s @ 30fps

export const S05_DEFAULTS = {
  caption: '预览、筛选与 18 万级索引，同屏即达',
  previewDelay: 12,
  filtersDelay: 42,
  indexDelay: 74,
};

export interface S05Props {
  caption?: string;
  previewDelay?: number;
  filtersDelay?: number;
  indexDelay?: number;
}

const dropStyle = (
  t: number,
  fromY: number,
  fromScale: number,
): React.CSSProperties => {
  const y = interpolate(t, [0, 1], [fromY, 0]);
  const s = interpolate(t, [0, 1], [fromScale, 1]);
  return {
    opacity: interpolate(t, [0, 0.35], [0, 1], { extrapolateRight: 'clamp' }),
    transform: `translate3d(0px, ${y.toFixed(1)}px, 0px) scale(${s.toFixed(4)})`,
  };
};

export const S05DetailEmbed: React.FC<S05Props> = ({
  caption = S05_DEFAULTS.caption,
  previewDelay = S05_DEFAULTS.previewDelay,
  filtersDelay = S05_DEFAULTS.filtersDelay,
  indexDelay = S05_DEFAULTS.indexDelay,
}) => {
  const frame = useCurrentFrame();

  const pT = ramp(frame, previewDelay, 22, EASE.snappy);
  const fT = ramp(frame, filtersDelay, 20, EASE.overshoot);
  const iT = ramp(frame, indexDelay, 22, EASE.overshoot);

  // Subtle camera ease-in settle to keep screen alive without shake (Q3 safe)
  const bgScale = interpolate(frame, [0, S05_DURATION], [1.0, 1.03], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
    easing: Easing.bezier(0.25, 0.1, 0.25, 1),
  });

  const enterFade = ramp(frame, 0, 8, EASE.out);
  const exitFade = ramp(frame, S05_DURATION - 10, 10, EASE.smooth);
  const capIn = ramp(frame, 18, 18, EASE.snappy);
  const capOut = ramp(frame, S05_DURATION - 12, 12, EASE.smooth);

  const preview = layout.previewPane ?? { x: 1514, y: 121, w: 390, h: 902 };
  const filters = layout.filtersPopover ?? { x: 1544, y: 203, w: 330, h: 168 };
  const indexPop = layout.indexStatusPopover ?? { x: 1553, y: 810, w: 334, h: 205 };

  // Display enlarged unclipped popovers in spacious columns with zero overlap above the bottom caption safe zone
  const filtersBox = { x: 1044, y: 121, w: 424, h: Math.round((424 * filters.h) / filters.w) };
  const indexBox = { x: 112, y: 506, w: 458, h: Math.round((458 * indexPop.h) / indexPop.w) };

  return (
    <AbsoluteFill style={{ backgroundColor: '#0b0e18', opacity: enterFade * (1 - exitFade) }}>
      <div
        style={{
          position: 'absolute',
          inset: 0,
          transform: `scale(${bgScale.toFixed(4)})`,
          transformOrigin: '60% 45%',
        }}
      >
        {/* Clean empty-state real dark window base */}
        <Img
          src={staticFile('textures/live/findex-results-dark.png')}
          style={{ width: '100%', height: '100%', display: 'block', opacity: 0.72 }}
        />
        <div
          style={{
            position: 'absolute',
            inset: 0,
            background:
              'linear-gradient(90deg, rgba(6,9,18,0.92) 0%, rgba(6,9,18,0.84) 44%, rgba(6,9,18,0.28) 72%, rgba(6,9,18,0.08) 100%)',
          }}
        />

        {/* Real PreviewDetail pane drops cleanly into its exact right-hand slot */}
        <div
          style={{
            position: 'absolute',
            left: preview.x,
            top: preview.y,
            width: preview.w,
            height: preview.h,
            borderRadius: 20,
            overflow: 'hidden',
            border: '1.5px solid rgba(10,132,255,0.6)',
            boxShadow:
              '0 28px 68px rgba(0,0,0,0.58), 0 0 38px rgba(10,132,255,0.2)',
            ...dropStyle(pT, -36, 0.96),
          }}
        >
          <Img
            src={staticFile('textures/live/card-preview-detail.png')}
            style={{ width: '100%', height: '100%', display: 'block' }}
          />
        </div>

        {/* Real Filters popover drops cleanly next to right pane */}
        <div
          style={{
            position: 'absolute',
            left: filtersBox.x,
            top: filtersBox.y,
            width: filtersBox.w,
            height: filtersBox.h,
            borderRadius: 18,
            overflow: 'hidden',
            border: '1.5px solid rgba(168,151,243,0.62)',
            boxShadow:
              '0 28px 72px rgba(0,0,0,0.62), 0 0 34px rgba(168,151,243,0.24)',
            ...dropStyle(fT, -28, 0.92),
          }}
        >
          <Img
            src={staticFile('textures/live/popover-filters.png')}
            style={{ width: '100%', height: '100%', display: 'block' }}
          />
        </div>

        {/* Real DiskIndex Index Status popover drops below filters */}
        <div
          style={{
            position: 'absolute',
            left: indexBox.x,
            top: indexBox.y,
            width: indexBox.w,
            height: indexBox.h,
            borderRadius: 18,
            overflow: 'hidden',
            border: '1.5px solid rgba(10,132,255,0.68)',
            boxShadow:
              '0 30px 76px rgba(0,0,0,0.64), 0 0 36px rgba(10,132,255,0.26)',
            ...dropStyle(iT, 32, 0.92),
          }}
        >
          <Img
            src={staticFile('textures/live/popover-index-status.png')}
            style={{ width: '100%', height: '100%', display: 'block' }}
          />
        </div>

        {/* Subtle left-side contextual labels aligned cleanly beside the dropped cards */}
        <div
          style={{
            position: 'absolute',
            left: 112,
            top: 204,
            opacity: ramp(frame, previewDelay + 8, 18, EASE.out),
            transform: `translateY(${((1 - ramp(frame, previewDelay + 8, 18, EASE.snappy)) * 16).toFixed(1)}px)`,
            fontFamily: EASE_LOOK.displayFont,
          }}
        >
          <div style={{ fontSize: 36, fontWeight: 600, color: '#a897f3', marginBottom: 14 }}>
            REAL LIQUID GLASS
          </div>
          <div style={{ fontSize: 68, fontWeight: 700, color: '#f2f5ff', lineHeight: 1.15 }}>
            代码与文档直达
          </div>
          <div style={{ fontSize: 68, fontWeight: 700, color: '#7cc4ff', lineHeight: 1.15 }}>
            184,210 项索引
          </div>
        </div>
      </div>

      {/* Bottom caption (56px per Q11) */}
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
        }}
      >
        <div
          style={{
            padding: '14px 34px',
            borderRadius: 999,
            background: 'rgba(8, 11, 22, 0.84)',
            border: '1px solid rgba(255,255,255,0.16)',
            fontFamily: EASE_LOOK.displayFont,
            fontSize: 56,
            fontWeight: 650,
            color: '#f2f5ff',
          }}
        >
          {caption}
        </div>
      </div>
    </AbsoluteFill>
  );
};
