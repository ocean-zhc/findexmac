import React from 'react';
import { AbsoluteFill, Easing, Img, Sequence, interpolate, staticFile, useCurrentFrame } from 'remotion';
import { PageCam2D, type CamKey2D } from '../lib/PageCam2D';
import { FlashCut } from '../lib/FlashCut';
import { SpeedBlur, velocity } from '../lib/Polish';
import layout from '../live-layout.json';
import { EASE_LOOK } from './theme';

export const S04_DURATION = 120; // 4.00s @ 30fps

const rows = layout.rows;
const sessionIdx = layout.sessionIdx >= 0 ? layout.sessionIdx : 0;
const sessionRow = rows[sessionIdx];
const FIRST_SLOT = { x: rows[0].x, y: rows[0].y };
const CLICK_C = { x: FIRST_SLOT.x + 280, y: FIRST_SLOT.y + sessionRow.h / 2 };

export const S04_DEFAULTS = {
  query: 'compute_rrf',
  typeStart: 10,
  typeStep: 3,
  filterStart: 54,
  clickFrame: 86,
  caption: '逐键实时收敛，瞬间命中目标',
};

export interface S04Props {
  query?: string;
  typeStart?: number;
  typeStep?: number;
  filterStart?: number;
  clickFrame?: number;
  caption?: string;
}

const CAM_EASE = Easing.bezier(0.33, 0, 0.15, 1);

