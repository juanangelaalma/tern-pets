#!/usr/bin/env python3
"""Opt-in canonical-reference generation of all nine official Codex pose strips.

generate_pack accepts injectable providers for offline orchestration tests.
"""

from __future__ import annotations

import hashlib
import io
import json
import sys
import warnings

from codex_atlas import ATLAS_SIZE, CELL_SIZE, ROWS, atlas_to_pack
from pack import PackError

STYLES = ("From description", "Pixel art", "Soft illustration", "Paper cutout")
MAX_SOURCE_BYTES = 8 * 1024 * 1024
MAX_SOURCE_DIMENSION = 2048
MAX_REQUEST_BYTES = 32 * 1024
STRIP_SIZE = (1536, 1024)
VIEW_TOP = 608
BASELINE = 800
_ACTIONS = {
    "idle": "Calm breathing and blinking, subtle low-distraction loop.",
    "running-right": "Locomotion facing and moving right; distinct successive gait poses.",
    "running-left": "Locomotion facing and moving left; distinct successive gait poses.",
    "waving": "Greeting: resting gesture, raise hand or equivalent, wave, return.",
    "jumping": "Anticipation, lift, airborne peak, descent, grounded settle. Preserve jump height.",
    "failed": "An error reaction: surprised, then sad or deflated, recovering gently.",
    "waiting": "Expectant asking pose, awaiting user approval, help, or input.",
    "running": "Focused task work: thinking, scanning, typing, effortful concentration. "
               "NOT locomotion: no jogging, sprinting, raised knees, long steps or pumping arms.",
    "review": "Focused inspecting and thinking, looking closely, then considering.",
}


def _style(style: str) -> str:
    if not isinstance(style, str) or style not in STYLES:
        raise PackError("Choose From description, Pixel art, Soft illustration, or Paper cutout.")
    return style


def _description(description: str) -> str:
    if not isinstance(description, str) or not description.strip() or len(description) > 4000:
        raise PackError("Describe the pet using 1 to 4000 characters.")
    return description.strip()


def _decode(raw_png: bytes):
    """Bound decoding before allocation; require a single actual PNG."""
    try:
        from PIL import Image, UnidentifiedImageError
    except ImportError:
        raise PackError("Install the pack helper's Pillow dependency first.") from None
    if not isinstance(raw_png, bytes) or not raw_png or len(raw_png) >= MAX_SOURCE_BYTES:
        raise PackError("The generated PNG must be smaller than 8 MiB.")
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(io.BytesIO(raw_png), formats=["PNG"]) as source:
                width, height = source.size
                if not (1 <= width <= MAX_SOURCE_DIMENSION and 1 <= height <= MAX_SOURCE_DIMENSION):
                    raise PackError("The generated PNG must be at most 2048 by 2048 pixels.")
                if getattr(source, "n_frames", 1) != 1:
                    raise PackError("Generate a single PNG, not an animated image.")
                source.load()
                return source.convert("RGBA")
    except PackError:
        raise
    except (UnidentifiedImageError, OSError, ValueError, SyntaxError, EOFError,
            OverflowError, Image.DecompressionBombError, Image.DecompressionBombWarning):
        raise PackError("The generated image is not a readable PNG.") from None


