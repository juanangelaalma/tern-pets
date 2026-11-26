#!/usr/bin/env python3
"""Portable Tern Pets schema-v1/v2 packs (Python 3.10+, Pillow).

Public API: normalize_pack(dict) -> dict, loads_pack(bytes | str) -> dict,
dumps_pack(dict) -> bytes, import_pack(path) -> dict, export_pack(path, dict).
Codex imports also accept an explicit pet.json beside spritesheet.webp or
spritesheet.png. Version 2 requires description and all official Codex rows;
its stills are PNG and its motions lossless animated WebP, at 192x208 pixels.
Transport limits are 8 MiB for v1 and 15 MiB for v2; assets are at most 2 MiB.
All APIs validate and sanitize embedded rasters; failures raise PackError.
Only import/export touch files. No archive entries, URLs, or executable hooks
are supported. Missing states are deliberately not synthesized.
"""

from __future__ import annotations

import base64
import binascii
import io
import json
import os
import re
import stat
import struct
import tempfile
import sys
import warnings
from pathlib import Path
from typing import Any

MAX_PACK_BYTES = 8 * 1024 * 1024
MAX_CODEX_PACK_BYTES = 15 * 1024 * 1024
MAX_ASSET_BYTES = 2 * 1024 * 1024
MAX_DIMENSION = 1024
MAX_FRAME_PIXELS = 1024 * 1024
MAX_FRAMES = 64
MAX_TOTAL_PIXELS = 16 * 1024 * 1024
MAX_TEXT_LENGTH = 80
STATES = (
    "idle", "working", "happy", "sad", "sleeping", "greeting", "thinking", "excited"
)
FIELDS = {"schema_version", "id", "name", "author", "style", "images"}


class PackError(ValueError):
    """A safe, fixed diagnostic suitable for displaying to users."""


class _AssetBuffer(io.BytesIO):
    def write(self, data: bytes) -> int:
        if self.tell() + len(data) > MAX_ASSET_BYTES:
            raise PackError("An image is too large. Use smaller images.")
        return super().write(data)


def _text(value: Any) -> str:
    if (
        not isinstance(value, str)
        or not 1 <= len(value) <= MAX_TEXT_LENGTH
        or value != value.strip(" \t\r\n\v\f")
        or any(
            ord(char) < 32 or 127 <= ord(char) <= 159
            or 0xD800 <= ord(char) <= 0xDFFF
            or 0x202A <= ord(char) <= 0x202E or 0x2066 <= ord(char) <= 0x2069
            for char in value
        )
    ):
        raise PackError("Pack names, author and style must be short plain text.")
    return value


