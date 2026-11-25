#!/usr/bin/env python3
"""Generate one transparent character, then animate that same sprite locally.

stdin: {"description": "...", "style": "From description"}; stdout: schema-v1
pack JSON. build_pack(png_bytes, style) is the network-free entry point.
"""

from __future__ import annotations

import base64
import hashlib
import io
import json
import math
import sys
import warnings

from pack import PackError, dumps_pack

STYLES = ("From description", "Pixel art", "Soft illustration", "Paper cutout")
MAX_SOURCE_BYTES = 8 * 1024 * 1024
MAX_SOURCE_DIMENSION = 2048
MAX_REQUEST_BYTES = 32 * 1024
STATES = ("idle", "working", "happy", "sad", "sleeping", "greeting")
SIZE = 192
FRAME_COUNT = 12


def _style(style: str) -> str:
    if not isinstance(style, str) or style not in STYLES:
        raise PackError("Choose From description, Pixel art, Soft illustration, or Paper cutout.")
    return style


def _sprite(raw_png: bytes, pixel_art: bool):
    try:
        from PIL import Image, UnidentifiedImageError
    except ImportError:
        raise PackError("Install the pack helper's Pillow dependency first.") from None

    if not isinstance(raw_png, bytes) or not raw_png or len(raw_png) >= MAX_SOURCE_BYTES:
        raise PackError("The generated PNG must be smaller than 8 MiB. Regenerate the pet.")
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(io.BytesIO(raw_png), formats=["PNG"]) as source:
                width, height = source.size
                if (width < 1 or height < 1 or width > MAX_SOURCE_DIMENSION
                        or height > MAX_SOURCE_DIMENSION
                        or width * height > MAX_SOURCE_DIMENSION ** 2):
                    raise PackError("The generated PNG must be at most 2048 by 2048 pixels. Regenerate the pet.")
                if getattr(source, "is_animated", False):
                    raise PackError("Generate a single still PNG, not an animated image. Regenerate the pet.")
                source.load()
                rgba = source.convert("RGBA")
        alpha = rgba.getchannel("A")
        histogram = alpha.histogram()
        count = width * height
        visible = sum(histogram[32:])
        transparent = sum(histogram[:16])
        border = (sum(alpha.crop((0, 0, width, 1)).histogram()[:16])
                  + sum(alpha.crop((0, height - 1, width, height)).histogram()[:16])
                  + sum(alpha.crop((0, 0, 1, height)).histogram()[:16])
                  + sum(alpha.crop((width - 1, 0, width, height)).histogram()[:16]))
        if visible < max(16, count // 200):
            raise PackError("The generated character is empty or almost invisible. Regenerate with a clearly visible character.")
        if transparent < max(1, count // 50) or border < width + height:
            raise PackError("The generated image has an opaque background. Regenerate with a transparent background and space around the character.")
        # Ignore nearly invisible fringe pixels when finding the one shared crop.
        bounds = alpha.point(lambda value: 255 if value >= 32 else 0).getbbox()
        cropped = rgba.crop(bounds)
        sampling = Image.Resampling.NEAREST if pixel_art else Image.Resampling.LANCZOS
        cropped.thumbnail((126, 132), sampling)
        return cropped
    except PackError:
        raise
    except (UnidentifiedImageError, OSError, ValueError, SyntaxError, EOFError,
            OverflowError, Image.DecompressionBombError, Image.DecompressionBombWarning):
        raise PackError("The generated image is not a readable PNG. Regenerate the pet.") from None


def _effects(canvas, state: str, phase: float) -> None:
    from PIL import ImageDraw

    draw = ImageDraw.Draw(canvas)
    ink = (65, 83, 112, 255)
    gold = (236, 172, 55, 255)
    if state == "working":
        # A small activity indicator sits beside, never over, the character.
        for index in range(3):
            height = 5 + int(11 * (0.5 + 0.5 * math.sin(phase + index * 1.6)))
            x = 157 + index * 7
            draw.rounded_rectangle((x, 151 - height, x + 4, 151), radius=2, fill=ink)
    elif state in ("happy", "greeting"):
        x, y = (155, 45) if state == "happy" else (159, 62)
        radius = 4 + round(2 * (1 + math.sin(phase)))
        draw.line((x - radius, y, x + radius, y), fill=gold, width=2)
        draw.line((x, y - radius, x, y + radius), fill=gold, width=2)
        if state == "greeting":
            draw.arc((143, 77, 165, 104), 285, 65, fill=ink, width=2)
            draw.arc((148, 72, 173, 109), 285, 65, fill=ink, width=2)
    elif state == "sad":
        y = 72 + round(8 * (phase / (2 * math.pi)))
        blue = (87, 157, 207, 240)
        draw.polygon(((153, y - 6), (149, y + 2), (157, y + 2)), fill=blue)
        draw.ellipse((149, y - 1, 157, y + 7), fill=blue)
    elif state == "sleeping":
        # Draw Z shapes explicitly so installed fonts cannot affect the pack.
        rise = round(5 * math.sin(phase))
        for x, y, size in ((143, 75 + rise, 7), (156, 58 + rise, 10)):
            draw.line((x, y, x + size, y, x, y + size, x + size, y + size), fill=ink, width=2)


def _frame(sprite, state: str, index: int, pixel_art: bool):
    from PIL import Image

    phase = 2 * math.pi * index / FRAME_COUNT
    wave = math.sin(phase)
    sx, sy, angle, dx, dy = 1.0, 1.0, 0.0, 0, 0
    if state == "idle":
        sy = 1 + 0.018 * wave
        dy = -round(2 * wave)
    elif state == "working":
        angle = 3 * math.sin(phase * 2)
        dy = -round(2 * abs(math.sin(phase * 2)))
    elif state == "happy":
        jump = max(0, wave)
        sx, sy = 1 - 0.04 * jump, 1 + 0.04 * jump
        dy = -round(17 * jump)
        angle = 5 * wave
    elif state == "sad":
        sx, sy, angle = 1.04, 0.91 + 0.01 * wave, -7
        dy = 3
    elif state == "sleeping":
        sx, sy, angle = 1.08 + 0.015 * wave, 0.79 + 0.025 * wave, 10
        dy = 5
    elif state == "greeting":
        angle = 12 * wave
        dx = round(5 * wave)
        dy = -round(4 * abs(wave))
    resize = Image.Resampling.NEAREST if pixel_art else Image.Resampling.LANCZOS
    rotate = Image.Resampling.NEAREST if pixel_art else Image.Resampling.BICUBIC
    pose = sprite.resize((max(1, round(sprite.width * sx)), max(1, round(sprite.height * sy))), resize)
    pose = pose.rotate(angle, resample=rotate, expand=True)
    canvas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    canvas.alpha_composite(pose, ((SIZE - pose.width) // 2 + dx, 166 - pose.height + dy))
    _effects(canvas, state, phase)
    return canvas


def _png(frame) -> str:
    with io.BytesIO() as output:
        frame.save(output, format="PNG")
        return base64.b64encode(output.getvalue()).decode("ascii")


def _gif(frames, duration: int, pixel_art: bool) -> str:
    from PIL import Image

    # Reserve index 255 explicitly: palette quantization alone loses alpha.
    # All frames use disposal=2 so transparent pixels erase previous poses.
    palette_frames = []
    dither = Image.Dither.NONE if pixel_art else Image.Dither.FLOYDSTEINBERG
    for frame in frames:
        indexed = frame.convert("RGB").quantize(colors=255, dither=dither)
        indexed.putpalette((indexed.getpalette() + [0] * 768)[:768])
        mask = frame.getchannel("A").point(lambda alpha: 255 if alpha < 128 else 0)
        indexed.paste(255, mask=mask)
        indexed.info["transparency"] = 255
        palette_frames.append(indexed)
    try:
        with io.BytesIO() as output:
            palette_frames[0].save(
                output, format="GIF", save_all=True, append_images=palette_frames[1:],
                duration=duration, loop=0, disposal=2, transparency=255,
                background=255, optimize=False,
            )
            return base64.b64encode(output.getvalue()).decode("ascii")
    finally:
        for frame in palette_frames:
            frame.close()


def build_pack(raw_png: bytes, style: str) -> dict:
    """Build and validate a complete pack offline from one transparent PNG."""
    style = _style(style)
    pixel_art = style == "Pixel art"
    sprite = _sprite(raw_png, pixel_art)
    durations = {"idle": 140, "working": 85, "happy": 75, "sad": 180,
                 "sleeping": 230, "greeting": 95}
    images = {}
    try:
        for state in STATES:
            frames = [_frame(sprite, state, index, pixel_art) for index in range(FRAME_COUNT)]
            try:
                images[state] = {"still": _png(frames[0]),
                                 "motion": _gif(frames, durations[state], pixel_art)}
            finally:
                for frame in frames:
                    frame.close()
    finally:
        sprite.close()
    manifest = {
        "schema_version": 1,
        "id": "generated-" + hashlib.sha256(raw_png).hexdigest()[:24],
        "name": "New pet",
        "author": "Generated with OpenAI",
        "style": style,
        "images": images,
    }
    # Always return the validator's sanitized assets, not our original encodings.
    return json.loads(dumps_pack(manifest))


def _request() -> tuple[str, str]:
    raw = sys.stdin.buffer.read(MAX_REQUEST_BYTES + 1)
    if len(raw) > MAX_REQUEST_BYTES:
        raise PackError("The generation request is too large.")

    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise PackError("The generation request contains duplicate fields.")
            result[key] = value
        return result

    try:
        request = json.loads(raw.decode("utf-8"), object_pairs_hook=unique)
    except (ValueError, UnicodeError, RecursionError):
        raise PackError("Send a JSON object containing description and style.") from None
    if type(request) is not dict or set(request) != {"description", "style"}:
        raise PackError("Send a JSON object containing only description and style.")
    description = request["description"]
    if not isinstance(description, str) or not description.strip() or len(description) > 4000:
        raise PackError("Describe the pet using 1 to 4000 characters.")
    return description.strip(), _style(request["style"])


def main() -> int:
    try:
        if len(sys.argv) != 1:
            raise PackError("Send the generation request as JSON on stdin; no arguments are supported.")
        description, style = _request()
        # Import only for the online CLI. Offline build_pack never loads credentials.
        from openai_image import generate_image

        manifest = build_pack(generate_image(description, style), style)
        sys.stdout.buffer.write(json.dumps(manifest, ensure_ascii=False, separators=(",", ":")).encode("utf-8") + b"\n")
        return 0
    except PackError as error:
        print("Tern Pets: " + " ".join(str(error).split()), file=sys.stderr)
        return 1
    except ImportError:
        print("Tern Pets: Install the generation helper dependencies first.", file=sys.stderr)
        return 1
    except (OSError, ValueError, TypeError, RuntimeError):
        print("Tern Pets: Generation could not finish. Try generating the pet again.", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
