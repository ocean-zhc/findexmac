import React from 'react';
import { AbsoluteFill, Easing, Img, interpolate, staticFile, useCurrentFrame } from 'remotion';
import { EASE, FONT, ramp } from '../lib/Polish';
import { Dust, EASE_LOOK, FINDEX_LOOK, Stage } from './theme';

export const S07_DURATION = 140; // 4.67s @ 30fps (40f settled hold after subline settles >= R1 30f!)

export const S07_DEFAULTS = {
  title: 'EmbeddingGemma 2 · Rust Disk Index',
  subtitle: 'Apple Metal 本地运行 · 隐私不离本机',
};

export interface S07Props {
  title?: string;
  subtitle?: string;
}

const HUB = { x: 960, y: 455 };

const SOURCES = [
  {
    id: 'pdf',
    label: 'PDF 第 4 页',
    file: 'Q4-Architecture.pdf',
    color: '#a897f3',
    start: { x: 320, y: 205 },
    ctrl: { x: 560, y: 120 },
  },
  {
    id: 'code',
    label: 'Rust 符号',
    file: 'session.rs:142',
    color: '#0a84ff',
    start: { x: 1600, y: 205 },
    ctrl: { x: 1360, y: 120 },
  },
  {
    id: 'shot',
    label: '截图 OCR',
    file: 'Liquid Glass UI.png',
    color: '#3ee6d0',
    start: { x: 320, y: 710 },
    ctrl: { x: 560, y: 800 },
  },
  {
    id: 'video',
    label: '视频 0:42',
    file: 'demo-keynote.mp4',
    color: '#7cc4ff',
    start: { x: 1600, y: 710 },
    ctrl: { x: 1360, y: 800 },
  },
];

function quadPoint(
  p0: { x: number; y: number },
  c: { x: number; y: number },
  p2: { x: number; y: number },
  t: number,
) {
  const mt = 1 - t;
  return {
    x: mt * mt * p0.x + 2 * mt * t * c.x + t * t * p2.x,
    y: mt * mt * p0.y + 2 * mt * t * c.y + t * t * p2.y,
  };
}