def _bounds(image):
    """Reject missing, opaque and clipped artwork before any scaling."""
    with image.getchannel("A") as alpha:
        histogram = alpha.histogram()
        count = image.width * image.height
        if sum(histogram[32:]) < max(50, count // 2000):
            raise PackError("A generated pose is missing or almost invisible.")
        if sum(histogram[:16]) < count // 20:
            raise PackError("The generated artwork has an opaque background; transparency is required.")
        with alpha.point(lambda value: 255 if value >= 16 else 0) as mask:
            bounds = mask.getbbox()
        if bounds is None:
            raise PackError("A generated pose is missing.")
        left, top, right, bottom = bounds
        if left < 2 or top < 2 or right > image.width - 2 or bottom > image.height - 2:
            raise PackError("A generated pose is clipped at a slot edge; regenerate with clear margins.")
        return bounds


def _clean(image) -> None:
    # Remove hidden RGB, not antialiasing or the full-color alpha channel.
    with image.getchannel("A") as alpha:
        with alpha.point(lambda value: 255 if value == 0 else 0) as mask:
            image.paste((0, 0, 0, 0), mask=mask)
    image.info.clear()


def _png(image) -> bytes:
    with io.BytesIO() as output:
        image.save(output, format="PNG")
        return output.getvalue()


def _canonical(raw_png: bytes) -> bytes:
    with _decode(raw_png) as image:
        _bounds(image)
        _clean(image)
        # One bounded metadata-free reference, reused byte-for-byte for all edits.
        reference = _png(image)
    if len(reference) >= MAX_SOURCE_BYTES:
        raise PackError("The canonical reference PNG must be smaller than 8 MiB.")
    return reference


def _slot(index: int, count: int) -> tuple[int, int, int]:
    left = index * STRIP_SIZE[0] // count
    right = (index + 1) * STRIP_SIZE[0] // count
    return left, right, (left + right - CELL_SIZE[0]) // 2


def layout_guide(state: str) -> bytes:
    """Return a local geometric guide only; this is never used as pet artwork."""
    from PIL import Image, ImageDraw

    count = len(ROWS[state])
    with Image.new("RGBA", STRIP_SIZE, (255, 255, 255, 255)) as image:
        draw = ImageDraw.Draw(image)
        for index in range(count):
            _, _, left = _slot(index, count)
            right = left + CELL_SIZE[0]
            draw.rectangle((left + 8, VIEW_TOP + 8, right - 9, VIEW_TOP + CELL_SIZE[1] - 9),
                           outline=(50, 105, 180, 255), width=3)
            draw.line((left + 8, BASELINE, right - 9, BASELINE), fill=(200, 80, 80, 255), width=3)
        return _png(image)


def _prompt(state: str, style: str) -> str:
    count = len(ROWS[state])
    return (
        f"Create a transparent horizontal animation pose strip for state {state!r}. "
        "Image 1 is the canonical character: preserve its identity, colors, face, clothing, "
        "proportions, materials and visual style exactly. Image 2 is ONLY a layout guide, "
        "not artwork to reproduce. Output a 1536x1024 transparent PNG. "
        f"Exactly {count} complete poses, one centered in each equal-width slot, ordered left to right. "
        "Use the same camera and scale in every slot. Keep each pose within the blue box, "
        "about 140 pixels tall at rest and no wider than 160 pixels. The red line at y=800 is the ground. "
        "Do not draw the guides, lines, boxes, shadows, scenery, text, labels or any detached effects. "
        "Feet rest on the baseline except intentional airborne jumping; do not recenter airborne poses. "
        "Make visibly different genuine drawn poses, not copies or translations of one still. "
        "Keep first and last poses loop-compatible. "
        f"Action: {_ACTIONS[state]} Visual style: {style}. "
        f"Frame durations in milliseconds: {', '.join(map(str, ROWS[state]))}."
    )


def _paste_row(atlas, raw_png: bytes, state: str, row: int) -> None:
    from PIL import ImageChops

    width, height = CELL_SIZE
    count = len(ROWS[state])
    first = None
    moving = False
    try:
        with _decode(raw_png) as strip:
            if strip.size != STRIP_SIZE:
                raise PackError("The pose strip must be exactly 1536 by 1024 pixels.")
            for index in range(count):
                left, right, view = _slot(index, count)
                with strip.crop((left, 0, right, strip.height)) as slot:
                    x = view - left
                    box = (x, VIEW_TOP, x + width, VIEW_TOP + height)
                    _bounds(slot)
                    left_edge, top, right_edge, bottom = slot.getbbox()
                    if left_edge < x + 2 or right_edge > x + width - 2 or top < VIEW_TOP + 2 or bottom > box[3] - 2:
                        raise PackError("A generated pose extends outside its guide frame.")
                    with slot.crop(box) as frame:
                        _clean(frame)
                        if first is None:
                            first = frame.copy()
                        elif not moving:
                            with ImageChops.difference(first, frame) as delta:
                                for channel in "RGBA":
                                    with delta.getchannel(channel) as values:
                                        if sum(values.histogram()[12:]) >= 32:
                                            moving = True
                                            break
                        atlas.paste(frame, (index * width, row * height))
        if not moving:
            raise PackError("The pose strip is static; distinct drawn animation poses are required.")
    finally:
        if first is not None:
            first.close()


def _summary(description: str) -> str:
    clean = "".join(c for c in description if not (
        ord(c) < 32 or 127 <= ord(c) <= 159 or 0xD800 <= ord(c) <= 0xDFFF
        or 0x202A <= ord(c) <= 0x202E or 0x2066 <= ord(c) <= 0x2069
    ))
    return clean[:280].strip() or "A custom companion."


def generate_pack(description: str, style: str, *, generate_image=None, edit_image=None) -> dict:
    """At most ten paid calls, no retries; injectable callbacks need no credentials.

    generate_image(description, style) -> PNG bytes.
    edit_image(canonical_png, layout_guide_png, prompt) -> strip PNG bytes.
    Every edit receives the exact same sanitized canonical reference.
    """
    description, style = _description(description), _style(style)
    if generate_image is None or edit_image is None:
        from openai_image import generate_image as online_generate, edit_image as online_edit
        generate_image = generate_image or online_generate
        edit_image = edit_image or online_edit
    try:
        reference = _canonical(generate_image(description, style))
    except PackError as error:
        raise PackError(f"Canonical character: {error}") from None
    from PIL import Image

    digest = hashlib.sha256(reference)
    with Image.new("RGBA", ATLAS_SIZE) as atlas:
        for row, state in enumerate(ROWS):
            try:
                raw = edit_image(reference, layout_guide(state), _prompt(state, style))
                _paste_row(atlas, raw, state, row)
                digest.update(raw)
            except PackError as error:
                raise PackError(f"{state}: {error} Generation stopped; no automatic retry was made.") from None
        return atlas_to_pack(
            atlas, identifier="generated-" + digest.hexdigest()[:24], name="New pet",
            description=_summary(description), author="Generated with OpenAI", style=style,
        )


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
    return _description(request["description"]), _style(request["style"])


def main() -> int:
    try:
        if len(sys.argv) != 1:
            raise PackError("Send the generation request as JSON on stdin; no arguments are supported.")
        description, style = _request()
        manifest = generate_pack(description, style)
        sys.stdout.buffer.write(json.dumps(manifest, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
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
