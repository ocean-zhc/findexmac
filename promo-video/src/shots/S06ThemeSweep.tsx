import React from 'react';
import { AbsoluteFill, Easing, Img, interpolate, staticFile, useCurrentFrame } from 'remotion';
import { EASE, ramp } from '../lib/Polish';
import { EASE_LOOK } from './theme';

export const S06_DURATION = 120; // 4.00s @ 30fps

export const S06_DEFAULTS = {
  sweepStart: 22,
  sweepDur: 34,
  trayStart: 58,
  caption: 'Liquid Glass，明暗随心切换',
};

export interface S06Props {
  sweepStart?: number;
  sweepDur?: number;
  trayStart?: number;
  caption?: string;
}

export const S06ThemeSweep: React.FC<S06Props> = ({
  sweepStart = S06_DEFAULTS.sweepStart,
  sweepDur = S06_DEFAULTS.sweepDur,
  trayStart = S06_DEFAULTS.trayStart,
  caption = S06_DEFAULTS.caption,
}) => {
  const frame = useCurrentFrame();

  // Diagonal 15-degree wipe revealing pixel-aligned Dark theme over Light theme
  const sweepT = interpolate(frame, [sweepStart, sweepStart + sweepDur], [0, 1], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
    easing: Easing.bezier(0.32, 0, 0.16, 1),
  });

  // Diagonal edge derived from a single source of truth so the luminous seam aligns 0px with clipPath
  const topXPct = interpolate(sweepT, [0, 1], [-18, 122]);
  const botXPct = topXPct - 18;
  const clipDark = `polygon(0% 0%, ${topXPct.toFixed(2)}% 0%, ${botXPct.toFixed(2)}% 100%, 0% 100%)`;

  const topXPx = (topXPct / 100) * 1920;
  const botXPx = (botXPct / 100) * 1920;
  const seamCenterX = (topXPx + botXPx) / 2;
  const seamAngleDeg = (Math.atan2(topXPx - botXPx, 1080) * 180) / Math.PI;
  const seamOpacity = interpolate(sweepT, [0, 0.08, 0.9, 1], [0, 1, 1, 0], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
  });

  // Menu bar tray glides softly into the upper right after the dark sweep completes
  const trayT = ramp(frame, trayStart, 22, EASE.snappy);
  const trayY = interpolate(trayT, [0, 1], [-52, 0]);
  const trayOpacity = interpolate(trayT, [0, 0.35], [0, 1], { extrapolateRight: 'clamp' });

  const enterFade = ramp(frame, 0, 8, EASE.out);
  const exitFade = ramp(frame, S06_DURATION - 10, 10, EASE.smooth);
  const capIn = ramp(frame, 10, 16, EASE.snappy);
  const capOut = ramp(frame, S06_DURATION - 12, 12, EASE.smooth);

  return (
    <AbsoluteFill style={{ backgroundColor: '#0f1422', opacity: enterFade * (1 - exitFade) }}>
      {/* Pixel-identical Light Liquid Glass base */}
      <Img
        src={staticFile('textures/live/findex-results-light.png')}
        style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', display: 'block' }}
      />

      {/* Pixel-identical Dark Liquid Glass revealed by diagonal 15-degree sweep */}
      <AbsoluteFill style={{ clipPath: clipDark }}>
        <Img
          src={staticFile('textures/live/findex-results-dark-aligned.png')}
          style={{ width: '100%', height: '100%', display: 'block' }}
        />
      </AbsoluteFill>

      {/* Luminous diagonal sweep seam locked identically to clipPath edge */}
      {seamOpacity > 0.01 ? (
        <div
          style={{
            position: 'absolute',
            top: -220,
            bottom: -220,
            left: seamCenterX - 7,
            width: 14,
            transform: `rotate(${seamAngleDeg.toFixed(3)}deg)`,
            transformOrigin: 'center center',
            background: 'linear-gradient(180deg, #a897f3 0%, #0a84ff 50%, #a897f3 100%)',
            boxShadow: '0 0 42px 16px rgba(10,132,255,0.65), 0 0 90px 28px rgba(168,151,243,0.42)',
            opacity: seamOpacity,
            pointerEvents: 'none',
          }}
        />
      ) : null}

      {/* Real Menu Bar Tray glides in top-right aligned over preview & filter edge cleanly */}
      <div
        style={{
          position: 'absolute',
          right: 14,
          top: 56,
          width: 392,
          borderRadius: 24,
          overflow: 'hidden',
          opacity: trayOpacity,
          transform: `translate3d(0px, ${trayY.toFixed(1)}px, 0px)`,
          border: '1.5px solid rgba(255,255,255,0.24)',
          boxShadow:
            '0 32px 84px rgba(0,0,0,0.68), 0 0 44px rgba(10,132,255,0.24)',
        }}
      >
        <Img
          src={staticFile('textures/live/findex-tray-dark.png')}
          style={{ width: '100%', height: 'auto', display: 'block' }}
        />
      </div>

      {/* Mode pill tag (top-left clear spot, >= 32px per Q11) */}
      <div
        style={{
          position: 'absolute',
          left: 44,
          bottom: 162,
          padding: '10px 24px',
          borderRadius: 999,
          background: sweepT > 0.45 ? 'rgba(10,14,28,0.82)' : 'rgba(255,255,255,0.86)',
          color: sweepT > 0.45 ? '#dbeafe' : '#0f172a',
          border:
            sweepT > 0.45
              ? '1px solid rgba(10,132,255,0.5)'
              : '1px solid rgba(15,23,42,0.16)',
          fontFamily: EASE_LOOK.monoFont,
          fontSize: 32,
          fontWeight: 600,
        }}
      >
        {sweepT > 0.45 ? 'Dark · Liquid Glass' : 'Light · Liquid Glass'}
      </div>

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
