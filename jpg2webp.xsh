#!/usr/bin/env xonsh
# -*- coding: utf-8 -*-
"""
Recursively convert all .jpg/.jpeg under ROOT_DIR to .webp.

- WebP quality: 75
- Max encoding effort: cwebp -m 6 -mt -af
- JPEG rotation handled via ImageMagick -auto-orient (pixels)
- EXIF/XMP/IPTC copied from original JPEG to WebP via exiftool
- Orientation tag is removed from the WebP (all other EXIF kept where supported)
- Resulting .webp files are written into ROOT_DIR (flat), not subfolders
- Original .jpg/.jpeg files are removed after successful conversion

Dependencies:
  - cwebp
  - ImageMagick (magick or convert)
  - exiftool

Usage:
  ./jpg2webp.xsh /path/to/rootdir
"""

from pathlib import Path
import sys
import subprocess
from shutil import which


def usage() -> None:
    print(f"Usage: {sys.argv[0]} ROOT_DIR", file=sys.stderr)
    sys.exit(1)


def ensure_cmd(name: str) -> None:
    if which(name) is None:
        print(f"Error: '{name}' not found in PATH.", file=sys.stderr)
        sys.exit(1)


# --- Parse args ---
if len(sys.argv) != 2:
    usage()

root = Path(sys.argv[1])

if not root.is_dir():
    print(f"Error: '{root}' is not a directory.", file=sys.stderr)
    sys.exit(1)

# --- Check requirements ---
ensure_cmd("cwebp")
im_cmd = "magick" if which("magick") is not None else "convert"
ensure_cmd(im_cmd)
ensure_cmd("exiftool")

jpg_exts = {".jpg", ".jpeg", ".JPG", ".JPEG"}

print(f"Converting JPEGs under: {root}")
print(f"All .webp outputs will be written directly into: {root}")


for path in root.rglob("*"):
    if path.suffix not in jpg_exts:
        continue

    # Build a flat output name based on the relative path
    rel = path.relative_to(root)        # e.g. "sub/dir/photo.jpg"
    rel_str = str(rel)
    safe = rel_str.replace("/", "__").replace("\\", "__")
    if "." in safe:
        base = safe.rsplit(".", 1)[0]
    else:
        base = safe
    out = root / f"{base}.webp"

    # Skip if WebP exists and is newer or same age
    try:
        if out.exists() and out.stat().st_mtime >= path.stat().st_mtime:
            print(f"[skip] {path} -> {out} (WebP up to date)")
            continue
    except FileNotFoundError:
        pass

    print(f"[conv] {path} -> {out}")

    # 1. ImageMagick: auto-orient pixels, strip metadata in the stream, output PNG to stdout
    im_proc = subprocess.Popen(
        [
            im_cmd,
            str(path),
            "-auto-orient",
            "-strip",    # strip here; we'll re-add metadata later via exiftool
            "PNG:-",
        ],
        stdout=subprocess.PIPE,
    )

    # 2. Pipe corrected pixels to cwebp
    webp_proc = subprocess.Popen(
        [
            "cwebp",
            "-q", "75",
            "-m", "6",
            "-mt",
            "-af",
            "-o", str(out),
            "--",
            "-",          # read from stdin
        ],
        stdin=im_proc.stdout,
    )

    im_proc.stdout.close()  # type: ignore[attr-defined]

    rc_webp = webp_proc.wait()
    rc_im = im_proc.wait()

    if rc_im != 0 or rc_webp != 0:
        print(
            f"[FAIL] {path} (ImageMagick={rc_im}, cwebp={rc_webp})",
            file=sys.stderr,
        )
        if out.exists():
            try:
                out.unlink()
            except Exception:
                pass
        continue

    if not out.exists() or out.stat().st_size == 0:
        print(
            f"[FAIL] {path}: tools reported success but no valid output file was created",
            file=sys.stderr,
        )
        continue

    # 3. Copy EXIF/XMP/IPTC from original JPEG to WebP, then drop Orientation
    exif_rc = subprocess.call(
        [
            "exiftool",
            "-TagsFromFile", str(path),
            "-exif:all",
            "-XMP:all",
            "-IPTC:all",
            "-Orientation=",        # clear in target
            "-overwrite_original",  # avoid *.webp_original
            str(out),
        ]
    )

    if exif_rc != 0:
        print(
            f"[WARN] exiftool failed for {out} (rc={exif_rc}). WebP kept but without copied EXIF.",
            file=sys.stderr,
        )

    # 4. Delete original JPEG on success
    try:
        path.unlink()
        print(f"[ ok ] {out} (removed original {path})")
    except Exception as e:
        print(f"[WARN] Could not delete {path}: {e}", file=sys.stderr)
