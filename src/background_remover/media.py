from __future__ import annotations

import os
import re
import subprocess
import threading
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterator

import imageio_ffmpeg
import numpy as np
from PIL import Image, ImageFilter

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
    """Streaming video pipeline using RVM's recurrent temporal memory."""

    def __init__(self):
        self.matter = RobustVideoMatting()

    def process(self, source: str, destination: str, mode: str,
                progress: Callable[[int], None], stop: threading.Event) -> None:
        info = probe_video(source)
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
                foreground, alpha = self.matter.process(frame)
                if transparent:
                    output = composite_frame(frame, foreground, alpha, True)
                else:
                    original = Image.fromarray(frame, "RGB")
                    radius = max(8, min(info.width, info.height) // 35)
                    blurred = np.asarray(
                        original.filter(ImageFilter.GaussianBlur(radius=radius)),
                        dtype=np.uint8,
                    )
                    output = composite_frame(
                        frame, foreground, alpha, False, blurred_background=blurred
                    )
                process.stdin.write(output.tobytes())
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
