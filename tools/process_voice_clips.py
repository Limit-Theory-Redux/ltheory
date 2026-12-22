#!/usr/bin/env python3
"""Slice and DSP-process the ElevenLabs ship-AI voice recording into 47 OGG clips, plus the later recordings (PICKUPS).

Requires `ffmpeg` (built with librubberband and libvorbis) and `ffprobe` on PATH.

Default DSP chain (matches the committed clips in res/sound/system/audio/voice/):
  1. Per-clip slice from lossless 44.1 kHz mono WAV. The end found for each
     line is searched on for up to 0.5 s (--tail-extend) for where the voice
     really stops (the first 60 ms below -50 dB of the line's peak, plus
     200 ms of decay), never past 60 ms before the next line starts, so a
     clipped last word is kept whole (+140 ms tail pad for FX decay)
  2. Pitch shift +2.0 semitones with preserved vocal formants (rubberband)
  3. High-pass @ 240 Hz (2-pole), low-pass @ 11 kHz, upper presence boost
     (+4.0 dB @ 2.9 kHz, +3.5 dB @ 6.8 kHz)
  4. Metallic grit: +5.0 dB drive into tanh soft-clip (threshold 0.45) +
     14% 11-bit logarithmic bit-crusher (acrusher)
  5. Sci-fi flange sweep (delay 2.2 ms, depth 1.3 ms, regen 28, width 38%, 0.75 Hz)
  6. Short metallic comb echo (7 ms @ 20%, 15 ms @ 11%)
  7. 3:1 leveling compressor, smooth fades (6 ms in / 40 ms out), peak-normalized
     to -2.5 dBFS, exported as mono 44.1 kHz Ogg Vorbis (-q:a 6)

Examples:
  # Regenerate all 47 clips with default settings
  python3 tools/process_voice_clips.py

  # Audition heavier grit + higher pitch on 3 clips without touching the rest
  python3 tools/process_voice_clips.py --semitones 3.0 --drive-db 7.5 --crusher-mix 0.22 \
      --flange-regen 40 --only shield_depleted hull_critical warp_drive_active

  # Disable flange and pitch shift for a cleaner comms voice
  python3 tools/process_voice_clips.py --semitones 0 --no-flange --drive-db 2.0 --crusher-mix 0

  # Print the resolved FFmpeg filter chain without writing files
  python3 tools/process_voice_clips.py --dry-run
"""

import argparse
import array
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import wave

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(SCRIPT_DIR)
DEFAULT_SOURCE = os.path.join(
    REPO_ROOT,
    "tools/voice-sources/ElevenLabs_2026-12-01T22_52_45_Virginia - British female e-learning_pvc_s50_sim75_v4.mp3",
)
DEFAULT_OUT_DIR = os.path.join(REPO_ROOT, "res/sound/system/audio/voice")

