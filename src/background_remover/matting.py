from __future__ import annotations

import os
from pathlib import Path

import numpy as np
import onnxruntime as ort
from PIL import Image


MODEL_NAME = "rvm_mobilenetv3_fp32.onnx"
MODEL_URL = (
    "https://github.com/PeterL1n/RobustVideoMatting/releases/download/"
    "v1.0.0/rvm_mobilenetv3_fp32.onnx"
)


def bundled_path(relative: str) -> Path:
    import sys
    root = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[2]))
    return root / relative


class RobustVideoMatting:
    """Sequential RVM inference; recurrent state is retained between frames."""

    def __init__(self, model_path: str | Path | None = None, threads: int | None = None):
        path = Path(model_path) if model_path else bundled_path(f"models/{MODEL_NAME}")
        if not path.is_file():
            raise FileNotFoundError(
                f"The bundled RVM model is missing: {path}. "
                "This application package is incomplete."
            )
        options = ort.SessionOptions()
        options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
        options.intra_op_num_threads = threads or max(1, min(4, os.cpu_count() or 1))
        options.inter_op_num_threads = 1
        self.session = ort.InferenceSession(
            str(path), sess_options=options, providers=["CPUExecutionProvider"]
        )
        self.recurrent = [
            np.zeros((1, 1, 1, 1), dtype=np.float32) for _ in range(4)
        ]
        self.ratio = np.asarray([self._ratio_for_resolution(1920, 1080)], dtype=np.float32)

    @staticmethod
    def _ratio_for_resolution(width: int, height: int) -> float:
        # Keep the internal low-resolution pass near 256–512 px while retaining
        # RVM's full-resolution refinement. These are conservative desktop-CPU defaults.
        short = min(width, height)
        if short <= 512:
            return 1.0
        return min(1.0, max(0.125, 384.0 / short))

    def reset(self) -> None:
        self.recurrent = [
            np.zeros((1, 1, 1, 1), dtype=np.float32) for _ in range(4)
        ]

    def process(self, frame: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
        height, width = frame.shape[:2]
        source = frame.astype(np.float32) / 255.0
        source = np.transpose(source, (2, 0, 1))[None, ...]
        ratio = np.asarray([self._ratio_for_resolution(width, height)], dtype=np.float32)
        outputs = self.session.run(
            ["fgr", "pha", "r1o", "r2o", "r3o", "r4o"],
            {
                "src": source,
                "r1i": self.recurrent[0],
                "r2i": self.recurrent[1],
                "r3i": self.recurrent[2],
                "r4i": self.recurrent[3],
                "downsample_ratio": ratio,
            },
        )
        foreground, alpha, *self.recurrent = outputs
        foreground = np.clip(foreground[0].transpose(1, 2, 0) * 255.0, 0, 255).astype(np.uint8)
        alpha = np.clip(alpha[0, 0] * 255.0, 0, 255).astype(np.uint8)
        return foreground, alpha


def composite_frame(
    original: np.ndarray,
    foreground: np.ndarray,
    alpha: np.ndarray,
    transparent: bool,
    blurred_background: np.ndarray | None = None,
) -> np.ndarray:
    if transparent:
        return np.dstack((foreground, alpha)).astype(np.uint8)
    if blurred_background is None:
        raise ValueError("A background frame is required for opaque compositing.")
    matte = alpha.astype(np.float32)[..., None] / 255.0
    result = foreground.astype(np.float32) * matte + blurred_background.astype(np.float32) * (1.0 - matte)
    return np.clip(result, 0, 255).astype(np.uint8)
