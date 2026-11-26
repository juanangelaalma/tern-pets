"""Codex fixed atlas geometry and metadata-free schema-v2 image codec.

ROWS maps the official row names, in atlas order, to exact millisecond timings.
atlas_to_pack accepts encoded PNG/WebP bytes or an in-memory Pillow image.
"""
from __future__ import annotations

import base64
import binascii
import io
import struct
import warnings
from typing import Any

CELL_SIZE = (192, 208)
ATLAS_SIZE = (1536, 1872)
LOOK_ATLAS_SIZE = (1536, 2288)
ROWS = {
    "idle": (280, 110, 110, 140, 140, 320),
    "running-right": (120,) * 7 + (220,),
    "running-left": (120,) * 7 + (220,),
    "waving": (140,) * 3 + (280,),
    "jumping": (140,) * 4 + (280,),
    "failed": (140,) * 7 + (240,),
    "waiting": (150,) * 5 + (260,),
    "running": (120,) * 5 + (220,),
    "review": (150,) * 5 + (280,),
}


def _dependencies():
    from pack import PackError
    try:
        from PIL import Image
    except ImportError:
        raise PackError("Install the pack helper's Pillow dependency first.") from None
    return Image, PackError


def _chunk(kind: bytes, data: bytes) -> bytes:
    return kind + struct.pack("<I", len(data)) + data + (b"\0" if len(data) & 1 else b"")


def _chunks(data: bytes, start: int = 12):
    _, PackError = _dependencies()
    position = start
    while position < len(data):
        if position + 8 > len(data):
            raise PackError("A WebP image has damaged chunk headers.")
        kind = data[position:position + 4]
        length = struct.unpack_from("<I", data, position + 4)[0]
        end = position + 8 + length
        padded = end + (length & 1)
        if padded > len(data):
            raise PackError("A WebP image has damaged chunk lengths.")
        yield kind, data[position + 8:end]
        position = padded


def _u24(value: int) -> bytes:
    return value.to_bytes(3, "little")


def _webp_frames(raw: bytes, durations: tuple[int, ...]) -> None:
    """Bound frame count, geometry and timing before libwebp allocates frames."""
    _, PackError = _dependencies()
    if (len(raw) < 12 or raw[:4] != b"RIFF" or raw[8:12] != b"WEBP"
            or struct.unpack_from("<I", raw, 4)[0] != len(raw) - 8):
        raise PackError("Motion images must be valid animated WebP.")
    seen_header = seen_animation = False
    count = 0
    for kind, data in _chunks(raw):
        if kind == b"VP8X":
            if seen_header or len(data) != 10 or not data[0] & 2:
                raise PackError("Motion images need one animated WebP canvas.")
            size = (int.from_bytes(data[4:7], "little") + 1,
                    int.from_bytes(data[7:10], "little") + 1)
            if size != CELL_SIZE:
                raise PackError("Codex images must be exactly 192 by 208 pixels.")
            seen_header = True
        elif kind == b"ANIM":
            if not seen_header or seen_animation or len(data) != 6 or data != b"\0" * 6:
                raise PackError("Codex animations must loop forever on a transparent canvas.")
            seen_animation = True
        elif kind == b"ANMF":
            if not seen_animation or count >= len(durations) or len(data) < 16:
                raise PackError("A Codex animation has the wrong frame count.")
            x = int.from_bytes(data[0:3], "little") * 2
            y = int.from_bytes(data[3:6], "little") * 2
            width = int.from_bytes(data[6:9], "little") + 1
            height = int.from_bytes(data[9:12], "little") + 1
            duration = int.from_bytes(data[12:15], "little")
            if (x + width > CELL_SIZE[0] or y + height > CELL_SIZE[1]
                    or duration != durations[count] or data[15] & ~3):
                raise PackError("A Codex animation has incorrect frame geometry or timing.")
            image_chunks = list(_chunks(data, 16))
            kinds = [part[0] for part in image_chunks]
            if kinds not in ([b"VP8L"], [b"VP8"], [b"ALPH", b"VP8"]):
                raise PackError("A Codex animation contains unsupported frame data.")
            # Check compressed image dimensions before decoding. ANMF geometry
            # alone cannot bound a malicious embedded VP8/VP8L payload.
            payload = image_chunks[-1][1]
            if kinds[-1] == b"VP8L":
                if len(payload) < 5 or payload[0] != 0x2f:
                    raise PackError("A Codex WebP frame is damaged.")
                bits = int.from_bytes(payload[1:5], "little")
                encoded_size = ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1)
            else:
                if len(payload) < 10 or payload[3:6] != b"\x9d\x01\x2a":
                    raise PackError("A Codex WebP frame is damaged.")
                encoded_size = (int.from_bytes(payload[6:8], "little") & 0x3fff,
                                int.from_bytes(payload[8:10], "little") & 0x3fff)
            if encoded_size != (width, height):
                raise PackError("A Codex WebP frame has inconsistent dimensions.")
            count += 1
        elif kind not in (b"ICCP", b"EXIF", b"XMP "):
            raise PackError("A Codex animation contains unsupported WebP chunks.")
    if count != len(durations):
        raise PackError("A Codex animation has the wrong frame count.")


