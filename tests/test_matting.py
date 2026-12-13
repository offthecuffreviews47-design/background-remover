import numpy as np

from background_remover.matting import (
    MODEL_NAME,
    RobustVideoMatting,
    composite_frame,
)
from background_remover.media import VideoProcessor


def test_rvm_model_runs_and_returns_full_resolution_matte():
    model = RobustVideoMatting()
    frame = np.full((320, 320, 3), 127, dtype=np.uint8)
    foreground, alpha = model.process(frame)
    assert foreground.shape == frame.shape
    assert alpha.shape == frame.shape[:2]
    assert foreground.dtype == np.uint8
    assert alpha.dtype == np.uint8
    assert model.session is not None
    assert "CPUExecutionProvider" in model.session.get_providers()


def test_fast_and_balanced_processing_sizes_reduce_ai_workload():
    assert VideoProcessor.processing_size(3840, 2160, "fast") == (1280, 720)
    assert VideoProcessor.processing_size(3840, 2160, "balanced") == (1920, 1080)


def test_detail_processing_keeps_original_dimensions():
    assert VideoProcessor.processing_size(3840, 2160, "detail") == (3840, 2160)


def test_transparent_composite_has_rgba_channels():
    frame = np.zeros((8, 8, 3), dtype=np.uint8)
    foreground = np.full_like(frame, 200)
    alpha = np.full((8, 8), 128, dtype=np.uint8)
    result = composite_frame(frame, foreground, alpha, True)
    assert result.shape == (8, 8, 4)
    assert np.all(result[:, :, 3] == 128)


def test_blurred_composite_uses_alpha():
    frame = np.zeros((8, 8, 3), dtype=np.uint8)
    foreground = np.full_like(frame, 200)
    background = np.full_like(frame, 20)
    alpha = np.full((8, 8), 255, dtype=np.uint8)
    result = composite_frame(
        frame, foreground, alpha, False, blurred_background=background
    )
    assert np.all(result == 200)
