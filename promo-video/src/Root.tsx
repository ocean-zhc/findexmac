import { Composition } from 'remotion';
import { FindexMain, PROMO_TOTAL } from './Main';

export const Root: React.FC = () => {
  return (
    <Composition
      id="FindexPromo"
      component={FindexMain as React.FC<Record<string, unknown>>}
      defaultProps={{ bgm: true }}
      durationInFrames={PROMO_TOTAL}
      fps={30}
      width={1920}
      height={1080}
    />
  );
};
