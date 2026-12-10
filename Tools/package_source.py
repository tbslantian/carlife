#!/usr/bin/env python3
"""Create a source-only ZIP for copying to the Mac; excludes research/builds."""
from pathlib import Path
import hashlib
import json
import zipfile

ROOT = Path(__file__).resolve().parent.parent
DIRECTORIES = ["App", "Packages", "Tools", "Tests", "docs", "LICENSES", "CarLifePad.xcodeproj", ".github"]
FILES = ["README.md", "LICENSE", "THIRD_PARTY_NOTICES.md", ".gitignore", ".gitattributes"]
EXCLUDED = {".build", ".build-tools", ".swiftpm", "__pycache__", "xcuserdata"}


def main():
    paths = [ROOT / name for name in FILES]
    for name in DIRECTORIES:
        for path in (ROOT / name).rglob("*"):
            relative = path.relative_to(ROOT)
            if path.is_file() and not any(part in EXCLUDED for part in relative.parts):
                if path.suffix not in {".pyc", ".p12", ".p8", ".mobileprovision", ".xcuserstate"}:
                    paths.append(path)
    paths = sorted(set(paths))
    output = ROOT / "dist/CarLifePad-source.zip"
    output.parent.mkdir(exist_ok=True)
    manifest = {}
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in paths:
            data = path.read_bytes()
            relative = path.relative_to(ROOT).as_posix()
            manifest[relative] = hashlib.sha256(data).hexdigest()
            info = zipfile.ZipInfo("CarLifePad/" + relative, date_time=(2026, 12, 10, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = (0o100755 if path.suffix == ".sh" else 0o100644) << 16
            archive.writestr(info, data)
        archive.writestr("CarLifePad/SOURCE_MANIFEST.json", json.dumps(manifest, indent=2) + "\n")
    with zipfile.ZipFile(output) as archive:
        for relative, digest in manifest.items():
            assert hashlib.sha256(archive.read("CarLifePad/" + relative)).hexdigest() == digest
        assert archive.testzip() is None
    print(f"PASS: {len(manifest)} source files packed and hash-verified: {output}")


if __name__ == "__main__":
    main()
