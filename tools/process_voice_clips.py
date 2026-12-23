#!/usr/bin/env python3
"""Generate and DSP-process the ship-AI voice lines into OGG clips.

Each line is its own ElevenLabs take, `tools/voice-sources/<key>.mp3`, made by
`--generate` through the text-to-speech API (VOICE_ID, MODEL_ID, VOICE_SETTINGS
below; the key is read from the `xi-api-key` header, ELEVENLABS_API_KEY). One
take a line keeps each line's delivery its own and leaves nothing to split.

Requires `ffmpeg` (built with libvorbis, and librubberband for --semitones) and `ffprobe` on PATH.

Default DSP chain (matches the committed clips in res/sound/system/audio/voice/):
  1. Each take decoded to lossless 44.1 kHz mono WAV and trimmed to its speech
     (from 20 ms before the first frame above -50 dB of its peak to 200 ms
     after the last, for the word's release; +140 ms tail pad for FX decay)
  2. No pitch shift: the voice as recorded (--semitones shifts it, with
     preserved vocal formants, through rubberband)
  3. High-pass @ 240 Hz (2-pole), low-pass @ 11 kHz, upper presence boost
     (+4.0 dB @ 2.9 kHz, +3.5 dB @ 6.8 kHz)
  4. Metallic grit: +5.0 dB drive into tanh soft-clip (threshold 0.45) +
     14% 11-bit logarithmic bit-crusher (acrusher)
  5. Sci-fi flange sweep (delay 2.2 ms, depth 1.3 ms, regen 28, width 38%, 0.75 Hz)
  6. Short metallic comb echo (7 ms @ 20%, 15 ms @ 11%)
  7. 3:1 leveling compressor, smooth fades (6 ms in / 40 ms out), peak-normalized
     to -2.5 dBFS, exported as mono 44.1 kHz Ogg Vorbis (-q:a 6)

Examples:
  # Fetch the takes not yet in tools/voice-sources/, then process every line
  python3 tools/process_voice_clips.py --generate

  # Re-record two lines (a new take each) and process just those
  python3 tools/process_voice_clips.py --generate --regenerate --only shield_low hull_critical

  # Audition heavier grit + higher pitch on 3 clips without touching the rest
  python3 tools/process_voice_clips.py --semitones 3.0 --drive-db 7.5 --crusher-mix 0.22 \
      --flange-regen 40 --only shield_depleted hull_critical warp_drive_active

  # Print the resolved FFmpeg filter chain without writing files
  python3 tools/process_voice_clips.py --dry-run
"""

import argparse
import array
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import wave

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(SCRIPT_DIR)
SOURCE_DIR = os.path.join(REPO_ROOT, "tools/voice-sources")
DEFAULT_OUT_DIR = os.path.join(REPO_ROOT, "res/sound/system/audio/voice")

# The ship AI's voice and how its takes are made (ElevenLabs).
VOICE_ID = "NTqGiNK8P02i66yY2GOH"  # Katherine - Feminine, Articulate and Trustworthy
MODEL_ID = "eleven_v4"
VOICE_SETTINGS = {"stability": 0.5, "similarity_boost": 0.75}
TTS_URL = "https://api.elevenlabs.io/v1/text-to-speech/{voice}?output_format=mp3_44100_128"

# (key, line): every voice line, one take each in SOURCE_DIR/<key>.mp3.
LINES = [
    ("shield_low", "Shields low."),
    ("shield_depleted", "Shields depleted."),
    ("shield_online", "Shields online."),
    ("hull_damaged", "Hull integrity compromised."),
    ("hull_critical", "Warning. Hull critical."),
    ("hull_failure", "Catastrophic hull failure."),
    ("target_destroyed", "Target destroyed."),
    ("hostiles_detected", "Hostile contacts detected."),
    ("under_attack", "Warning. Under attack."),
    ("out_of_range", "Target out of range."),
    ("capacitor_low", "Capacitor depleted."),
    ("warp_drive_charging", "Warp drive charging."),
    ("warp_drive_active", "Warp drive active."),
    ("warp_drive_disengaged", "Warp drive disengaged."),
    ("jump_initiating", "Initiating Jump."),
    ("jump_complete", "Jump complete."),
    ("jump_aborted", "Jump aborted."),
    ("autopilot_engaged", "Autopilot engaged."),
    ("autopilot_disengaged", "Autopilot disengaged."),
    ("cloak_active", "Cloak active."),
    ("cloak_disengaged", "Cloak disengaged."),
    ("enter_secure", "Entering secure space."),
    ("enter_contested", "Caution. Entering contested space."),
    ("enter_lawless", "Warning. Entering lawless space."),
    ("docking_complete", "Docking complete."),
    ("undocking", "Undocking."),
    ("docking_denied", "Docking request denied."),
    ("outpost_online", "Outpost online."),
    ("cargo_full", "Cargo hold full."),
    ("asteroid_depleted", "Asteroid depleted."),
    ("salvage_cleared", "Salvage site cleared."),
    ("radiation_high", "Warning. High radiation flux."),
    ("radiation_critical", "Critical radiation flux. Hull taking damage."),
    ("anomaly_detected", "Unstable anomaly detected."),
    ("anomaly_collapsed", "Unstable anomaly has collapsed."),
    ("salvage_detected", "Salvage signature detected."),
    ("hideout_identified", "Pirate hideout identified."),
    ("scan_detected", "Security scan detected."),
    ("contraband_detected", "Contraband detected. Security alerted."),
    ("bounty_on_vessel", "Alert. Bounty on your vessel."),
    ("bounty_eliminated", "Bounty target eliminated."),
    ("contract_complete", "Contract complete."),
    ("nemesis_inbound", "Warning. High-threat hostile inbound."),
    ("crew_lost", "Warning. Allied vessel lost."),
    ("outpost_defense_down", "Warning. Outpost defenses destroyed."),
    ("crew_unpaid", "Crew contract terminated. Insufficient funds."),
    ("job_complete", "Manufacturing job complete."),
    ("destination_reached", "Destination reached."),
    ("security_inbound", "Warning. Security inbound."),
    ("bounty_hunters_inbound", "Warning. Bounty hunters inbound."),
    ("security_hostile", "Warning. Local security now hostile."),
    ("wanted_cleared", "Wanted status cleared."),
    ("target_escaped", "Target has escaped."),
    ("scanner_activity", "Caution: scanner activity detected."),
    ("system_claimed", "System claimed."),
    ("garrison_broken", "Garrison broken. System can now be taken."),
    ("welcome_aboard", "Welcome aboard, Pilot."),
    ("welcome_back", "Welcome back, Pilot."),
]