# Exact verified (start_s, end_s, key, transcript) timestamps for all 47 lines.
CLIPS = [
    (0.00,  0.96, "shield_low",            "Shields low."),
    (1.48,  2.59, "shield_depleted",       "Shields depleted."),
    (3.13,  4.27, "shield_online",         "Shields online."),
    (4.76,  6.39, "hull_damaged",          "Hull integrity compromised."),
    (6.96,  8.73, "hull_critical",         "Warning. Hull critical."),
    (9.09, 10.75, "hull_failure",          "Catastrophic hull failure."),
    (11.17, 12.34, "target_destroyed",     "Target destroyed."),
    (12.81, 14.41, "hostiles_detected",    "Hostile contacts detected."),
    (14.88, 16.36, "under_attack",         "Warning. Under attack."),
    (16.85, 18.22, "out_of_range",         "Target out of range."),
    (18.63, 19.88, "capacitor_low",        "Capacitor depleted."),
    (20.34, 21.62, "warp_drive_charging",  "Warp drive charging."),
    (22.01, 23.21, "warp_drive_active",    "Warp drive active."),
    (23.72, 25.19, "warp_drive_disengaged","Warp drive disengaged."),
    (25.63, 26.75, "jump_initiating",      "Initiating Jump."),
    (27.27, 28.10, "jump_complete",        "Jump complete."),
    (28.63, 29.56, "jump_aborted",         "Jump aborted."),
    (30.03, 31.42, "autopilot_engaged",    "Autopilot engaged."),
    (31.87, 33.41, "autopilot_disengaged", "Autopilot disengaged."),
    (33.87, 34.84, "cloak_active",         "Cloak active."),
    (35.32, 36.52, "cloak_disengaged",     "Cloak disengaged."),
    (37.00, 38.34, "enter_secure",         "Entering secure space."),
    (38.92, 41.13, "enter_contested",      "Caution. Entering contested space."),
    (41.68, 43.75, "enter_lawless",        "Warning. Entering lawless space."),
    (44.33, 45.19, "docking_complete",     "Docking complete."),
    (45.68, 46.30, "undocking",            "Undocking."),
    (46.71, 48.11, "docking_denied",       "Docking request denied."),
    (48.57, 49.81, "outpost_online",       "Outpost online."),
    (50.21, 51.41, "cargo_full",           "Cargo hold full."),
    (51.80, 52.99, "asteroid_depleted",    "Asteroid depleted."),
    (53.45, 54.70, "salvage_cleared",      "Salvage site cleared."),
    (55.16, 57.11, "radiation_high",       "Warning. High radiation flux."),
    (57.59, 60.75, "radiation_critical",   "Critical radiation flux. Hull taking damage."),
    (61.08, 62.77, "anomaly_detected",     "Unstable anomaly detected."),
    (63.13, 64.94, "anomaly_collapsed",    "Unstable anomaly has collapsed."),
    (65.45, 67.00, "salvage_detected",     "Salvage signature detected."),
    (67.42, 69.11, "hideout_identified",   "Pirate hideout identified."),
    (69.55, 71.03, "scan_detected",        "Security scan detected."),
    (71.40, 74.27, "contraband_detected",  "Contraband detected. Security alerted."),
    (74.68, 76.71, "bounty_on_vessel",     "Alert. Bounty on your vessel."),
    (77.09, 78.64, "bounty_eliminated",    "Bounty target eliminated."),
    (78.96, 79.99, "contract_complete",    "Contract complete."),
    (80.49, 83.01, "nemesis_inbound",      "Warning. High-threat hostile inbound."),
    (83.41, 85.32, "crew_lost",            "Warning. Allied vessel lost."),
    (85.83, 88.19, "outpost_defense_down", "Warning. Outpost defenses destroyed."),
    (88.60, 91.56, "crew_unpaid",          "Crew contract terminated. Insufficient funds."),
    (92.02, 93.53, "job_complete",         "Manufacturing job complete."),
]

# Lines recorded later, one take a file in tools/voice-sources/:
# (file, start_s, end_s, key, transcript). Same processing as the master's lines.
PICKUP_DIR = os.path.join(REPO_ROOT, "tools/voice-sources")
PICKUPS = [
    ("destination_reached.mp3", 0.00, 1.76, "destination_reached", "Destination reached."),
    ("law_and_welcome.mp3", 0.00, 2.29, "security_inbound",       "Warning. Security inbound."),
    ("law_and_welcome.mp3", 2.76, 5.20, "bounty_hunters_inbound", "Warning. Bounty hunters inbound."),
    ("law_and_welcome.mp3", 5.73, 8.65, "security_hostile",       "Warning. Local security now hostile."),
    ("law_and_welcome.mp3", 9.18, 10.58, "wanted_cleared",        "Wanted status cleared."),
    ("law_and_welcome.mp3", 11.01, 12.34, "target_escaped",       "Target has escaped."),
    ("law_and_welcome.mp3", 12.96, 15.45, "scanner_activity",     "Caution: scanner activity detected."),
    # Read straight into the next line: 80 ms apart
    ("law_and_welcome.mp3", 15.99, 16.86, "system_claimed",       "System claimed."),
    ("law_and_welcome.mp3", 16.92, 20.06, "garrison_broken",      "Garrison broken. System can now be taken."),
    ("law_and_welcome.mp3", 20.62, 21.93, "welcome_aboard",       "Welcome aboard, Pilot."),
    ("law_and_welcome.mp3", 22.45, 24.03, "welcome_back",         "Welcome back, Pilot."),
]


