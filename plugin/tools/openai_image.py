"""Fixed-origin, bounded OpenAI image generation and reference-grounded edits.

API: https://developers.openai.com/api/reference/resources/images/methods/edit
Model: https://developers.openai.com/api/docs/models/gpt-image-2.6-flare
Only explicit pet text, the canonical PNG and local layout guide are transmitted.
"""

from __future__ import annotations

import base64
import binascii
import http.client
import json
import os
import time

from pack import PackError

_ENDPOINT_HOST = "api.openai.com"
_ENDPOINT_PATH = "/v1/images/generations"
_EDIT_PATH = "/v1/images/edits"
_MODEL = "gpt-image-2.6-flare"
_MAX_IMAGE_BYTES = 8 * 1024 * 1024 - 1
_MAX_BASE64_CHARS = 4 * ((_MAX_IMAGE_BYTES + 2) // 3)
_MAX_RESPONSE_BYTES = _MAX_BASE64_CHARS + 64 * 1024
_MAX_REQUEST_BYTES = 24 * 1024 * 1024
_TIMEOUT_SECONDS = 120
_INSTRUCTIONS = (
    "Create one full-body desktop companion pet, centered and entirely visible "
    "with generous transparent margins. Use a transparent background, no scenery, "
    "no text, no labels, no watermark, and no border. "
    "Follow the supplied character description and visual style."
)


def generate_image(description: str, style: str) -> bytes:
    """Generate the canonical PNG from explicit text only."""
    if (
        not isinstance(description, str) or not isinstance(style, str)
        or not description.strip() or not style.strip()
        or len(description) > 32000 or len(style) > 32000
    ):
        raise PackError("Provide a character description and visual style.")
    prompt = f"{_INSTRUCTIONS}\nCharacter description: {description}\nVisual style: {style}"
    if len(prompt) > 32000:
        raise PackError("The character description and style are too long.")
    return _request(_ENDPOINT_PATH, prompt, size="1024x1024")


def edit_image(reference_png: bytes, guide_png: bytes, prompt: str) -> bytes:
    """Edit explicitly supplied PNGs; no file discovery, URL fetching or retries.

    The caller validates the canonical PNG once and reuses its exact bytes.
    """
    if not isinstance(prompt, str) or not prompt.strip() or len(prompt) > 32000:
        raise PackError("Provide a pose-strip prompt of at most 32000 characters.")
    images = []
    for image in (reference_png, guide_png):
        if (not isinstance(image, bytes) or not image or len(image) > _MAX_IMAGE_BYTES
                or not image.startswith(b"\x89PNG\r\n\x1a\n")):
            raise PackError("Provide bounded PNG reference and layout guide images.")
        images.append({"image_url": "data:image/png;base64," +
                       base64.b64encode(image).decode("ascii")})
    return _request(_EDIT_PATH, prompt, size="1536x1024", images=images)


def _request(path: str, prompt: str, *, size: str, images=None) -> bytes:
    key = os.environ.get("OPENAI_API_KEY", "")
    if not key:
        raise PackError("Set OPENAI_API_KEY to generate a pet.")
    if len(key) > 4096 or any(not 33 <= ord(char) <= 126 for char in key):
        raise PackError("OPENAI_API_KEY is not valid.")
    document = {
        "model": _MODEL, "prompt": prompt, "background": "transparent",
        "output_format": "png", "quality": "medium", "size": size, "n": 1,
    }
    if images is not None:
        document["images"] = images
    payload = json.dumps(document, ensure_ascii=True).encode("ascii")
    if len(payload) > _MAX_REQUEST_BYTES:
        raise PackError("The image request is too large.")
    deadline = time.monotonic() + _TIMEOUT_SECONDS

    def remaining():
        budget = deadline - time.monotonic()
        if budget <= 0:
            raise TimeoutError
        return budget

    try:
        # http.client neither follows redirects nor discovers ambient proxies.
        connection = http.client.HTTPSConnection(_ENDPOINT_HOST, timeout=remaining())
        try:
            connection.request(
                "POST", path, body=payload,
                headers={
                    "Authorization": f"Bearer {key}",
                    "Content-Type": "application/json",
                    "Accept": "application/json",
                    "Accept-Encoding": "identity",
                },
            )
            if connection.sock is not None:
                connection.sock.settimeout(remaining())
            response = connection.getresponse()
            if response.status != 200:
                # Never read, interpolate or log provider error bodies.
                if response.status in (401, 403):
                    raise PackError("OpenAI rejected image generation access. Check your API key and model access.")
                if response.status == 429:
                    raise PackError("OpenAI image generation is rate limited or out of credits.")
                raise PackError("OpenAI image generation failed.")
            raw = bytearray()
            while len(raw) <= _MAX_RESPONSE_BYTES:
                if connection.sock is not None:
                    connection.sock.settimeout(remaining())
                else:
                    remaining()
                chunk = response.read1(min(64 * 1024, _MAX_RESPONSE_BYTES + 1 - len(raw)))
                if not chunk:
                    break
                raw.extend(chunk)
        finally:
            connection.close()
    except PackError:
        raise
    except TimeoutError:
        raise PackError("OpenAI image generation exceeded two minutes for this request. "
                        "A complete pet can take several minutes, up to twenty minutes.") from None
    except (OSError, http.client.HTTPException, ValueError):
        raise PackError("Unable to reach OpenAI image generation.") from None

    if len(raw) > _MAX_RESPONSE_BYTES:
        raise PackError("OpenAI returned an image response that is too large.")
    try:
        document = json.loads(raw)
        data = document.get("data") if isinstance(document, dict) else None
        if not isinstance(data, list) or len(data) != 1 or not isinstance(data[0], dict):
            raise PackError("OpenAI did not return one generated image.")
        encoded = data[0].get("b64_json")
        if not isinstance(encoded, str) or not 1 <= len(encoded) <= _MAX_BASE64_CHARS:
            raise PackError("OpenAI returned a missing or oversized image.")
        image = base64.b64decode(encoded, validate=True)
    except PackError:
        raise
    except (ValueError, binascii.Error, UnicodeError, RecursionError):
        raise PackError("OpenAI returned an unreadable image response.") from None
    if not image or len(image) > _MAX_IMAGE_BYTES:
        raise PackError("OpenAI returned a missing or oversized image.")
    if not image.startswith(b"\x89PNG\r\n\x1a\n"):
        raise PackError("OpenAI did not return a PNG image.")
    return image
