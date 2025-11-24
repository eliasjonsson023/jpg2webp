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
  ./jpg2webp.xsh [-j N] /path/to/rootdir
"""

import multiprocessing as mp
from concurrent.futures import ProcessPoolExecutor
from multiprocessing import cpu_count
from pathlib import Path
from shutil import which
import argparse
import sys

# Ensure the helper module is importable when invoked via xonsh.
SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from jpg2webp_util import *


def ensure_cmd(name: str) -> None:
    if which(name) is None:
        print(f"Error: '{name}' not found in PATH.", file=sys.stderr)
        sys.exit(1)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Recursively convert all .jpg/.jpeg under ROOT_DIR to .webp",
    )
    parser.add_argument("root", type=Path, help="Directory tree to process")
    parser.add_argument(
        "-j",
        "--jobs",
        type=int,
        default=1,
        metavar="N",
        help="Number of parallel conversion processes (default: 1)",
    )
    return parser.parse_args()
def main() -> None:
    args = parse_args()

    if args.jobs < 1:
        print("Error: --jobs must be at least 1", file=sys.stderr)
        sys.exit(1)

    root = args.root

    if not root.is_dir():
        print(f"Error: '{root}' is not a directory.", file=sys.stderr)
        sys.exit(1)

    # --- Check requirements ---
    ensure_cmd("cwebp")
    im_cmd = "magick" if which("magick") is not None else "convert"
    ensure_cmd(im_cmd)
    ensure_cmd("exiftool")

    jpg_exts = {".jpg", ".jpeg", ".JPG", ".JPEG"}
    paths = sorted(p for p in root.rglob("*") if p.suffix in jpg_exts)

    print(f"Converting JPEGs under: {root}")
    print(f"All .webp outputs will be written directly into: {root}")
    if args.jobs > 1:
        print(
            f"Using up to {args.jobs} parallel processes "
            f"(CPU max: {cpu_count()})",
        )

    tasks = [(str(path), str(root), im_cmd) for path in paths]

    if args.jobs == 1:
        for task in tasks:
            for message, is_err in convert_jpeg(task):
                print(message, file=sys.stderr if is_err else sys.stdout)
        return

    # Prefer fork to avoid pickling issues when running under xonsh; fall back to
    # the platform default if fork is unavailable (e.g., Windows).
    start_method = "fork" if "fork" in mp.get_all_start_methods() else None
    ctx = mp.get_context(start_method) if start_method else mp.get_context()

    with ProcessPoolExecutor(max_workers=args.jobs, mp_context=ctx) as executor:
        for messages in executor.map(convert_jpeg, tasks):
            for message, is_err in messages:
                print(message, file=sys.stderr if is_err else sys.stdout)


if __name__ == "__main__":
    main()