def parse_args():
    p = argparse.ArgumentParser(
        description="Slice and process ship-AI voice lines into Ogg Vorbis clips.",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    p.add_argument("--source", default=DEFAULT_SOURCE, help="Path to master voice recording.")
    p.add_argument("--out-dir", default=DEFAULT_OUT_DIR, help="Output directory for .ogg clips.")
    p.add_argument(
        "--only",
        nargs="+",
        metavar="KEY",
        help="Regenerate only the specified clip keys (space-separated).",
    )
    p.add_argument("--dry-run", action="store_true", help="Print filter graph and clip list without writing files.")

    # Pitch & Formant
    g_pitch = p.add_argument_group("Pitch & Formant")
    g_pitch.add_argument("--semitones", type=float, default=2.0, help="Pitch shift in semitones (0 disables).")
    g_pitch.add_argument(
        "--formant",
        choices=["preserved", "shifted"],
        default="preserved",
        help="Rubberband formant mode.",
    )
    g_pitch.add_argument("--tempo", type=float, default=1.0, help="Playback tempo multiplier (1.0 = unchanged).")

    # EQ / Band-limiting
    g_eq = p.add_argument_group("EQ & Tone Shaping")
    g_eq.add_argument("--highpass", type=float, default=240.0, help="High-pass cutoff frequency in Hz (0 disables).")
    g_eq.add_argument("--lowpass", type=float, default=11000.0, help="Low-pass cutoff frequency in Hz (0 disables).")
    g_eq.add_argument("--presence-db", type=float, default=4.0, help="Presence EQ boost at 2.9 kHz in dB.")
    g_eq.add_argument("--air-db", type=float, default=3.5, help="Upper sheen EQ boost at 6.8 kHz in dB.")

    # Metallic grit & distortion
    g_grit = p.add_argument_group("Metallic Grit & Distortion")
    g_grit.add_argument("--no-grit", action="store_true", help="Disable soft-clip distortion and bit-crusher.")
    g_grit.add_argument("--drive-db", type=float, default=5.0, help="Pre-softclip drive gain in dB.")
    g_grit.add_argument("--clip-threshold", type=float, default=0.45, help="tanh soft-clip threshold (0.05..1.0).")
    g_grit.add_argument("--crusher-bits", type=int, default=11, help="Bit depth for subtle acrusher grit.")
    g_grit.add_argument("--crusher-mix", type=float, default=0.14, help="Wet mix for acrusher (0 disables).")

    # Flanger & Metallic comb echo
    g_mod = p.add_argument_group("Flanger & Metallic Sheen Delay")
    g_mod.add_argument("--no-flange", action="store_true", help="Disable flanger sweep.")
    g_mod.add_argument("--flange-delay", type=float, default=2.2, help="Flanger base delay in ms.")
    g_mod.add_argument("--flange-depth", type=float, default=1.3, help="Flanger sweep depth in ms.")
    g_mod.add_argument("--flange-regen", type=float, default=28.0, help="Flanger feedback regeneration (-95..95).")
    g_mod.add_argument("--flange-width", type=float, default=38.0, help="Flanger wet mix percentage (0..100).")
    g_mod.add_argument("--flange-speed", type=float, default=0.75, help="Flanger LFO speed in Hz.")
    g_mod.add_argument("--no-echo", action="store_true", help="Disable short metallic comb delay.")
    g_mod.add_argument("--echo-delays", default="7|15", help="Pipe-separated comb delay taps in ms.")
    g_mod.add_argument("--echo-decays", default="0.20|0.11", help="Pipe-separated comb delay decays.")

    # Dynamics & Output
    g_out = p.add_argument_group("Dynamics & Export")
    g_out.add_argument("--no-fx", action="store_true", help="Bypass all AI FX (clean sliced/normalized clips only).")
    g_out.add_argument("--peak-db", type=float, default=-2.5, help="Target peak normalization ceiling in dBFS.")
    g_out.add_argument("--tail-pad", type=float, default=0.14, help="Trailing silence pad in seconds for FX decay.")
    g_out.add_argument(
        "--tail-extend",
        type=float,
        default=0.5,
        help="How far past a line's listed end to look for where the voice really stops, in seconds (0: cut at the "
        "listed end).",
    )
    g_out.add_argument("--fade-in", type=float, default=0.006, help="Fade-in duration in seconds.")
    g_out.add_argument("--fade-out", type=float, default=0.040, help="Fade-out duration in seconds.")
    g_out.add_argument("--sample-rate", type=int, default=44100, help="Output sample rate in Hz.")
    g_out.add_argument("--vorbis-quality", type=float, default=6.0, help="libvorbis -q:a quality (0..10).")
    return p.parse_args()


def build_filter_chain(args):
    stages = []
    if args.tail_pad > 0:
        stages.append(f"apad=pad_dur={args.tail_pad:.3f}")

    if args.no_fx:
        return ",".join(stages) if stages else "anull"

    if abs(args.semitones) > 1e-4 or abs(args.tempo - 1.0) > 1e-4:
        pitch = 2.0 ** (args.semitones / 12.0)
        stages.append(
            f"rubberband=pitch={pitch:.6f}:tempo={args.tempo:.4f}"
            f":formant={args.formant}:transients=crisp:detector=compound:pitchq=quality"
        )

    if args.highpass > 0:
        stages.append(f"highpass=f={args.highpass:.1f}:poles=2")
    if args.lowpass > 0:
        stages.append(f"lowpass=f={args.lowpass:.1f}")
    if abs(args.presence_db) > 1e-4:
        stages.append(f"equalizer=f=2900:t=q:w=1.1:g={args.presence_db:.2f}")
    if abs(args.air_db) > 1e-4:
        stages.append(f"equalizer=f=6800:t=q:w=1.3:g={args.air_db:.2f}")

    if not args.no_grit:
        if abs(args.drive_db) > 1e-4:
            stages.append(f"volume={args.drive_db:.2f}dB")
        stages.append(f"asoftclip=type=tanh:threshold={args.clip_threshold:.3f}:output=0.82")
        if args.crusher_mix > 0:
            stages.append(f"acrusher=bits={args.crusher_bits}:mode=log:mix={args.crusher_mix:.3f}")

    if not args.no_flange and args.flange_width > 0:
        stages.append(
            f"flanger=delay={args.flange_delay:.2f}:depth={args.flange_depth:.2f}"
            f":regen={args.flange_regen:.1f}:width={args.flange_width:.1f}"
            f":speed={args.flange_speed:.2f}:shape=sinusoidal:interp=quadratic"
        )

    if not args.no_echo and args.echo_delays and args.echo_decays:
        stages.append(f"aecho=0.86:0.84:{args.echo_delays}:{args.echo_decays}")

    stages.append("acompressor=threshold=-20dB:ratio=3.0:attack=4:release=55:makeup=2.0")
    return ",".join(stages)


def measure_max_db(wav_path):
    res = subprocess.run(
        ["ffmpeg", "-i", wav_path, "-af", "volumedetect", "-f", "null", "-"],
        capture_output=True,
        text=True,
        check=True,
    )
    m = re.search(r"max_volume:\s*([-\d.]+)\s*dB", res.stderr)
    return float(m.group(1)) if m else -3.0


def probe_duration(path):
    out = subprocess.check_output(
        [
            "ffprobe",
            "-v",
            "error",
            "-show_entries",
            "format=duration",
            "-of",
            "default=noprint_wrappers=1:nokey=1",
            path,
        ]
    ).decode().strip()
    return float(out)


def to_wav(args, source, wav):
    """Decode a recording to lossless mono WAV at the output rate."""
    subprocess.run(
        ["ffmpeg", "-y", "-v", "error", "-i", source, "-ac", "1", "-ar", str(args.sample_rate), wav],
        check=True,
    )


def read_wav(path):
    """A mono 16-bit WAV's samples and rate."""
    with wave.open(path, "rb") as w:
        assert w.getnchannels() == 1 and w.getsampwidth() == 2, path
        samples = array.array("h", w.readframes(w.getnframes()))
        if sys.byteorder == "big":
            samples.byteswap()
        return samples, w.getframerate()


def find_tail(samples, rate, t0, t1, limit, extend, frame=0.010, quiet_db=-50.0, quiet_run=0.060, decay=0.200):
    """Where the line [t0, t1] really ends: searching on from t1 (at most
    `extend` seconds, never past `limit`), the first `quiet_run` of frames
    below `quiet_db` of the line's peak, plus `decay` for the word's release.
    With no such quiet, the search's end."""
    end = min(t1 + extend, limit)
    if end <= t1:
        return t1
    n = int(frame * rate)
    peak = max((abs(v) for v in samples[int(t0 * rate):int(t1 * rate)]), default=0)
    if peak <= 0:
        return t1
    floor = peak * 10 ** (quiet_db / 20)
    need = max(1, round(quiet_run / frame))
    run = 0
    i = int(t1 * rate)
    stop = int(end * rate)
    while i + n <= stop:
        chunk = samples[i:i + n]
        rms = math.sqrt(sum(v * v for v in chunk) / n)
        run = run + 1 if rms < floor else 0
        if run >= need:
            quiet_from = (i + n) / rate - need * frame
            return min(end, quiet_from + decay)
        i += n
    return end



def export_clip(args, fx_chain, raw_wav, tmp_fx_wav, s0, s1, key):
    """Slice [s0, s1] of raw_wav, run the chain, normalise, write <key>.ogg."""
    subprocess.run(
        [
            "ffmpeg", "-y", "-v", "error",
            "-ss", f"{s0:.3f}", "-to", f"{s1:.3f}",
            "-i", raw_wav,
            "-af", fx_chain,
            "-ac", "1", "-ar", str(args.sample_rate),
            tmp_fx_wav,
        ],
        check=True,
    )

    peak_db = measure_max_db(tmp_fx_wav)
    gain_db = min(12.0, args.peak_db - peak_db)
    dur = probe_duration(tmp_fx_wav)
    fade_out_start = max(args.fade_in + 0.01, dur - args.fade_out)

    out_ogg = os.path.join(args.out_dir, f"{key}.ogg")
    fin_af = (
        f"volume={gain_db:.2f}dB,"
        f"afade=t=in:st=0:d={args.fade_in:.4f},"
        f"afade=t=out:st={fade_out_start:.4f}:d={args.fade_out:.4f}"
    )
    subprocess.run(
        [
            "ffmpeg", "-y", "-v", "error",
            "-i", tmp_fx_wav,
            "-af", fin_af,
            "-ac", "1", "-ar", str(args.sample_rate),
            "-c:a", "libvorbis", "-q:a", f"{args.vorbis_quality:.1f}",
            out_ogg,
        ],
        check=True,
    )
    return dur, os.path.getsize(out_ogg)


def main():
    args = parse_args()

    if not os.path.isfile(args.source):
        sys.exit(f"Error: source audio file not found: {args.source}")

    all_keys = {k for _, _, k, _ in CLIPS} | {k for _, _, _, k, _ in PICKUPS}
    if args.only:
        unknown = [k for k in args.only if k not in all_keys]
        if unknown:
            sys.exit(f"Error: unknown clip key(s): {', '.join(unknown)}")
        selected = set(args.only)
    else:
        selected = all_keys

    for name, _, _, key, _ in PICKUPS:
        if key in selected:
            pickup_path = os.path.join(PICKUP_DIR, name)
            if not os.path.isfile(pickup_path):
                sys.exit(f"Error: pickup audio file not found: {pickup_path}")

    fx_chain = build_filter_chain(args)
    if args.dry_run:
        print("Source: ", args.source)
        print("Pickups:", PICKUP_DIR)
        print("Out dir:", args.out_dir)
        print("Filter: ", fx_chain)
        keys = [k for _, _, k, _ in CLIPS] + [k for _, _, _, k, _ in PICKUPS]
        print(f"Clips ({len(selected)}/{len(keys)}):", ", ".join(k for k in keys if k in selected))
        return

    for bin_name in ("ffmpeg", "ffprobe"):
        if not shutil.which(bin_name):
            sys.exit(f"Error: '{bin_name}' not found on PATH.")

    os.makedirs(args.out_dir, exist_ok=True)
    src_duration = probe_duration(args.source)

    with tempfile.TemporaryDirectory(prefix="meridian_voice_") as tmpdir:
        raw_wav = os.path.join(tmpdir, "source_raw.wav")
        tmp_fx_wav = os.path.join(tmpdir, "clip_fx.wav")

        to_wav(args, args.source, raw_wav)
        raw_samples, raw_rate = read_wav(raw_wav)

        exported = 0
        total_bytes = 0
        for idx, (t0, t1, key, txt) in enumerate(CLIPS, 1):
            if key not in selected:
                continue
            prev_end = CLIPS[idx - 2][1] if idx > 1 else 0.0
            next_start = CLIPS[idx][0] if idx < len(CLIPS) else src_duration
            s0 = max(prev_end + 0.04 if idx > 1 else 0.0, t0 - 0.020)
            limit = next_start - 0.06 if idx < len(CLIPS) else src_duration
            s1 = min(limit, max(t1 + 0.045, find_tail(raw_samples, raw_rate, t0, t1, limit, args.tail_extend)))

            dur, sz = export_clip(args, fx_chain, raw_wav, tmp_fx_wav, s0, s1, key)
            total_bytes += sz
            exported += 1
            print(f"{idx:2d}. {key:22s} {dur:4.2f}s  +{s1 - t1:.2f}s  {sz/1024:5.1f} KB  | {txt}")

        for idx, (name, t0, t1, key, txt) in enumerate(PICKUPS, len(CLIPS) + 1):
            if key not in selected:
                continue
            pickup_wav = os.path.join(tmpdir, "pickup_raw.wav")
            to_wav(args, os.path.join(PICKUP_DIR, name), pickup_wav)
            s0 = max(0.0, t0 - 0.020)
            pickup_samples, pickup_rate = read_wav(pickup_wav)
            # A take holding several lines: the tail never runs into the next one
            later = [p[1] for p in PICKUPS if p[0] == name and p[1] > t0]
            limit = min(later) - 0.06 if later else len(pickup_samples) / pickup_rate
            s1 = min(limit, max(t1 + 0.045, find_tail(pickup_samples, pickup_rate, t0, t1, limit, args.tail_extend)))
            dur, sz = export_clip(args, fx_chain, pickup_wav, tmp_fx_wav, s0, s1, key)
            total_bytes += sz
            exported += 1
            print(f"{idx:2d}. {key:22s} {dur:4.2f}s  +{s1 - t1:.2f}s  {sz/1024:5.1f} KB  | {txt}")

    print(f"\nExported {exported} OGG clip(s) to {args.out_dir} ({total_bytes/1024:.1f} KB total)")


if __name__ == "__main__":
    main()