def _visible(frame) -> None:
    Image, PackError = _dependencies()
    alpha = frame.getchannel("A")
    try:
        occupied = sum(alpha.histogram()[1:])
        if occupied < 50 or occupied > CELL_SIZE[0] * CELL_SIZE[1] * 0.95:
            raise PackError("Codex cells need a visible pet and a transparent background.")
        transparent = alpha.point([255] + [0] * 255)
        hidden = Image.new("RGB", frame.size)
        try:
            hidden.paste(frame, (0, 0), transparent)
            if hidden.getbbox() is not None:
                raise PackError("Fully transparent Codex pixels must have zero RGB values.")
        finally:
            hidden.close()
            transparent.close()
    finally:
        alpha.close()


def _encode_still(frame) -> bytes:
    from pack import _AssetBuffer
    with _AssetBuffer() as output:
        frame.save(output, format="PNG")
        return output.getvalue()


def _encode_motion(frames, durations: tuple[int, ...]) -> bytes:
    """Mux full lossless frames ourselves: WebPAnimEncoder merges equal frames."""
    from pack import MAX_ASSET_BYTES, PackError
    canvas = bytes((0x12, 0, 0, 0)) + _u24(CELL_SIZE[0] - 1) + _u24(CELL_SIZE[1] - 1)
    chunks = [_chunk(b"VP8X", canvas), _chunk(b"ANIM", b"\0" * 6)]
    total = 12 + sum(map(len, chunks))
    for frame, duration in zip(frames, durations):
        with io.BytesIO() as output:
            frame.save(output, format="WEBP", lossless=True, exact=True, method=6)
            payload = b"".join(_chunk(kind, data) for kind, data in _chunks(output.getvalue())
                               if kind in (b"VP8L", b"ALPH", b"VP8"))
        header = b"\0" * 6 + _u24(CELL_SIZE[0] - 1) + _u24(CELL_SIZE[1] - 1)
        # No blend: every frame replaces the entire transparent canvas.
        chunk = _chunk(b"ANMF", header + _u24(duration) + b"\x02" + payload)
        total += len(chunk)
        if total > MAX_ASSET_BYTES:
            raise PackError("An image is too large. Use smaller images.")
        chunks.append(chunk)
    body = b"WEBP" + b"".join(chunks)
    return b"RIFF" + struct.pack("<I", len(body)) + body


