import type { FC } from 'react';
import { FindexMain, PROMO_TOTAL, SFX_CUES, SHOTS, SHOT_DEFAULTS } from './Main';
import { SFX_ASSETS, sfxDurationFrames, sfxStartFrame } from './audio/sfxCues';
import { S01HeroPill } from './shots/S01HeroPill';
import { S02Spotlight } from './shots/S02Spotlight';
import { S03TitleSpeed } from './shots/S03TitleSpeed';
import { S04TypeFilter } from './shots/S04TypeFilter';
import { S05DetailEmbed } from './shots/S05DetailEmbed';
import { S06ThemeSweep } from './shots/S06ThemeSweep';
import { S07Converge } from './shots/S07Converge';
import { S08LaunchFinale } from './shots/S08LaunchFinale';

type Field = Record<string, unknown> & {
  type: string;
  key: string;
  label: string;
  default: unknown;
};

const text = (key: string, label: string, def: string): Field => ({
  type: 'text',
  key,
  label,
  default: def,
});

const slider = (
  key: string,
  label: string,
  def: number,
  min: number,
  max: number,
  step = 1,
  unit = '',
): Field => ({
  type: 'slider',
  key,
  label,
  default: def,
  min,
  max,
  step,
  unit,
});

type ShotKey = keyof typeof SHOTS;

const scene = <T extends Record<string, unknown>>(
  key: ShotKey,
  label: string,
  component: FC<Partial<T>>,
  defaults: T,
  schema: Field[],
) => ({
  id: key,
  label,
  from: SHOTS[key].from,
  duration: SHOTS[key].duration,
  component: component as FC<Record<string, unknown>>,
  props: { ...defaults },
  schema,
});

export const WORKBENCH = {
  name: 'Findex 寻迹 · 4K Promo',
  fps: 30,
  width: 1920,
  height: 1080,
  total: PROMO_TOTAL,
  background: '#06070d',
  shots: [
    scene('s01', 'S01 品牌唤起 · 玻璃搜索胶囊', S01HeroPill, SHOT_DEFAULTS.s01, [
      text('brandTitle', '品牌标题', SHOT_DEFAULTS.s01.brandTitle),
      text('query', '键入词', SHOT_DEFAULTS.s01.query),
      text('hotkey', '快捷键', SHOT_DEFAULTS.s01.hotkey),
      text('caption', '主字幕', SHOT_DEFAULTS.s01.caption),
      text('subline', '辅助说明', SHOT_DEFAULTS.s01.subline),
    ]),
    scene('s02', 'S02 聚光焦点 · 代码定义行', S02Spotlight, SHOT_DEFAULTS.s02, [
      slider('peakZoom', '峰值倍率', SHOT_DEFAULTS.s02.peakZoom, 1.15, 1.9, 0.02, 'x'),
      slider('rotY', '透视偏转', SHOT_DEFAULTS.s02.rotY, 0, 26, 1, '°'),
      text('badgeLabel', '标注文字', SHOT_DEFAULTS.s02.badgeLabel),
      text('caption', '主字幕', SHOT_DEFAULTS.s02.caption),
    ]),
    scene('s03', 'S03 字卡 · 0.12 ms 极速并轨', S03TitleSpeed, SHOT_DEFAULTS.s03, [
      text('line1', '第一行', SHOT_DEFAULTS.s03.line1),
      text('line2Accent', '强调数值', SHOT_DEFAULTS.s03.line2Accent),
      text('digits', '滚动数字', SHOT_DEFAULTS.s03.digits),
      text('subText', '副标', SHOT_DEFAULTS.s03.subText),
    ]),
    scene('s04', 'S04 键入过滤 · 实机交互', S04TypeFilter, SHOT_DEFAULTS.s04, [
      text('query', '搜索词', SHOT_DEFAULTS.s04.query),
      text('caption', '主字幕', SHOT_DEFAULTS.s04.caption),
    ]),
    scene('s05', 'S05 预览筛选 · 18 万索引', S05DetailEmbed, SHOT_DEFAULTS.s05, [
      text('caption', '主字幕', SHOT_DEFAULTS.s05.caption),
    ]),
    scene('s06', 'S06 Liquid Glass 明暗扫切', S06ThemeSweep, SHOT_DEFAULTS.s06, [
      text('caption', '主字幕', SHOT_DEFAULTS.s06.caption),
    ]),
    scene('s07', 'S07 多模态本地汇聚', S07Converge, SHOT_DEFAULTS.s07, [
      text('title', '主标题', SHOT_DEFAULTS.s07.title),
      text('subtitle', '副标题', SHOT_DEFAULTS.s07.subtitle),
    ]),
    scene('s08', 'S08 全貌合影 · 品牌收官', S08LaunchFinale, SHOT_DEFAULTS.s08, [
      text('brandTitle', '品牌标题', SHOT_DEFAULTS.s08.brandTitle),
      text('tagline', '品牌口号', SHOT_DEFAULTS.s08.tagline),
      text('urlLabel', '底部地址', SHOT_DEFAULTS.s08.urlLabel),
    ]),
  ],
  transitions: [],
  captions: [],
  sfx: SFX_CUES.map((c) => ({
    from: sfxStartFrame(c),
    duration: sfxDurationFrames(c),
    src: SFX_ASSETS[c.asset].src,
    volume: c.volume,
  })),
  order: ['transitions', 'captions', 'overlays'] as const,
  original: FindexMain as FC<Record<string, unknown>>,
};
