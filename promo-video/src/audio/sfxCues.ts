export const FPS = 30;

// Measured output AAC priming offset (frames).
// Pipeline: Remotion 4.0.484 + AAC-LC + 48kHz stereo + mp4 container.
// Method: Pure-Python stdlib normalized cross-correlation against rendered WAV.
// Date: 2026-12-14.
// Uncompensated probe s01-pill-whoosh (fs-789840.mp3, startF=20):
//   xcorr = 0.9634, lag = +42.98 ms (+1.289f @ 30fps).
// Compensated multi-probe residual verification vs unshifted target frame (out/findex-promo-4k-nobgm.mp4):
//   s01-pill-whoosh (fs-789840): target=20.15f, detected=20.27f, residual=+0.12f (+4.0 ms), xcorr=0.9997 [PASS]
//   s04-row-click   (fs-528561): target=435.85f, detected=436.28f, residual=+0.43f (+14.3 ms), xcorr=0.9999 [PASS]
//   s05-index-thud  (fs-653910): target=557.55f, detected=557.27f, residual=-0.28f (-9.3 ms), xcorr=1.0000 [PASS]
//   s06-sweep-click (fs-528561): target=634.85f, detected=635.27f, residual=+0.42f (+14.0 ms), xcorr=0.6485 [PASS]
export const OUTPUT_AUDIO_OFFSET_F = 1.289;

export const SFX_ASSETS = {
  key: { src: 'audio/sfx/fs-738440.mp3', peakSec: 0.025, durSec: 0.155 },
  click: { src: 'audio/sfx/fs-528561.mp3', peakSec: 0.005, durSec: 0.238 },
  whooshShort: { src: 'audio/sfx/fs-789840.mp3', peakSec: 0.195, durSec: 0.53 },
  whooshLong: { src: 'audio/sfx/fs-683096.mp3', peakSec: 0.955, durSec: 1.717 },
  thud: { src: 'audio/sfx/fs-653910.mp3', peakSec: 0.015, durSec: 0.258 },
  chime: { src: 'audio/sfx/fs-398661.mp3', peakSec: 0.465, durSec: 1.287 },
  swoosh: { src: 'audio/sfx/fs-786514.mp3', peakSec: 0.185, durSec: 0.3 },
} as const;

export type SfxAssetKey = keyof typeof SFX_ASSETS;

export interface SfxCue {
  id: string;
  asset: SfxAssetKey;
  targetPeakFrame: number;
  volume: number;
  playbackRate?: number;
}

export function sfxStartFrame(cue: SfxCue): number {
  const meta = SFX_ASSETS[cue.asset];
  const peakF = meta.peakSec * FPS;
  return Math.max(0, Math.round(cue.targetPeakFrame - peakF - OUTPUT_AUDIO_OFFSET_F));
}

export function sfxDurationFrames(cue: SfxCue): number {
  const meta = SFX_ASSETS[cue.asset];
  return Math.max(4, Math.ceil((meta.durSec / (cue.playbackRate ?? 1)) * FPS));
}
