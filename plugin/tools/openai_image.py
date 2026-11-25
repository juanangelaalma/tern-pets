"""Bounded, stdlib-only OpenAI image generation for explicitly supplied pet text.

API contract: https://developers.openai.com/api/reference/resources/images/
GPT Image returns base64 directly; response_format is a legacy parameter.
"""

from __future__ import annotations

import base64
import binascii
import http.client
import json
import os

from pack import PackError

_ENDPOINT_HOST = "api.openai.com"
_ENDPOINT_PATH = "/v1/images/generations"
_MODEL = "gpt-image-2.6-flare"
_MAX_IMAGE_BYTES = 8 * 1024 * 1024 - 1
_MAX_BASE64_CHARS = 4 * ((_MAX_IMAGE_BYTES + 2) // 3)
_MAX_RESPONSE_BYTES = _MAX_BASE64_CHARS + 64 * 1024
_TIMEOUT_SECONDS = 120
_INSTRUCTIONS = (
    "Create one full-body desktop companion pet, centered and entirely visible "
    "with generous transparent margins. Use a transparent background, no scenery, "
    "no text, no labels, no watermark, and no border. "
    "Follow the supplied character description and visual style."
)


def generate_image(description: str, style: str) -> bytes:
    """Generate a PNG from explicit text only; never send local files or metadata.

    Requests use one fixed HTTPS origin, without proxy discovery or redirects.
    Errors are fixed user-facing messages, never provider bodies or exceptions.
    """
    if (
        not isinstance(description, str)
        or not isinstance(style, str)
        or not description.strip()
        or not style.strip()
        or len(description) > 32000
        or len(style) > 32000
    ):
        raise PackError("Provide a character description and visual style.")
    prompt = f"{_INSTRUCTIONS}\nCharacter description: {description}\nVisual style: {style}"
    if len(prompt) > 32000:
        raise PackError("The character description and style are too long.")

    key = os.environ.get("OPENAI_API_KEY", "")
    if not key:
        raise PackError("Set OPENAI_API_KEY to generate a pet.")
    if len(key) > 4096 or any(not 33 <= ord(char) <= 126 for char in key):
        raise PackError("OPENAI_API_KEY is not valid.")

    try:
        payload = json.dumps(
            {
                "model": _MODEL,
                "prompt": prompt,
                "background": "transparent",
                "output_format": "png",
                "quality": "medium",
                "size": "1024x1024",
                "n": 1,
            },
            ensure_ascii=True,
        ).encode("ascii")
        # http.client does not follow redirects or consult ambient proxy settings.
        connection = http.client.HTTPSConnection(
            _ENDPOINT_HOST, timeout=_TIMEOUT_SECONDS
        )
        try:
            connection.request(
                "POST",
                _ENDPOINT_PATH,
                body=payload,
                headers={
                    "Authorization": f"Bearer {key}",
                    "Content-Type": "application/json",
                    "Accept": "application/json",
                    "Accept-Encoding": "identity",
                },
            )
            response = connection.getresponse()
            if response.status != 200:
                # Do not read, interpolate, or log error bodies or reason phrases.
                if response.status in (401, 403):
                    raise PackError("OpenAI rejected image generation access. Check your API key and model access.")
                if response.status == 429:
                    raise PackError("OpenAI image generation is rate limited or out of credits.")
                raise PackError("OpenAI image generation failed.")
            raw = response.read(_MAX_RESPONSE_BYTES + 1)
        finally:
            connection.close()
    except PackError:
        raise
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