export const S07Converge: React.FC<S07Props> = ({
  title = S07_DEFAULTS.title,
  subtitle = S07_DEFAULTS.subtitle,
}) => {
  const frame = useCurrentFrame();

  const enterFade = ramp(frame, 0, 8, EASE.out);
  const exitFade = ramp(frame, S07_DURATION - 10, 10, EASE.smooth);

  // Cards enter 0..16f, converge 20..56f along quadratic Bezier arcs so headline & subline hold >= 38f
  const convergeStart = 20;
  const convergeEnd = 56;
  const mergeT = interpolate(frame, [convergeStart, convergeEnd], [0, 1], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
    easing: Easing.bezier(0.5, 0, 0.2, 1),
  });

  // Hub pulse + single expanding ring on arrival
  const pulse = interpolate(frame, [convergeEnd - 4, convergeEnd + 4, convergeEnd + 18], [1, 1.18, 1], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
    easing: Easing.out(Easing.cubic),
  });
  const ringT = interpolate(frame, [convergeEnd - 2, convergeEnd + 28], [0, 1], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
    easing: Easing.out(Easing.cubic),
  });

  const titleIn = ramp(frame, convergeEnd + 2, 22, EASE.snappy);
  const subIn = ramp(frame, convergeEnd + 12, 20, EASE.out);

  return (
    <AbsoluteFill style={{ backgroundColor: '#06070d', opacity: enterFade * (1 - exitFade) }}>
      <Stage
        look={FINDEX_LOOK}
        keyLight={{ x: 0.5, y: 0.42 }}
        fill={{ x: 0.2, y: 0.78 }}
        intensity={1.06}
        grain={0.11}
        vignette={0.48}
      >
        <Dust look={FINDEX_LOOK} count={24} seed={19} drift={0.2} opacity={0.38} color="#7cc4ff" />
      </Stage>

      {/* Curved Bezier stream lines */}
      <svg
        width={1920}
        height={1080}
        viewBox="0 0 1920 1080"
        style={{ position: 'absolute', inset: 0, pointerEvents: 'none' }}
      >
        {SOURCES.map((s) => {
          const drawT = interpolate(frame, [8, convergeEnd], [0, 1], {
            extrapolateLeft: 'clamp',
            extrapolateRight: 'clamp',
            easing: Easing.bezier(0.35, 0, 0.25, 1),
          });
          const d = `M ${s.start.x} ${s.start.y} Q ${s.ctrl.x} ${s.ctrl.y} ${HUB.x} ${HUB.y}`;
          const lineFade = interpolate(frame, [convergeEnd + 6, convergeEnd + 22], [1, 0.06], {
            extrapolateLeft: 'clamp',
            extrapolateRight: 'clamp',
          });
          return (
            <path
              key={s.id}
              d={d}
              fill="none"
              stroke={s.color}
              strokeWidth={3}
              strokeLinecap="round"
              pathLength={1}
              strokeDasharray="1"
              strokeDashoffset={1 - drawT}
              opacity={0.72 * lineFade}
            />
          );
        })}
      </svg>

      {/* Expanding confirmation ring at merge moment */}
      {ringT > 0.01 && ringT < 0.99 ? (
        <div
          style={{
            position: 'absolute',
            left: HUB.x - 180 * (0.4 + ringT * 1.4),
            top: HUB.y - 180 * (0.4 + ringT * 1.4),
            width: 360 * (0.4 + ringT * 1.4),
            height: 360 * (0.4 + ringT * 1.4),
            borderRadius: '50%',
            border: '2.5px solid #a897f3',
            boxShadow: '0 0 42px rgba(10,132,255,0.45)',
            opacity: 1 - ringT,
            pointerEvents: 'none',
          }}
        />
      ) : null}

      {/* 4 Real Multimodal Source Cards converging along Bezier paths */}
      {SOURCES.map((s, idx) => {
        const cardIn = ramp(frame, idx * 3, 14, EASE.snappy);
        const pos = quadPoint(s.start, s.ctrl, HUB, mergeT);
        const scale = interpolate(mergeT, [0, 0.85, 1], [1, 0.72, 0.2]);
        const op = cardIn * interpolate(mergeT, [0.72, 1], [1, 0], { extrapolateLeft: 'clamp' });
        if (op <= 0.01) return null;
        return (
          <div
            key={s.id}
            style={{
              position: 'absolute',
              left: pos.x - 255,
              top: pos.y - 68,
              width: 510,
              padding: '22px 28px',
              boxSizing: 'border-box',
              borderRadius: 20,
              background:
                'linear-gradient(135deg, rgba(22,30,52,0.92) 0%, rgba(12,17,32,0.88) 100%)',
              border: `1.5px solid ${s.color}`,
              boxShadow: `0 22px 54px rgba(0,0,0,0.52), 0 0 28px ${s.color}40`,
              transform: `scale(${scale.toFixed(4)})`,
              opacity: op,
              fontFamily: EASE_LOOK.displayFont,
            }}
          >
            <div style={{ fontSize: 34, fontWeight: 700, color: s.color, marginBottom: 8 }}>
              {s.label}
            </div>
            <div
              style={{
                fontSize: 32,
                fontFamily: FONT.mono,
                color: '#d8e3f8',
                whiteSpace: 'nowrap',
                overflow: 'hidden',
                textOverflow: 'ellipsis',
              }}
            >
              {s.file}
            </div>
          </div>
        );
      })}

      {/* Central Local Findex Icon Hub */}
      <div
        style={{
          position: 'absolute',
          left: HUB.x - 78,
          top: HUB.y - 78,
          width: 156,
          height: 156,
          borderRadius: 36,
          transform: `scale(${pulse.toFixed(4)})`,
          boxShadow:
            '0 28px 72px rgba(10,132,255,0.42), 0 0 0 1.5px rgba(255,255,255,0.28), 0 0 90px rgba(168,151,243,0.34)',
          overflow: 'hidden',
        }}
      >
        <Img
          src={staticFile('textures/findex-icon.png')}
          style={{ width: '100%', height: '100%', display: 'block' }}
        />
      </div>

      {/* Headline + subtitle revealed after merge (holds >= 28f) */}
      <div
        style={{
          position: 'absolute',
          left: 0,
          right: 0,
          top: 660,
          textAlign: 'center',
          fontFamily: EASE_LOOK.displayFont,
        }}
      >
        <div
          style={{
            fontSize: 64,
            fontWeight: 700,
            letterSpacing: '-0.02em',
            color: '#f2f5ff',
            opacity: titleIn,
            transform: `translateY(${((1 - titleIn) * 24).toFixed(1)}px)`,
          }}
        >
          {title}
        </div>
        <div
          style={{
            marginTop: 22,
            fontSize: 36,
            fontWeight: 500,
            color: '#a9b4d0',
            opacity: subIn,
            transform: `translateY(${((1 - subIn) * 16).toFixed(1)}px)`,
          }}
        >
          {subtitle}
        </div>
      </div>
    </AbsoluteFill>
  );
};
