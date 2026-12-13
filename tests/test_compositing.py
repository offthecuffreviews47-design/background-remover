from PIL import Image
import pytest

from background_remover.compositing import composite_foreground, fit_background


def test_transparent_mode_preserves_alpha():
    subject = Image.new("RGBA", (8, 8), (255, 0, 0, 128))
    result = composite_foreground(subject, "transparent")
    assert result.mode == "RGBA"
    assert result.getpixel((0, 0))[3] == 128


def test_image_mode_composites_subject_over_background():
    subject = Image.new("RGBA", (8, 8), (255, 0, 0, 255))
    background = Image.new("RGB", (4, 4), (0, 0, 255))
    result = composite_foreground(subject, "image", background=background)
    assert result.mode == "RGB"
    assert result.getpixel((4, 4)) == (255, 0, 0)


def test_missing_background_is_rejected():
    with pytest.raises(ValueError):
        composite_foreground(Image.new("RGBA", (2, 2)), "video")


def test_contain_preserves_canvas_size():
    result = fit_background(Image.new("RGB", (2, 4)), (8, 8), "contain")
    assert result.size == (8, 8)