def parse_args():
    p = argparse.ArgumentParser(
        description="Slice and process ship-AI voice lines into Ogg Vorbis clips.",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    p.add_argument("--generate", action="store_true",
                   help="Fetch the takes missing from tools/voice-sources/ from ElevenLabs first.")
    p.add_argument("--regenerate", action="store_true",
                   help="With --generate: fetch new takes even for lines that have one.")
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
    g_pitch.add_argument("--semitones", type=float, default=0.0, help="Pitch shift in semitones (0 disables).")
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


def speech_bounds(samples, rate, frame=0.010, quiet_db=-50.0, lead=0.020, decay=0.200):
    """Where the speech in a take is: from `lead` before the first frame
    above `quiet_db` of the take's peak to `decay` after the last."""
    n = max(1, int(frame * rate))
    peak = max((abs(v) for v in samples), default=0)
    total = len(samples) / rate
    if peak <= 0:
        return 0.0, total
    floor = peak * 10 ** (quiet_db / 20)
    loud = [i for i in range(0, len(samples) - n + 1, n)
            if math.sqrt(sum(v * v for v in samples[i:i + n]) / n) >= floor]
    if not loud:
        return 0.0, total
    return max(0.0, loud[0] / rate - lead), min(total, (loud[-1] + n) / rate + decay)


def fetch_take(key, text, path):
    """One line's take from the ElevenLabs text-to-speech API, written to path."""
    body = json.dumps({"text": text, "model_id": MODEL_ID, "voice_settings": VOICE_SETTINGS}).encode()
    req = urllib.request.Request(
        TTS_URL.format(voice=VOICE_ID), data=body, method="POST",
        headers={
            "Content-Type": "application/json",
            "xi-api-key": os.environ.get("ELEVENLABS_API_KEY", "proxy-injected"),
        },
    )
    with urllib.request.urlopen(req, timeout=120) as res:
        audio = res.read()
    with open(path, "wb") as f:
        f.write(audio)
    print(f"  fetched {key:22s} {len(audio)/1024:5.1f} KB  | {text}")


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

    keys = [k for k, _ in LINES]
    if args.only:
        unknown = [k for k in args.only if k not in keys]
        if unknown:
            sys.exit(f"Error: unknown clip key(s): {', '.join(unknown)}")
        selected = set(args.only)
    else:
        selected = set(keys)
    lines = [(k, t) for k, t in LINES if k in selected]

    fx_chain = build_filter_chain(args)
    if args.dry_run:
        print("Takes:  ", SOURCE_DIR)
        print("Out dir:", args.out_dir)
        print("Voice:  ", VOICE_ID, MODEL_ID, VOICE_SETTINGS)
        print("Filter: ", fx_chain)
        print(f"Clips ({len(lines)}/{len(keys)}):", ", ".join(k for k, _ in lines))
        return

    if args.generate:
        os.makedirs(SOURCE_DIR, exist_ok=True)
        for key, text in lines:
            path = os.path.join(SOURCE_DIR, f"{key}.mp3")
            if args.regenerate or not os.path.isfile(path):
                fetch_take(key, text, path)

    missing = [k for k, _ in lines if not os.path.isfile(os.path.join(SOURCE_DIR, f"{k}.mp3"))]
    if missing:
        sys.exit(f"Error: no take for {', '.join(missing)} (run with --generate)")

    for bin_name in ("ffmpeg", "ffprobe"):
        if not shutil.which(bin_name):
            sys.exit(f"Error: '{bin_name}' not found on PATH.")

    os.makedirs(args.out_dir, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="meridian_voice_") as tmpdir:
        raw_wav = os.path.join(tmpdir, "take_raw.wav")
        tmp_fx_wav = os.path.join(tmpdir, "clip_fx.wav")
        exported = 0
        total_bytes = 0
        for idx, (key, txt) in enumerate(lines, 1):
            to_wav(args, os.path.join(SOURCE_DIR, f"{key}.mp3"), raw_wav)
            samples, rate = read_wav(raw_wav)
            s0, s1 = speech_bounds(samples, rate)
            dur, sz = export_clip(args, fx_chain, raw_wav, tmp_fx_wav, s0, s1, key)
            total_bytes += sz
            exported += 1
            print(f"{idx:2d}. {key:22s} {dur:4.2f}s  {sz/1024:5.1f} KB  | {txt}")

    print(f"\nExported {exported} OGG clip(s) to {args.out_dir} ({total_bytes/1024:.1f} KB total)")


if __name__ == "__main__":
    main()
