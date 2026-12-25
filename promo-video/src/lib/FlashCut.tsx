// origin: template/src/aifl/FlashCut.tsx（模板片同源组件）
import { AbsoluteFill, interpolate, useCurrentFrame } from 'remotion';

/** Bright-field cut: a warm-white bloom that flashes over the hard cut. */
export const FlashCut: React.FC<{ duration?: number; tint?: 'warm' | 'cool' }> = ({
  duration = 10,
  tint = 'cool',
}) => {
  const frame = useCurrentFrame();
  const o = interpolate(frame, [0, duration * 0.4, duration], [0, 0.85, 0], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
  });
  const bg =
    tint === 'warm'
      ? 'radial-gradient(ellipse at 50% 45%, rgba(255,248,235,0.98), rgba(255,244,224,0.55) 55%, transparent 80%)'
      : 'radial-gradient(ellipse at 50% 45%, rgba(226,240,255,0.96), rgba(146,184,255,0.48) 55%, transparent 80%)';
  return (
    <AbsoluteFill
      style={{
        pointerEvents: 'none',
        opacity: o,
        background: bg,
      }}
    />
  );
};
