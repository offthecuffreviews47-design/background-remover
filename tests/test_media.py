from background_remover.media import VideoInfo


def test_video_info_values():
    info = VideoInfo(width=1920, height=1080, fps=29.97, duration=120.0)
    assert info.width * info.height == 2_073_600
    assert info.fps == 29.97
    assert info.duration == 120.0
