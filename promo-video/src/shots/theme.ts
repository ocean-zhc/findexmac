import { LOOKS, type Look, Stage, Dust, alpha } from '../lib/Look';

export { Stage, Dust, alpha };

export const FINDEX_LOOK: Look = {
  ...LOOKS.midnight,
  bg: ['#0f1422', '#0b0d18', '#06070d'],
  light: '#0a84ff',
  surface: '#111827',
  surface2: '#172036',
  line: 'rgba(160,195,255,0.14)',
  ink: '#f2f5ff',
  ink2: '#a9b4d0',
  ink3: '#7a87a6',
  accent: '#0a84ff',
  accent2: '#a897f3',
  onAccent: '#ffffff',
  shadow: '#000208',
};

export const EASE_LOOK = {
  displayFont:
    '-apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "Helvetica Neue", sans-serif',
  monoFont: '"SF Mono", "JetBrains Mono", Menlo, monospace',
};