export const S04TypeFilter: React.FC<S04Props> = ({
  query = S04_DEFAULTS.query,
  typeStart = S04_DEFAULTS.typeStart,
  typeStep = S04_DEFAULTS.typeStep,
  filterStart = S04_DEFAULTS.filterStart,
  clickFrame = S04_DEFAULTS.clickFrame,
  caption = S04_DEFAULTS.caption,
}) => {
  const frame = useCurrentFrame();

  const searchCenter = {
    x: layout.searchBox.x + 220,
    y: layout.searchBox.y + 84,
  };

  // Follow the action: tight on search input while typing -> pull back to full window -> gentle push keeping left margins intact
  const CAM_KEYS: CamKey2D[] = [
    { frame: 0, cx: searchCenter.x, cy: searchCenter.y, zoom: 1.72 },
    { frame: 44, cx: searchCenter.x, cy: searchCenter.y, zoom: 1.72 },
    { frame: 58, cx: 960, cy: 540, zoom: 1.0 },
    { frame: 82, cx: 960, cy: 540, zoom: 1.0 },
    { frame: S04_DURATION - 1, cx: 780, cy: 292, zoom: 1.24 },
  ];

  const camZoom = (f: number) => {
    for (let i = 0; i < CAM_KEYS.length - 1; i++) {
      const a = CAM_KEYS[i];
      const b = CAM_KEYS[i + 1];
      if (f >= a.frame && f <= b.frame) {
        const t = interpolate(f, [a.frame, b.frame], [0, 1], {
          extrapolateLeft: 'clamp',
          extrapolateRight: 'clamp',
          easing: CAM_EASE,
        });
        return a.zoom + (b.zoom - a.zoom) * t;
      }
    }
    return 1;
  };

  const typedCount =
    frame < typeStart
      ? 0
      : Math.min(query.length, Math.floor((frame - typeStart) / typeStep) + 1);
  const caretEnd = typeStart + query.length * typeStep + 18;
  const caretOn =
    frame >= typeStart - 2 &&
    frame <= clickFrame + 10 &&
    (frame <= caretEnd || Math.floor((frame - caretEnd) / 8) % 2 === 0);

  const focusRing = interpolate(frame, [typeStart - 6, typeStart - 1, clickFrame, clickFrame + 8], [0, 1, 1, 0], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
  });

  // Target row slides up smoothly into slot 0
  const slideAt = (f: number) =>
    interpolate(f, [filterStart, filterStart + 14], [0, 1], {
      extrapolateLeft: 'clamp',
      extrapolateRight: 'clamp',
      easing: Easing.bezier(0.35, 0, 0.2, 1),
    });
  const slideT = slideAt(frame);
  const slideVy = velocity((f) => (FIRST_SLOT.y - sessionRow.y) * slideAt(f), frame);
  const slideDy = (FIRST_SLOT.y - sessionRow.y) * slideT;
  const float = Math.sin(slideT * Math.PI);

  // macOS cursor glides on a soft arc from right side down to the target row
  const ptrFrom = { x: 1080, y: 120 };
  const ptrT = interpolate(frame, [62, clickFrame - 3], [0, 1], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
    easing: Easing.bezier(0.45, 0, 0.2, 1),
  });
  const ptrX = ptrFrom.x + (CLICK_C.x - ptrFrom.x) * ptrT;
  const ptrY = ptrFrom.y + (CLICK_C.y - ptrFrom.y) * ptrT + Math.sin(ptrT * Math.PI) * 58;
  const ptrO = interpolate(frame, [58, 64, clickFrame + 8, clickFrame + 16], [0, 1, 1, 0], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
  });
  const ptrPress = interpolate(frame, [clickFrame - 1, clickFrame + 1, clickFrame + 5], [1, 0.85, 1], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
  });
  const ptrScale = (1 / camZoom(frame)) * ptrPress;

  const capIn = interpolate(frame, [58, 68, S04_DURATION - 16, S04_DURATION - 6], [0, 1, 1, 0], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
  });

  return (
    <AbsoluteFill style={{ backgroundColor: '#0b0e18' }}>
      <PageCam2D
        src="textures/live/findex-results-empty-dark.png"
        pageH={layout.pageH}
        keys={CAM_KEYS}
        bg="#0b0e18"
      >
        {/* Non-target rows sink and blur away in reading order */}
        {rows.map((r, i) => {
          if (i === sessionIdx) return null;
          const outCue = filterStart + i * 2;
          if (frame >= outCue + 10) return null;
          const outT = interpolate(frame, [outCue, outCue + 10], [0, 1], {
            extrapolateLeft: 'clamp',
            extrapolateRight: 'clamp',
            easing: Easing.inOut(Easing.quad),
          });
          return (
            <div
              key={r.file}
              style={{
                position: 'absolute',
                left: r.x - 2,
                top: r.y - 2,
                width: r.w + 4,
                height: r.h + 4,
                transform: `translate3d(0px, ${(12 * outT).toFixed(1)}px, 0px) scale(${(1 - 0.015 * outT).toFixed(4)})`,
                opacity: 1 - outT,
                filter: outT > 0.02 ? `blur(${(2.4 * outT).toFixed(2)}px)` : undefined,
                borderRadius: 14,
                overflow: 'hidden',
              }}
            >
              <Img
                src={staticFile(`textures/live/${r.file}`)}
                style={{ width: '100%', height: '100%', display: 'block' }}
              />
            </div>
          );
        })}

        {/* Target row (session.rs) slides up with vertical SpeedBlur */}
        <SpeedBlur vx={0} vy={slideVy} amount={0.08} max={8} style={{ zIndex: 2 }}>
          <div
            style={{
              position: 'absolute',
              left: sessionRow.x - 2,
              top: sessionRow.y - 2,
              width: sessionRow.w + 4,
              height: sessionRow.h + 4,
              transform: `translate3d(0px, ${slideDy.toFixed(1)}px, 0px) scale(${(1 + 0.018 * float).toFixed(4)})`,
              transformOrigin: 'center center',
              borderRadius: 14,
              overflow: 'hidden',
              boxShadow: `0 ${Math.round(6 + 22 * float)}px ${Math.round(18 + 34 * float)}px rgba(0,0,0,${(0.24 + 0.25 * float).toFixed(3)})`,
            }}
          >
            <Img
              src={staticFile('textures/live/card-session-4x.png')}
              style={{ width: '100%', height: '100%', display: 'block' }}
            />
          </div>
        </SpeedBlur>

        {/* Blue Liquid Glass focus ring (NO opaque gray patch needed; empty-dark base has native glass gradient!) */}
        <div
          style={{
            position: 'absolute',
            left: layout.searchBox.x - 2,
            top: layout.searchBox.y - 2,
            width: layout.searchBox.w + 4,
            height: layout.searchBox.h + 4,
            borderRadius: 22,
            boxSizing: 'border-box',
            border: '2px solid rgba(10, 132, 255, 0.85)',
            boxShadow: '0 0 0 5px rgba(10, 132, 255, 0.2), 0 0 28px rgba(10, 132, 255, 0.25)',
            opacity: focusRing,
            pointerEvents: 'none',
          }}
        />
        {/* Coherent bottom-left status count badge after filtering converges */}
        {frame >= filterStart + 6 ? (
          <div
            style={{
              position: 'absolute',
              left: 12,
              bottom: 10,
              height: 28,
              padding: '0 10px',
              borderRadius: 8,
              display: 'inline-flex',
              alignItems: 'center',
              background: '#0f1422',
              color: '#9fb0d0',
              fontFamily: '"SF Pro Text", "PingFang SC", sans-serif',
              fontSize: 13,
              fontWeight: 500,
              opacity: interpolate(frame, [filterStart + 6, filterStart + 14], [0, 1], {
                extrapolateLeft: 'clamp',
                extrapolateRight: 'clamp',
              }),
              pointerEvents: 'none',
            }}
          >
            1 个结果 · 0.12 毫秒
          </div>
        ) : null}
        {/* Typed query text */}
        <div
          style={{
            position: 'absolute',
            left: layout.searchInput.x + 2,
            top: layout.searchInput.y,
            height: layout.searchInput.h,
            display: 'flex',
            alignItems: 'center',
            fontFamily: '"SF Mono", "JetBrains Mono", Menlo, monospace',
            fontSize: 20,
            fontWeight: 500,
            color: '#f2f5ff',
            letterSpacing: '0.01em',
            pointerEvents: 'none',
          }}
        >
          <span>{query.slice(0, typedCount)}</span>
          {caretOn ? (
            <span
              style={{
                display: 'inline-block',
                width: 2,
                height: 22,
                marginLeft: 2,
                borderRadius: 1,
                background: '#0a84ff',
                boxShadow: '0 0 8px #0a84ff',
              }}
            />
          ) : null}
        </div>

        {/* Concentric click ripple rings */}
        {[0, 1].map((idx) => {
          const start = clickFrame + idx * 3;
          if (frame < start || frame > start + 14) return null;
          const t = interpolate(frame, [start, start + 14], [0, 1], {
            extrapolateLeft: 'clamp',
            extrapolateRight: 'clamp',
            easing: Easing.out(Easing.cubic),
          });
          const rad = interpolate(t, [0, 1], [16, idx === 0 ? 64 : 96]);
          return (
            <div
              key={idx}
              style={{
                position: 'absolute',
                left: CLICK_C.x - rad,
                top: CLICK_C.y - rad,
                width: rad * 2,
                height: rad * 2,
                borderRadius: '50%',
                border: `${idx === 0 ? 2.5 : 1.5}px solid #0a84ff`,
                boxShadow: idx === 0 ? '0 0 22px rgba(10,132,255,0.45)' : undefined,
                opacity: 1 - t,
                pointerEvents: 'none',
                zIndex: 5,
              }}
            />
          );
        })}

        {/* Selected outline ring after click */}
        {frame >= clickFrame + 2 ? (
          <div
            style={{
              position: 'absolute',
              left: FIRST_SLOT.x - 6,
              top: FIRST_SLOT.y - 6,
              width: sessionRow.w + 12,
              height: sessionRow.h + 12,
              borderRadius: 18,
              boxSizing: 'border-box',
              border: '3px solid #0a84ff',
              boxShadow: '0 0 0 5px rgba(10,132,255,0.16), 0 12px 36px rgba(10,132,255,0.38)',
              opacity: interpolate(frame, [clickFrame + 2, clickFrame + 6], [0.4, 1], {
                extrapolateLeft: 'clamp',
                extrapolateRight: 'clamp',
              }),
              pointerEvents: 'none',
              zIndex: 4,
            }}
          />
        ) : null}

        {/* macOS Pointer */}
        {ptrO > 0.001 ? (
          <svg
            width={28}
            height={28}
            viewBox="0 0 28 28"
            style={{
              position: 'absolute',
              left: ptrX - 2,
              top: ptrY - 1,
              zIndex: 6,
              opacity: ptrO,
              transformOrigin: '2px 1px',
              transform: `scale(${(ptrScale * 1.65).toFixed(4)})`,
              filter: 'drop-shadow(0 1px 1px rgba(0,0,0,0.45)) drop-shadow(0 4px 8px rgba(0,0,0,0.35))',
              pointerEvents: 'none',
            }}
          >
            <path
              d="M2 1 L2 23 L8 17.5 L11.5 25 L15.5 23.2 L12 15.8 L20 15 Z"
              fill="#111318"
              stroke="#ffffff"
              strokeWidth={1.6}
              strokeLinejoin="round"
            />
          </svg>
        ) : null}
      </PageCam2D>

      {/* Bottom caption */}
      <div
        style={{
          position: 'absolute',
          left: 0,
          right: 0,
          bottom: 58,
          display: 'flex',
          justifyContent: 'center',
          pointerEvents: 'none',
          opacity: capIn,
        }}
      >
        <div
          style={{
            padding: '14px 34px',
            borderRadius: 999,
            background: 'rgba(8, 11, 22, 0.82)',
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

      {/* Cool blue-white FlashCut handoff at tail */}
      <Sequence from={S04_DURATION - 10} durationInFrames={10}>
        <FlashCut duration={10} tint="cool" />
      </Sequence>
    </AbsoluteFill>
  );
};
