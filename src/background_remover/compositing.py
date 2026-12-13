"""Shared foreground/background compositing primitives for NOCTURNE.

Frames are PIL images; callers own decoding, timing, and model inference.
"""
from __future__ import annotations

from pathlib import Path
from typing import Literal

from PIL import Image

BackgroundMode = Literal["transparent", "image", "video", "original"]


def fit_background(background: Image.Image, size: tuple[int, int],
                   fit: Literal["cover", "contain", "stretch"] = "cover") -> Image.Image:
    """Resize a background to the output frame, preserving aspect ratio by default."""
    width, height = size
    background = background.convert("RGBA")
    if fit == "stretch":
        return background.resize(size, Image.Resampling.LANCZOS)
    ratio = (min if fit == "contain" else max)(width / background.width, height / background.height)
    scaled = background.resize((max(1, round(background.width * ratio)),
                                max(1, round(background.height * ratio))), Image.Resampling.LANCZOS)
    canvas = Image.new("RGBA", size, (0, 0, 0, 0))
    canvas.alpha_composite(scaled, ((width - scaled.width) // 2, (height - scaled.height) // 2))
    return canvas


def composite_foreground(foreground: Image.Image, mode: BackgroundMode, *,
                         original: Image.Image | None = None,
                         background: Image.Image | None = None,
                         fit: Literal["cover", "contain", "stretch"] = "cover") -> Image.Image:
    """Composite an RGBA subject cutout; video callers supply the time-matched frame."""
    subject = foreground.convert("RGBA")
    if mode == "transparent":
        return subject
    if mode == "original":
        if original is None:
            raise ValueError("Original-background mode requires the source frame.")
        base = original.convert("RGBA")
    elif mode in ("image", "video"):
        if background is None:
            raise ValueError(f"{mode.capitalize()} background mode requires a background frame.")
        base = fit_background(background, subject.size, fit)
    else:
        raise ValueError(f"Unsupported background mode: {mode}")
    base.alpha_composite(subject)
    return base.convert("RGB")


def load_still_background(path: str | Path) -> Image.Image:
    """Load a still replacement image as RGBA."""
    with Image.open(path) as image:
        return image.convert("RGBA").copy()