def _decode_base64(value: Any) -> bytes:
    from pack import MAX_ASSET_BYTES, PackError
    if not isinstance(value, str) or len(value) > 4 * ((MAX_ASSET_BYTES + 2) // 3):
        raise PackError("An image is missing or too large.")
    try:
        raw = base64.b64decode(value, validate=True)
    except (ValueError, binascii.Error):
        raise PackError("Images must use standard base64 encoding.") from None
    if not raw or len(raw) > MAX_ASSET_BYTES:
        raise PackError("An image is missing or too large.")
    return raw


def _static_geometry(raw: bytes, expected: tuple[int, int]) -> None:
    """Reject oversized compressed canvases before handing bytes to a decoder."""
    _, PackError = _dependencies()
    sizes = []
    if raw.startswith(b"\x89PNG\r\n\x1a\n"):
        if len(raw) < 33 or raw[8:16] != b"\0\0\0\rIHDR":
            raise PackError("A Codex PNG has a damaged image header.")
        sizes.append(struct.unpack_from(">II", raw, 16))
    elif (len(raw) >= 12 and raw[:4] == b"RIFF" and raw[8:12] == b"WEBP"
          and struct.unpack_from("<I", raw, 4)[0] == len(raw) - 8):
        for kind, data in _chunks(raw):
            if kind == b"VP8X":
                if len(data) != 10 or data[0] & 2:
                    raise PackError("Codex spritesheets must not be animated.")
                sizes.append((int.from_bytes(data[4:7], "little") + 1,
                              int.from_bytes(data[7:10], "little") + 1))
            elif kind == b"VP8L":
                if len(data) < 5 or data[0] != 0x2f:
                    raise PackError("A Codex WebP image has a damaged header.")
                bits = int.from_bytes(data[1:5], "little")
                sizes.append(((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1))
            elif kind == b"VP8":
                if len(data) < 10 or data[3:6] != b"\x9d\x01\x2a":
                    raise PackError("A Codex WebP image has a damaged header.")
                sizes.append((int.from_bytes(data[6:8], "little") & 0x3fff,
                              int.from_bytes(data[8:10], "little") & 0x3fff))
            elif kind in (b"ANIM", b"ANMF"):
                raise PackError("Codex spritesheets must not be animated.")
    if not sizes or any(size != expected for size in sizes):
        raise PackError(f"Expected a Codex image measuring {expected[0]} by {expected[1]} pixels.")


def validate_transport(images: Any) -> None:
    from pack import MAX_ASSET_BYTES, MAX_CODEX_PACK_BYTES, PackError
    if type(images) is not dict or set(images) != set(ROWS):
        raise PackError("Codex packs require exactly the nine official animation rows.")
    total = 0
    for entry in images.values():
        if type(entry) is not dict or set(entry) != {"still", "motion"}:
            raise PackError("Each Codex row needs a PNG still and animated WebP motion.")
        for value in entry.values():
            if (not isinstance(value, str) or not value.isascii()
                    or len(value) > 4 * ((MAX_ASSET_BYTES + 2) // 3)):
                raise PackError("An image is missing or too large.")
            total += len(value)
    if total > MAX_CODEX_PACK_BYTES:
        raise PackError("The pack exceeds the 15 MiB size limit.")


def normalize_images(images: Any) -> dict[str, dict[str, str]]:
    Image, PackError = _dependencies()
    validate_transport(images)
    result = {}
    try:
        for state, durations in ROWS.items():
            entry = images[state]
            still_raw = _decode_base64(entry["still"])
            _static_geometry(still_raw, CELL_SIZE)
            motion_raw = _decode_base64(entry["motion"])
            _webp_frames(motion_raw, durations)
            frames = []
            try:
                with Image.open(io.BytesIO(still_raw), formats=["PNG"]) as image:
                    if image.size != CELL_SIZE or getattr(image, "n_frames", 1) != 1:
                        raise PackError("Codex still images must be single 192 by 208 PNGs.")
                    still = image.convert("RGBA")
                try:
                    _visible(still)
                    still.info.clear()
                    encoded_still = _encode_still(still)
                    with Image.open(io.BytesIO(motion_raw), formats=["WEBP"]) as image:
                        if image.size != CELL_SIZE or image.n_frames != len(durations):
                            raise PackError("A Codex animation has incorrect dimensions or frame count.")
                        for index in range(len(durations)):
                            image.seek(index)
                            frame = image.convert("RGBA")
                            frames.append(frame)
                            _visible(frame)
                            frame.info.clear()
                        if still.tobytes() != frames[0].tobytes():
                            raise PackError("A Codex still must match its animation's first frame.")
                    result[state] = {
                        "still": base64.b64encode(encoded_still).decode("ascii"),
                        "motion": base64.b64encode(_encode_motion(frames, durations)).decode("ascii"),
                    }
                finally:
                    still.close()
            finally:
                for frame in frames:
                    frame.close()
    except PackError:
        raise
    except (OSError, ValueError, SyntaxError, EOFError, OverflowError, IndexError, struct.error,
            Image.DecompressionBombError, Image.DecompressionBombWarning):
        raise PackError("A Codex image is damaged or is not a supported PNG or WebP.") from None
    return result


def atlas_to_pack(atlas, *, identifier: str, name: str, description: str,
                  author: str = "Not specified", style: str = "Codex atlas",
                  sprite_version: int = 1) -> dict[str, Any]:
    """Validate official atlas cells and create a portable schema-v2 pack.

    Version 2 adds a neutral pose and two look-direction rows. These are
    validated but are not part of the nine portable animation loops.
    No resizing, palette conversion, alpha changes, or external programs are used.
    Encoded atlas input is bounded at 15 MiB; dimensions are checked before decode.
    """
    from pack import MAX_CODEX_PACK_BYTES, PackError, _codex_metadata, _serialize
    Image, _ = _dependencies()
    v2 = sprite_version == 2
    expected = LOOK_ATLAS_SIZE if v2 else ATLAS_SIZE
    result = _codex_metadata(
        identifier=identifier, name=name, description=description, author=author, style=style,
    )
    image = None
    try:
        if isinstance(atlas, bytes):
            if len(atlas) > MAX_CODEX_PACK_BYTES:
                raise PackError("The Codex spritesheet exceeds the 15 MiB size limit.")
            _static_geometry(atlas, expected)
            with warnings.catch_warnings():
                warnings.simplefilter("error", Image.DecompressionBombWarning)
                with Image.open(io.BytesIO(atlas), formats=["PNG", "WEBP"]) as source:
                    if source.size != expected or getattr(source, "n_frames", 1) != 1:
                        raise PackError(f"Expected a single {expected[0]} by {expected[1]} Codex spritesheet.")
                    if "A" not in source.getbands():
                        raise PackError("Codex spritesheets require an alpha channel.")
                    image = source.convert("RGBA")
        elif isinstance(atlas, Image.Image):
            if atlas.size != expected or "A" not in atlas.getbands():
                raise PackError(f"Codex spritesheets must be {expected[0]} by {expected[1]} with an alpha channel.")
            image = atlas.convert("RGBA")
        else:
            raise PackError("Choose a PNG or WebP Codex spritesheet.")
        if v2:
            width, height = CELL_SIZE
            for row in range(len(ROWS), expected[1] // height):
                for column in range(expected[0] // width):
                    with image.crop((column * width, row * height, (column + 1) * width, (row + 1) * height)) as frame:
                        _visible(frame)
        images = {}
        for row, (state, durations) in enumerate(ROWS.items()):
            frames = []
            try:
                for column in range(8):
                    frame = image.crop((column * CELL_SIZE[0], row * CELL_SIZE[1],
                                        (column + 1) * CELL_SIZE[0], (row + 1) * CELL_SIZE[1]))
                    if column < len(durations):
                        frames.append(frame)
                        _visible(frame)
                        frame.info.clear()
                    else:
                        try:
                            if v2 and row == 0 and column == len(durations):
                                _visible(frame)
                            elif any(high for _, high in frame.getextrema()):
                                raise PackError("Unused Codex atlas cells must be fully transparent with zero RGB.")
                        finally:
                            frame.close()
                images[state] = {
                    "still": base64.b64encode(_encode_still(frames[0])).decode("ascii"),
                    "motion": base64.b64encode(_encode_motion(frames, durations)).decode("ascii"),
                }
            finally:
                for frame in frames:
                    frame.close()
        result["images"] = images
        _serialize(result)
        return result
    except PackError:
        raise
    except (OSError, ValueError, SyntaxError, EOFError, OverflowError, IndexError, struct.error,
            Image.DecompressionBombError, Image.DecompressionBombWarning):
        raise PackError("The Codex spritesheet is damaged or is not a supported PNG or WebP.") from None
    finally:
        if image is not None:
            image.close()
