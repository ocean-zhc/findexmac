import React from 'react';
import { AbsoluteFill, Img, interpolate, staticFile, useCurrentFrame } from 'remotion';
import { Dust, EASE_LOOK, FINDEX_LOOK, Stage, alpha } from './theme';
import { EASE, FONT, ramp } from '../lib/Polish';

export const S01_DURATION = 135; // 4.50s @ 30fps

export const S01_DEFAULTS = {
  brandTitle: 'Findex 寻迹',
  query: 'compute_rrf_score',
  hotkey: '⇧⌘Space',
  caption: '按下 ⇧⌘Space，万千文件即刻寻迹',
  subline: '0.12 ms · EmbeddingGemma 2 + Rust Disk Index',
  typeStart: 42,
  typeStep: 3,
};

export interface S01Props {
  brandTitle?: string;
  query?: string;
  hotkey?: string;
  caption?: string;
  subline?: string;
  typeStart?: number;
  typeStep?: number;
}

const WAVE_BARS = [0.35, 0.72, 1.0, 0.62, 0.85, 0.44, 0.78];

export const S01HeroPill: React.FC<S01Props> = ({
  brandTitle = S01_DEFAULTS.brandTitle,
  query = S01_DEFAULTS.query,
  hotkey = S01_DEFAULTS.hotkey,
  caption = S01_DEFAULTS.caption,
  subline = S01_DEFAULTS.subline,
  typeStart = S01_DEFAULTS.typeStart,
  typeStep = S01_DEFAULTS.typeStep,
}) => {
  const frame = useCurrentFrame();

  // Brand lockup: icon rise + letterspace materialize (settles by f28, holds > 100f!)
  const iconIn = ramp(frame, 4, 22, EASE.snappy);
  const wordIn = ramp(frame, 10, 22, EASE.out);
  const letterTrack = interpolate(wordIn, [0, 1], [0.22, -0.025]);

  // Liquid Glass search pill floats in gently and expands from compact circle-capsule
  const pillIn = ramp(frame, 20, 24, EASE.snappy);
  const pillW = interpolate(pillIn, [0, 1], [540, 1140]);
  const pillGlow = 0.24 + 0.08 * Math.sin(frame / 16);

  // Typing query inside the glass pill
  const typedCount =
    frame < typeStart
      ? 0
      : Math.min(query.length, Math.floor((frame - typeStart) / typeStep) + 1);
  const typedEnd = typeStart + query.length * typeStep;
  const isTyping = frame >= typeStart && frame <= typedEnd + 4;
  const caretOn =
    frame >= typeStart - 6 &&
    (frame <= typedEnd + 6 || Math.floor((frame - (typedEnd + 6)) / 9) % 2 === 0);

  // Caption & subline rise after pill settles
  const capIn = ramp(frame, 58, 22, EASE.snappy);
  const subIn = ramp(frame, 70, 20, EASE.out);

  // Clean fade out last 10f to hand off smoothly to full-frame UI
  const exitT = ramp(frame, S01_DURATION - 10, 10, EASE.smooth);
  const contentOpacity = 1 - exitT;
  const contentScale = 1 + 0.03 * exitT;

  return (
    <AbsoluteFill style={{ backgroundColor: '#06070d' }}>
      <Stage
        look={FINDEX_LOOK}
        keyLight={{ x: 0.5, y: 0.24 }}
        fill={{ x: 0.82, y: 0.86 }}
        intensity={1.05}
        breathe={0.5}
        grain={0.07}
        vignette={0.48}
      >
        {/* Subtle vertical fluted curtain echoed from Night Glass website */}
        <div
          style={{
            position: 'absolute',
            inset: 0,
            background:
              'repeating-linear-gradient(90deg, rgba(255,255,255,0.024) 0px, rgba(255,255,255,0) 28px, rgba(255,255,255,0.024) 56px)',
            maskImage:
              'radial-gradient(ellipse 72% 76% at 50% 42%, #000 28%, transparent 88%)',
            WebkitMaskImage:
              'radial-gradient(ellipse 72% 76% at 50% 42%, #000 28%, transparent 88%)',
            opacity: 0.72,
          }}
        />
        <Dust look={FINDEX_LOOK} count={28} seed={7} drift={0.22} opacity={0.42} color="#a897f3" />
      </Stage>

      <AbsoluteFill
        style={{
          justifyContent: 'center',
          alignItems: 'center',
          flexDirection: 'column',
          opacity: contentOpacity,
          transform: `scale(${contentScale.toFixed(4)})`,
          fontFamily: EASE_LOOK.displayFont,
        }}
      >
        {/* Brand Icon + Wordmark */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: 24,
            marginBottom: 46,
            opacity: iconIn,
            transform: `translateY(${((1 - iconIn) * 26).toFixed(1)}px)`,
          }}
        >
          <Img
            src={staticFile('textures/findex-icon.png')}
            style={{
              width: 88,
              height: 88,
              borderRadius: 22,
              boxShadow:
                '0 18px 46px rgba(10,132,255,0.34), 0 0 0 1px rgba(255,255,255,0.22)',
            }}
          />
          <span
            style={{
              fontSize: 78,
              fontWeight: 700,
              color: '#f2f5ff',
              letterSpacing: `${letterTrack.toFixed(4)}em`,
              lineHeight: 1.05,
              opacity: wordIn,
              filter: wordIn < 1 ? `blur(${((1 - wordIn) * 6).toFixed(2)}px)` : undefined,
            }}
          >
            {brandTitle}
          </span>
        </div>

        {/* Liquid Glass Command Pill */}
        <div
          style={{
            width: pillW,
            height: 120,
            borderRadius: 999,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            padding: '0 36px',
            boxSizing: 'border-box',
            opacity: pillIn,
            transform: `translateY(${((1 - pillIn) * 34).toFixed(1)}px)`,
            background:
              'linear-gradient(135deg, rgba(255,255,255,0.14) 0%, rgba(255,255,255,0.05) 100%)',
            border: '1.5px solid rgba(255,255,255,0.24)',
            boxShadow: `inset 0 1px 0 rgba(255,255,255,0.34), 0 32px 86px rgba(0,0,0,0.58), 0 0 72px ${alpha('#0a84ff', pillGlow)}`,
            overflow: 'hidden',
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: 26, minWidth: 0 }}>
            <span
              style={{
                padding: '12px 20px',
                borderRadius: 16,
                background: 'rgba(10,132,255,0.24)',
                border: '1px solid rgba(10,132,255,0.5)',
                color: '#e5f0ff',
                fontFamily: FONT.mono,
                fontSize: 32,
                fontWeight: 600,
                letterSpacing: '0.02em',
                whiteSpace: 'nowrap',
                flexShrink: 0,
              }}
            >
              {hotkey}
            </span>

            <span
              style={{
                fontFamily: FONT.mono,
                fontSize: 44,
                color: typedCount > 0 ? '#f2f5ff' : 'rgba(242,245,255,0.38)',
                letterSpacing: '-0.01em',
                whiteSpace: 'nowrap',
                display: 'inline-flex',
                alignItems: 'center',
              }}
            >
              <span>{typedCount > 0 ? query.slice(0, typedCount) : '语义、内容或文件名'}</span>
              {caretOn ? (
                <span
                  style={{
                    display: 'inline-block',
                    width: 4,
                    height: 48,
                    marginLeft: 6,
                    borderRadius: 2,
                    background: '#0a84ff',
                    boxShadow: '0 0 16px rgba(10,132,255,0.9)',
                  }}
                />
              ) : null}
            </span>
          </div>

          {/* Subtle signal meter responding deterministically to typing activity */}
          <div style={{ display: 'flex', alignItems: 'center', gap: 7, flexShrink: 0 }}>
            {WAVE_BARS.map((base, i) => {
              const pulse = isTyping
                ? 0.45 + 0.55 * Math.abs(Math.sin(frame * 0.45 + i * 1.1))
                : 0.28 + 0.14 * Math.abs(Math.sin(frame * 0.12 + i * 0.9));
              const h = 14 + Math.round(base * pulse * 36);
              return (
                <span
                  key={i}
                  style={{
                    width: 6,
                    height: h,
                    borderRadius: 99,
                    background: i % 2 === 0 ? '#0a84ff' : '#a897f3',
                    opacity: 0.55 + pulse * 0.45,
                  }}
                />
              );
            })}
          </div>
        </div>

        {/* Main Caption (>= 56px per Q11) */}
        <div
          style={{
            marginTop: 66,
            fontSize: 58,
            fontWeight: 650,
            letterSpacing: '-0.018em',
            color: '#eef3ff',
            opacity: capIn,
            transform: `translateY(${((1 - capIn) * 20).toFixed(1)}px)`,
          }}
        >
          {caption}
        </div>

        {/* Auxiliary line (>= 32px per Q11) */}
        <div
          style={{
            marginTop: 22,
            fontSize: 34,
            fontWeight: 500,
            fontFamily: FONT.mono,
            color: '#a9b4d0',
            opacity: subIn,
            transform: `translateY(${((1 - subIn) * 14).toFixed(1)}px)`,
          }}
        >
          <span style={{ color: '#a897f3' }}>{subline.split(' · ')[0]}</span>
          <span> · {subline.split(' · ')[1]}</span>
        </div>
      </AbsoluteFill>
    </AbsoluteFill>
  );
};
