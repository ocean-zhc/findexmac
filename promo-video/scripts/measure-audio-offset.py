#!/usr/bin/env python3
"""Measure actual rendered AAC audio priming offset via normalized cross-correlation.
Pure Python stdlib (wave + struct + math); requires ffmpeg to decode MP4/MP3 to PCM WAV.
"""
import math
import os
import struct
import subprocess
import sys
import tempfile
import wave

FPS = 30.0
SR = 48000


def decode_to_mono_pcm(src_path: str, out_wav: str, max_sec: float = 0.0) -> list[float]:
    cmd = [
        "ffmpeg", "-y", "-i", src_path,
        "-ac", "1", "-ar", str(SR), "-f", "wav", "-acodec", "pcm_s16le",
    ]
    if max_sec > 0:
        cmd.extend(["-t", str(max_sec)])
    cmd.append(out_wav)
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    with wave.open(out_wav, "rb") as w:
        n = w.getnframes()
        raw = w.readframes(n)
    samples = struct.unpack(f"<{n}h", raw)
    return [s / 32768.0 for s in samples]


def xcorr_peak_sec(haystack: list[float], needle: list[float], search_start_s: float, search_end_s: float) -> tuple[float, float]:
    step = 4  # 12kHz effective resolution (~0.08ms), super fast & accurate within 0.003f
    n_len = len(needle)
    needle_ds = needle[::step]
    n_norm = math.sqrt(sum(v * v for v in needle_ds)) or 1e-9

    i_start = max(0, int(search_start_s * SR))
    i_end = min(len(haystack) - n_len, int(search_end_s * SR))
    best_corr = -1.0
    best_idx = i_start

    for i in range(i_start, i_end, step):
        seg = haystack[i : i + n_len : step]
        dot = 0.0
        s_sq = 0.0
        for a, b in zip(seg, needle_ds):
            dot += a * b
            s_sq += a * a
        corr = dot / (n_norm * (math.sqrt(s_sq) or 1e-9))
        if corr > best_corr:
            best_corr = corr
            best_idx = i

    return best_idx / SR, best_corr


def main():
    if len(sys.argv) < 2:
        print("Usage: measure-audio-offset.py <nobgm-mp4-path> [expected-start-frame] [sfx-mp3-path]")
        sys.exit(2)
    mp4_path = sys.argv[1]
    # Default cue: s01-pill-whoosh (whooshShort: peakSec=0.195 -> peakF=5.85, targetPeakF=26 -> startF=20)
    expected_start_f = float(sys.argv[2]) if len(sys.argv) >= 3 else 20.0
    sfx_path = sys.argv[3] if len(sys.argv) >= 4 else os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "public", "audio", "sfx", "fs-789840.mp3",
    )

    with tempfile.TemporaryDirectory() as tmp:
        render_wav = os.path.join(tmp, "render.wav")
        sfx_wav = os.path.join(tmp, "sfx.wav")
        hay = decode_to_mono_pcm(mp4_path, render_wav, max_sec=2.2)
        ndl = decode_to_mono_pcm(sfx_path, sfx_wav)

        expected_s = expected_start_f / FPS
        found_s, corr = xcorr_peak_sec(hay, ndl, max(0.0, expected_s - 0.2), expected_s + 0.35)
        offset_s = found_s - expected_s
        offset_f = offset_s * FPS

        print(f"Expected start: {expected_s:.4f}s (frame {expected_start_f:.2f})")
        print(f"Detected start: {found_s:.4f}s (frame {found_s * FPS:.2f})")
        print(f"Normalized xcorr: {corr:.4f}")
        print(f"Measured offset: {offset_s * 1000:+.2f} ms ({offset_f:+.3f} frames @ 30fps)")


if __name__ == "__main__":
    main()
