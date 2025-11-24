from pathlib import Path
import subprocess


ConvertResult = list[tuple[str, bool]]


def convert_jpeg(args: tuple[str, str, str]) -> ConvertResult:
    path_str, root_str, im_cmd = args
    path = Path(path_str)
    root = Path(root_str)

    messages: ConvertResult = []

    # Build a flat output name based on the relative path
    rel = path.relative_to(root)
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
            messages.append((f"[skip] {path} -> {out} (WebP up to date)", False))
            return messages
    except FileNotFoundError:
        pass

    messages.append((f"[conv] {path} -> {out}", False))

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
        messages.append(
            (
                f"[FAIL] {path} (ImageMagick={rc_im}, cwebp={rc_webp})",
                True,
            )
        )
        if out.exists():
            try:
                out.unlink()
            except Exception:
                pass
        return messages

    if not out.exists() or out.stat().st_size == 0:
        messages.append(
            (
                "[FAIL] "
                f"{path}: tools reported success but no valid output file was created",
                True,
            )
        )
        return messages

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
        messages.append(
            (
                f"[WARN] exiftool failed for {out} (rc={exif_rc}). "
                "WebP kept but without copied EXIF.",
                True,
            )
        )

    # 4. Delete original JPEG on success
    try:
        path.unlink()
        messages.append((f"[ ok ] {out} (removed original {path})", False))
    except Exception as e:
        messages.append((f"[WARN] Could not delete {path}: {e}", True))

    return messages


__all__ = ["convert_jpeg", "ConvertResult"]
