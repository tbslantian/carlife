#!/usr/bin/env python3
"""Regenerate the synthetic test fixture with a caller-supplied FFmpeg."""
import argparse
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    args = parser.parse_args()
    output = Path(__file__).resolve().parent.parent / "Tests/Fixtures/test-pattern.h264"
    output.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([
        args.ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
        "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=15", "-t", "2",
        "-an", "-c:v", "libx264", "-preset", "veryfast", "-tune", "zerolatency",
        "-profile:v", "baseline", "-pix_fmt", "yuv420p", "-crf", "26",
        "-x264-params", "aud=1:repeat-headers=1:keyint=15:min-keyint=15:scenecut=0",
        "-f", "h264", str(output)
    ], check=True)
    print(output)


if __name__ == "__main__":
    main()