def _raster(encoded: Any, kind: str, pixels: list[int]) -> str:
    # Import lazily so even a missing optional dependency gets a safe diagnostic.
    try:
        from PIL import Image, UnidentifiedImageError
    except ImportError:
        raise PackError("Install the pack helper's Pillow dependency first.") from None

    if not isinstance(encoded, str) or len(encoded) > 4 * ((MAX_ASSET_BYTES + 2) // 3):
        raise PackError("An image is missing or too large.")
    try:
        raw = base64.b64decode(encoded, validate=True)
    except (ValueError, binascii.Error):
        raise PackError("Images must use standard base64 encoding.") from None
    if not raw or len(raw) > MAX_ASSET_BYTES:
        raise PackError("An image is missing or too large.")
    frames = []
    durations = []
    old_max_pixels = Image.MAX_IMAGE_PIXELS
    Image.MAX_IMAGE_PIXELS = MAX_FRAME_PIXELS
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            # Restrict decoder selection: never allow SVG, EPS or external tools.
            with Image.open(io.BytesIO(raw), formats=[kind]) as image:
                if image.format != kind:
                    raise PackError("Still images must be PNG; motion images must be GIF.")
                width, height = image.size
                if (
                    width < 1 or height < 1
                    or width > MAX_DIMENSION or height > MAX_DIMENSION
                    or width * height > MAX_FRAME_PIXELS
                ):
                    raise PackError("Images must be at most 1024 by 1024 pixels.")
                # Iterate rather than asking n_frames, which scans unbounded GIFs.
                for index in range(MAX_FRAMES + 1):
                    try:
                        image.seek(index)
                    except EOFError:
                        break
                    if index == MAX_FRAMES or (kind == "PNG" and index != 0):
                        raise PackError("Use still PNGs and GIFs with at most 64 frames.")
                    width, height = image.size
                    if (
                        width < 1 or height < 1
                        or width > MAX_DIMENSION or height > MAX_DIMENSION
                        or width * height > MAX_FRAME_PIXELS
                    ):
                        raise PackError("Images must be at most 1024 by 1024 pixels.")
                    pixels[0] += width * height
                    if pixels[0] > MAX_TOTAL_PIXELS:
                        raise PackError("The pack has too many decoded image pixels.")
                    image.load()
                    frame = image.convert("RGBA")
                    # Strip all source metadata, comments and application blocks.
                    frame.info.clear()
                    duration = max(20, min(10000, int(image.info.get("duration", 100))))
                    if frames and frame.tobytes() == frames[-1].tobytes():
                        frame.close()
                        durations[-1] = min(10000, durations[-1] + duration)
                        continue
                    frames.append(frame)
                    durations.append(duration)
                if not frames:
                    raise PackError("An image has no readable frames.")
            with _AssetBuffer() as output:
                if kind == "PNG":
                    frames[0].save(output, format="PNG")
                else:
                    frames[0].save(
                        output, format="GIF", save_all=True,
                        append_images=frames[1:], duration=durations,
                        loop=0, disposal=2, optimize=False,
                    )
                return base64.b64encode(output.getvalue()).decode("ascii")
    except PackError:
        raise
    except (UnidentifiedImageError, OSError, ValueError, SyntaxError, EOFError,
            OverflowError, IndexError, struct.error, Image.DecompressionBombError, Image.DecompressionBombWarning):
        raise PackError("An image is damaged or is not a supported PNG or GIF.") from None
    finally:
        Image.MAX_IMAGE_PIXELS = old_max_pixels
        for frame in frames:
            frame.close()


def _serialize(pack: dict[str, Any]) -> bytes:
    data = json.dumps(pack, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode("utf-8")
    limit = MAX_CODEX_PACK_BYTES if pack.get("schema_version") == 2 else MAX_PACK_BYTES
    if len(data) > limit:
        raise PackError(f"The pack exceeds the {limit // (1024 * 1024)} MiB size limit.")
    return data


def normalize_pack(manifest: dict[str, Any]) -> dict[str, Any]:
    """Validate exact schema and return metadata-free, embedded PNG/GIF assets.

    Limits: 8 MiB JSON; 2 MiB per encoded raster before/after sanitization;
    1024x1024 pixels/frame; 64 frames/GIF; 16,777,216 pixels across all frames.
    Text fields are 1..80 Unicode characters without controls or edge whitespace;
    IDs are 1..64 lowercase ASCII letters/digits/hyphens, beginning alphanumeric.
    GIF playback is normalized to infinite looping and 20..10,000 ms/frame.
    """
    if type(manifest) is dict and type(manifest.get("schema_version")) is int and manifest["schema_version"] == 2:
        return _normalize_codex(manifest)
    if type(manifest) is not dict or set(manifest) != FIELDS:
        raise PackError("The pack does not match schema version 1.")
    if type(manifest["schema_version"]) is not int or manifest["schema_version"] != 1:
        raise PackError("This pack schema version is not supported.")
    identifier = manifest["id"]
    if not isinstance(identifier, str) or re.fullmatch(r"[a-z0-9][a-z0-9-]{0,63}", identifier) is None:
        raise PackError("The pack ID must be a short lowercase identifier.")
    name, author, style = (_text(manifest[field]) for field in ("name", "author", "style"))
    images = manifest["images"]
    if type(images) is not dict or "idle" not in images or not set(images) <= set(STATES):
        raise PackError("The pack needs idle images and only supported pet states.")
    normalized = {}
    pixels = [0]
    for state in STATES:
        if state not in images:
            continue
        entry = images[state]
        if type(entry) is not dict or set(entry) not in ({"still"}, {"still", "motion"}):
            raise PackError("Each state needs a still image and optional motion image.")
        normalized[state] = {"still": _raster(entry["still"], "PNG", pixels)}
        if "motion" in entry:
            normalized[state]["motion"] = _raster(entry["motion"], "GIF", pixels)
    result = {
        "schema_version": 1, "id": identifier, "name": name,
        "author": author, "style": style, "images": normalized,
    }
    _serialize(result)
    return result


def _normalize_codex(manifest: dict[str, Any]) -> dict[str, Any]:
    from codex_atlas import normalize_images, validate_transport
    if set(manifest) != FIELDS | {"description"}:
        raise PackError("The pack does not match schema version 2.")
    result = _codex_metadata(
        identifier=manifest["id"], name=manifest["name"], description=manifest["description"],
        author=manifest["author"], style=manifest["style"],
    )
    # Reject excessive transport size before decoding any embedded assets.
    validate_transport(manifest["images"])
    _serialize(manifest)
    result["images"] = normalize_images(manifest["images"])
    _serialize(result)
    return result


def _codex_metadata(*, identifier: Any, name: Any, description: Any,
                    author: Any, style: Any) -> dict[str, Any]:
    """Shared metadata checks for imported packs and trusted atlas encoding."""
    if not isinstance(identifier, str) or re.fullmatch(r"[a-z0-9][a-z0-9-]{0,63}", identifier) is None:
        raise PackError("The pack ID must be a short lowercase identifier.")
    return {
        "schema_version": 2, "id": identifier, "name": _text(name),
        "author": _text(author), "style": _text(style), "description": _description(description),
    }


def _description(value: Any) -> str:
    if (
        not isinstance(value, str) or not 1 <= len(value) <= 280
        or value != value.strip(" \t\r\n\v\f")
        or any(
            ord(char) < 32 or 127 <= ord(char) <= 159
            or 0xD800 <= ord(char) <= 0xDFFF
            or 0x202A <= ord(char) <= 0x202E or 0x2066 <= ord(char) <= 0x2069
            for char in value
        )
    ):
        raise PackError("The Codex description must be short plain text (1 to 280 characters).")
    return value


def _object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result = {}
    for key, value in pairs:
        if key in result:
            raise PackError("The pack contains duplicate JSON fields.")
        result[key] = value
    return result


def _invalid_constant(value: str) -> None:
    raise PackError("The pack must contain strict JSON.")


def _parse_json(data: bytes | str) -> Any:
    """Read bounded strict UTF-8 JSON, rejecting duplicate fields and nonfinite values."""
    if not isinstance(data, (bytes, str)):
        raise PackError("The pack must contain UTF-8 JSON.")
    try:
        if isinstance(data, str):
            data = data.encode("utf-8")
        if len(data) > MAX_CODEX_PACK_BYTES:
            raise PackError("The pack exceeds the 15 MiB size limit.")
        manifest = json.loads(
            data.decode("utf-8"), object_pairs_hook=_object, parse_constant=_invalid_constant
        )
        if len(data) > MAX_PACK_BYTES and not (
            type(manifest) is dict and type(manifest.get("schema_version")) is int
            and manifest["schema_version"] == 2
        ):
            raise PackError("The pack exceeds the 8 MiB size limit.")
    except json.JSONDecodeError as error:
        raise PackError(f"Invalid JSON at line {error.lineno}, column {error.colno}: {error.msg}.") from None
    except UnicodeError:
        raise PackError("The pack must be encoded as UTF-8.") from None
    except (ValueError, RecursionError) as error:
        if isinstance(error, PackError):
            raise
        raise PackError("The pack must contain valid UTF-8 JSON.") from None
    return manifest


def loads_pack(data: bytes | str) -> dict[str, Any]:
    """Read and normalize a bounded strict JSON portable pack."""
    return normalize_pack(_parse_json(data))


def dumps_pack(manifest: dict[str, Any]) -> bytes:
    """Return normalized UTF-8 JSON (v1: at most 8 MiB; v2: at most 15 MiB)."""
    return _serialize(normalize_pack(manifest))


def _open_import(path: str | os.PathLike[str]) -> int:
    if os.name != "nt":
        return os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)

    # lstat + open cannot reject a raced Windows junction or symlink. Open the
    # final reparse point itself, then query attributes on that same handle.
    import ctypes
    import msvcrt
    from ctypes import wintypes

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    create = kernel.CreateFileW
    create.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                       wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
    create.restype = wintypes.HANDLE
    query = kernel.GetFileInformationByHandleEx
    query.argtypes = [wintypes.HANDLE, ctypes.c_int, wintypes.LPVOID, wintypes.DWORD]
    query.restype = wintypes.BOOL
    close = kernel.CloseHandle
    close.argtypes = [wintypes.HANDLE]
    path = os.fspath(path)
    handle = create(path, 0x80000000, 7, None, 3, 0x00200000, None)
    if handle == wintypes.HANDLE(-1).value:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        attrs = (wintypes.DWORD * 2)()
        if not query(handle, 9, ctypes.byref(attrs), ctypes.sizeof(attrs)):
            raise ctypes.WinError(ctypes.get_last_error())
        if attrs[0] & stat.FILE_ATTRIBUTE_REPARSE_POINT:
            raise PackError("Choose a regular pack file, not a symbolic link.")
        descriptor = msvcrt.open_osfhandle(handle, os.O_RDONLY | os.O_BINARY)
        handle = None  # the descriptor owns the handle
        return descriptor
    finally:
        if handle is not None:
            close(handle)


def _read_import(path: str | os.PathLike[str], limit: int = MAX_PACK_BYTES) -> bytes:
    """Read a bounded regular file without following a final-component symlink."""
    descriptor = None
    try:
        descriptor = _open_import(path)
        info = os.fstat(descriptor)
        if not stat.S_ISREG(info.st_mode):
            raise PackError("Choose a regular pack file.")
        if info.st_size > limit:
            raise PackError("The imported file exceeds its size limit.")
        with os.fdopen(descriptor, "rb") as source:
            descriptor = None
            data = source.read(limit + 1)
        if len(data) > limit:
            raise PackError("The imported file exceeds its size limit.")
        return data
    except OSError:
        raise PackError("The pack file could not be read.") from None
    finally:
        if descriptor is not None:
            os.close(descriptor)


def import_pack(path: str | os.PathLike[str]) -> dict[str, Any]:
    """Import a portable pack or an explicit local Codex pet.json manifest."""
    path = Path(path)
    data = _read_import(path, MAX_CODEX_PACK_BYTES)
    if path.name.lower() != "pet.json":
        return loads_pack(data)
    manifest = _parse_json(data)
    required = {"id", "displayName", "description", "spritesheetPath"}
    if type(manifest) is not dict or not required <= manifest.keys() <= required | {"spriteVersionNumber"}:
        raise PackError("The Codex pet.json does not match the supported manifest fields.")
    sprite_version = manifest.get("spriteVersionNumber", 1)
    if type(sprite_version) is not int or sprite_version not in (1, 2):
        raise PackError("Codex spriteVersionNumber must be 1 or 2.")
    sheet = manifest["spritesheetPath"]
    if not isinstance(sheet, str) or sheet not in ("spritesheet.webp", "spritesheet.png"):
        raise PackError("Codex spritesheetPath must name the sibling spritesheet.webp or spritesheet.png.")
    identifier = manifest["id"]
    if not isinstance(identifier, str) or re.fullmatch(r"[a-z0-9][a-z0-9-]{0,63}", identifier) is None:
        raise PackError("The pack ID must be a short lowercase identifier.")
    name = _text(manifest["displayName"])
    description = _description(manifest["description"])
    from codex_atlas import atlas_to_pack
    return atlas_to_pack(
        _read_import(path.parent / sheet, MAX_CODEX_PACK_BYTES), identifier=identifier, name=name,
        description=description, sprite_version=sprite_version,
    )


def export_pack(path: str | os.PathLike[str], manifest: dict[str, Any]) -> None:
    """Validate before exclusively creating a regular file; never overwrite a path."""
    _create_pack(path, dumps_pack(manifest))


def _create_pack(path: str | os.PathLike[str], data: bytes) -> None:
    destination = Path(path)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(dir=destination.parent, prefix=".tern-pet-", delete=False) as stream:
            temporary = stream.name
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        # Windows rename never replaces a destination. Link offers the same
        # exclusive, atomic publication on POSIX.
        if os.name == "nt":
            os.rename(temporary, destination)
            temporary = None
        else:
            os.link(temporary, destination)
    except FileExistsError:
        raise PackError("A file already exists there. Choose another destination.") from None
    except OSError:
        raise PackError("The pack file could not be written. Choose another destination.") from None
    finally:
        if temporary is not None:
            try:
                os.unlink(temporary)
            except OSError:
                pass


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    try:
        if len(args) != 2 or args[0] not in ("import", "export"):
            raise PackError("Use pack.py import PATH or pack.py export PATH.")
        if args[0] == "import":
            # Do not normalize twice; this result is already sanitized.
            sys.stdout.buffer.write(_serialize(import_pack(Path(args[1]))))
        else:
            manifest = loads_pack(sys.stdin.buffer.read(MAX_CODEX_PACK_BYTES + 1))
            _create_pack(Path(args[1]), _serialize(manifest))
        return 0
    except (PackError, OSError, ValueError, RecursionError, MemoryError) as error:
        message = str(error) if isinstance(error, PackError) else "The pack could not be processed."
        print("Tern Pets: " + message, file=sys.stderr)
        return 1


if __name__ == "__main__":
    # Share exception types with the codec when this file is invoked as a CLI.
    sys.modules["pack"] = sys.modules[__name__]
    raise SystemExit(main())
