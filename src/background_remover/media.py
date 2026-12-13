from __future__ import annotations

import os
import re
import subprocess
import threading
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterator

import cv2
import imageio_ffmpeg
import numpy as np

from .matting import RobustVideoMatting, composite_frame


@dataclass(frozen=True)
class VideoInfo:
    width: int
    height: int
    fps: float
    duration: float


def ffmpeg_path() -> str:
    return imageio_ffmpeg.get_ffmpeg_exe()


def probe_video(path: str) -> VideoInfo:
    result = subprocess.run(
        [ffmpeg_path(), "-hide_banner", "-i", path],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, check=False,
    )
    details = result.stderr
    stream = next((line for line in details.splitlines() if "Video:" in line), None)
    if not stream:
        raise ValueError("This file does not contain a readable video stream.")
    dimensions = re.search(r"(\d{2,5})x(\d{2,5})", stream)
    rate = re.search(r"(\d+(?:\.\d+)?)\s*fps", stream)
    duration_match = re.search(r"Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)", details)
    if not dimensions:
        raise ValueError("Could not read the video's frame dimensions.")
    duration = 0.0
    if duration_match:
        hours, minutes, seconds = duration_match.groups()
        duration = int(hours) * 3600 + int(minutes) * 60 + float(seconds)
    return VideoInfo(
        int(dimensions.group(1)), int(dimensions.group(2)),
        float(rate.group(1)) if rate else 30.0, duration,
    )


def decoded_frames(path: str, info: VideoInfo, stop: threading.Event) -> Iterator[np.ndarray]:
    command = [
        ffmpeg_path(), "-v", "error", "-i", path, "-map", "0:v:0",
        "-vsync", "0", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1",
    ]
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    frame_bytes = info.width * info.height * 3
    try:
        assert process.stdout is not None
        while not stop.is_set():
            chunk = process.stdout.read(frame_bytes)
            if len(chunk) != frame_bytes:
                break
            yield np.frombuffer(chunk, dtype=np.uint8).reshape(
                info.height, info.width, 3
            ).copy()
        if stop.is_set():
            process.terminate()
    finally:
        if process.poll() is None:
            process.terminate()
        process.wait()


class VideoProcessor:
    """Streaming RVM pipeline with selectable AI working resolution."""

    QUALITY_LIMITS = {"fast": 720, "balanced": 1080, "detail": 0}

    def __init__(self):
        self.matter = RobustVideoMatting()

    @classmethod
    def processing_size(cls, width: int, height: int, quality: str) -> tuple[int, int]:
        limit = cls.QUALITY_LIMITS.get(quality, 720)
        shortest = min(width, height)
        if not limit or shortest <= limit:
            return width, height
        scale = limit / float(shortest)
        # Keep dimensions even for predictable video/model tensor shapes.
        return max(2, int(width * scale) // 2 * 2), max(2, int(height * scale) // 2 * 2)

    def process(self, source: str, destination: str, mode: str,
                progress: Callable[[int], None], stop: threading.Event,
                quality: str = "fast") -> None:
        info = probe_video(source)
        ai_width, ai_height = self.processing_size(info.width, info.height, quality)
        destination_path = Path(destination)
        destination_path.parent.mkdir(parents=True, exist_ok=True)
        silent_video = str(destination_path.with_name(
            destination_path.stem + ".video-only" + destination_path.suffix
        ))
        transparent = mode == "transparent"
        pixel_format = "rgba" if transparent else "rgb24"
        codec_args = (
            ["-c:v", "prores_ks", "-profile:v", "4", "-pix_fmt", "yuva444p10le"]
            if transparent else
            ["-c:v", "libx264", "-preset", "veryfast", "-crf", "18", "-pix_fmt", "yuv420p"]
        )
        encoder = [
            ffmpeg_path(), "-y", "-v", "error", "-f", "rawvideo",
            "-pix_fmt", pixel_format, "-s", f"{info.width}x{info.height}",
            "-r", str(info.fps), "-i", "pipe:0", *codec_args, silent_video,
        ]
        frame_count = max(1, int(info.duration * info.fps)) if info.duration else 0
        process = subprocess.Popen(encoder, stdin=subprocess.PIPE, stderr=subprocess.PIPE)
        count = 0
        try:
            assert process.stdin is not None
            for frame in decoded_frames(source, info, stop):
                if stop.is_set():
                    break
                if (ai_width, ai_height) != (info.width, info.height):
                    ai_frame = cv2.resize(frame, (ai_width, ai_height), interpolation=cv2.INTER_AREA)
                else:
                    ai_frame = frame
                foreground, alpha = self.matter.process(ai_frame)
                if (ai_width, ai_height) != (info.width, info.height):
                    foreground = cv2.resize(
                        foreground, (info.width, info.height), interpolation=cv2.INTER_LINEAR
                    )
                    alpha = cv2.resize(
                        alpha, (info.width, info.height), interpolation=cv2.INTER_LINEAR
                    )
                if transparent:
                    output = composite_frame(frame, foreground, alpha, True)
                else:
                    radius = max(8, min(info.width, info.height) // 35)
                    blurred = cv2.GaussianBlur(frame, (0, 0), sigmaX=radius)
                    output = composite_frame(
                        frame, foreground, alpha, False, blurred_background=blurred
                    )
                process.stdin.write(np.ascontiguousarray(output).tobytes())
                count += 1
                if frame_count:
                    progress(min(99, int(count * 100 / frame_count)))
            process.stdin.close()
            stderr = process.stderr.read() if process.stderr else b""
            code = process.wait()
            if stop.is_set():
                raise InterruptedError("Processing cancelled.")
            if code != 0:
                raise RuntimeError(
                    stderr.decode("utf-8", "replace")[-3000:]
                    or "FFmpeg encoding failed."
                )
            mux = subprocess.run(
                [
                    ffmpeg_path(), "-y", "-v", "error", "-i", silent_video,
                    "-i", source, "-map", "0:v:0", "-map", "1:a?",
                    "-c:v", "copy", "-c:a", "aac", "-b:a", "192k",
                    "-shortest", str(destination_path),
                ],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False,
            )
            if mux.returncode:
                raise RuntimeError(mux.stderr.decode("utf-8", "replace")[-3000:])
            progress(100)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            try:
                os.remove(silent_video)
            except FileNotFoundError:
                pass
