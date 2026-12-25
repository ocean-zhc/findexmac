import React from 'react';
import { AbsoluteFill, interpolate, useCurrentFrame, Easing } from 'remotion';
import { DigitRoll } from '../lib/DigitRoll';
import { FONT, ramp } from '../lib/Polish';
import { EASE_LOOK, FINDEX_LOOK, Stage } from './theme';

export const S03_DURATION = 75; // 2.50s @ 30fps (37f settled hold after DigitRoll/underline >= R1 30f!)

export const S03_DEFAULTS = {
  line1: '语义理解，',
  line2Prefix: '与',
  line2Accent: '0.12 ms',
  line2Suffix: '全盘极速并轨。',
  digits: '184,210',
  subText: '个全盘文件实时索引 · 零云端上传',
};

export interface S03Props {
  line1?: string;
  line2Prefix?: string;
  line2Accent?: string;
  line2Suffix?: string;
  digits?: string;
  subText?: string;
}

export const S03TitleSpeed: React.FC<S03Props> = ({
  line1 = S03_DEFAULTS.line1,
  line2Prefix = S03_DEFAULTS.line2Prefix,
  line2Accent = S03_DEFAULTS.line2Accent,
  line2Suffix = S03_DEFAULTS.line2Suffix,
  digits = S03_DEFAULTS.digits,
  subText = S03_DEFAULTS.subText,
}) => {
  const frame = useCurrentFrame();

  const words: { text: string; accent?: boolean; br?: boolean; mono?: boolean }[] = [
    { text: line1, br: true },
    { text: line2Prefix },
    { text: line2Accent, accent: true, mono: true },
    { text: line2Suffix },
  ];

  const fadeOut = interpolate(frame, [S03_DURATION - 8, S03_DURATION], [1, 0], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
  });
  const underline = interpolate(frame, [14, 30], [0, 1], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
    easing: Easing.bezier(0.3, 0, 0.2, 1),
  });
  const subT = ramp(frame, 8, 12);

  return (
    <AbsoluteFill style={{ opacity: fadeOut, backgroundColor: '#06070d' }}>
      <Stage
        look={FINDEX_LOOK}
        keyLight={{ x: 0.5, y: 0.42 }}
        fill={{ x: 0.22, y: 0.85 }}
        intensity={1.08}
        grain={0.11}
        vignette={0.46}
      />
      <AbsoluteFill
        style={{
          justifyContent: 'center',
          alignItems: 'center',
          fontFamily: EASE_LOOK.displayFont,
        }}
      >
        <div style={{ textAlign: 'center', maxWidth: 1620 }}>
          <div
            style={{
              fontSize: 102,
              fontWeight: 700,
              lineHeight: 1.18,
              color: '#f2f5ff',
              letterSpacing: '-0.025em',
              display: 'flex',
              flexWrap: 'wrap',
              justifyContent: 'center',
              alignItems: 'baseline',
              columnGap: '0.2em',
            }}
          >
            {words.map((w, i) => {
              const delay = 2 + i * 4;
              const t = interpolate(frame, [delay, delay + 9], [0, 1], {
                extrapolateLeft: 'clamp',
                extrapolateRight: 'clamp',
                easing: Easing.bezier(0.2, 0.75, 0.3, 1),
              });
              return (
                <React.Fragment key={i}>
                  <span
                    style={{
                      opacity: t,
                      transform: `scale(${(1.24 - 0.24 * t).toFixed(4)})`,
                      filter: t < 0.99 ? `blur(${((1 - t) * 7).toFixed(2)}px)` : undefined,
                      display: 'inline-block',
                      fontFamily: w.mono ? FONT.mono : EASE_LOOK.displayFont,
                      color: w.accent ? '#a897f3' : '#f2f5ff',
                    }}
                  >
                    {w.text}
                  </span>
                  {w.br ? <span style={{ flexBasis: '100%', height: 0 }} /> : null}
                </React.Fragment>
              );
            })}
          </div>

          <div
            style={{
              height: 6,
              width: 240,
              margin: '42px auto 0',
              borderRadius: 3,
              background: 'linear-gradient(90deg, #0a84ff, #a897f3)',
              transform: `scaleX(${underline.toFixed(4)})`,
            }}
          />

          <div
            style={{
              fontFamily: FONT.mono,
              fontSize: 34,
              letterSpacing: '0.04em',
              color: '#a9b4d0',
              marginTop: 38,
              opacity: subT,
              display: 'flex',
              justifyContent: 'center',
              alignItems: 'center',
              gap: '0.35em',
            }}
          >
            <DigitRoll value={digits} delay={2} stepDelay={2} rollFrames={14} fontSize={40} color="#7cc4ff" />
            <span style={{ fontFamily: EASE_LOOK.displayFont, fontWeight: 500 }}>{subText}</span>
          </div>
        </div>
      </AbsoluteFill>
    </AbsoluteFill>
  );
};
