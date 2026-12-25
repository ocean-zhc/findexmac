// origin: template/src/aifl/DigitRoll.tsx（模板片同源组件）
import { interpolate, useCurrentFrame, Easing } from 'remotion';

const DIGITS = '0123456789';

/** Odometer-style digit column roll for monospace numerals. */
export const DigitRoll: React.FC<{
  value: string;
  delay?: number;
  fontSize?: number;
  color?: string;
  stepDelay?: number;
  rollFrames?: number;
}> = ({
  value,
  delay = 0,
  fontSize = 30,
  color = 'oklch(52% 0.115 65)',
  stepDelay = 2,
  rollFrames = 16,
}) => {
  const frame = useCurrentFrame();
  const lineH = Math.round(fontSize * 1.24);
  return (
    <span
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        overflow: 'hidden',
        height: lineH,
        verticalAlign: 'middle',
        maskImage:
          'linear-gradient(to bottom, transparent 0%, #000 16%, #000 84%, transparent 100%)',
        WebkitMaskImage:
          'linear-gradient(to bottom, transparent 0%, #000 16%, #000 84%, transparent 100%)',
      }}
    >
      {value.split('').map((ch, i) => {
        const target = DIGITS.indexOf(ch);
        if (target < 0) {
          return (
            <span
              key={i}
              style={{
                fontSize,
                lineHeight: `${lineH}px`,
                color,
                display: 'inline-block',
                height: lineH,
              }}
            >
              {ch}
            </span>
          );
        }
        const t = interpolate(frame, [delay + i * stepDelay, delay + i * stepDelay + rollFrames], [0, 1], {
          extrapolateLeft: 'clamp',
          extrapolateRight: 'clamp',
          easing: Easing.bezier(0.22, 0.9, 0.25, 1),
        });
        const offset = (10 + target) * t * lineH;
        return (
          <span key={i} style={{ display: 'inline-block', height: lineH }}>
            <span style={{ display: 'block', transform: `translateY(${-offset}px)` }}>
              {(DIGITS + DIGITS).split('').map((d, j) => (
                <span
                  key={j}
                  style={{
                    display: 'block',
                    fontSize,
                    lineHeight: `${lineH}px`,
                    height: lineH,
                    color,
                    fontVariantNumeric: 'tabular-nums',
                  }}
                >
                  {d}
                </span>
              ))}
            </span>
          </span>
        );
      })}
    </span>
  );
};
