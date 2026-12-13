# NOCTURNE Background Remover

A local desktop video background-removal tool, initially targeting **Intel Macs running macOS 13.7 or later**.

## Current foundation

- PySide6 desktop interface with video selection, output mode, progress, and cancellation.
- FFmpeg-based video decoding and encoding.
- Frame-at-a-time processing: memory use does not scale with total video duration.
- CPU-only ONNX inference through rembg (U²-Net) for the first matting backend.
- Transparent QuickTime export using ProRes 4444, or blurred-background MP4 export.
- Original audio is muxed back into the finished video.
- GitHub Actions test and Intel macOS packaging workflow.

## Quality roadmap

This is the first application foundation, not the final quality engine. U²-Net is a practical first backend, but it is not temporally recurrent. Fast movement, fine hair, motion blur, and difficult edges need further refinement. The next phase is a video-native temporal matting backend (RVM/Robust Video Matting or an equivalent ONNX model), edge refinement, and frame-to-frame stability improvements.

The first launch downloads the selected AI model into the local model cache. The source video is processed locally and is not uploaded to a cloud service.

## Development

Python 3.11 is used to retain compatibility with Intel macOS wheels.

```bash
python3.11 -m venv .venv
source .venv/bin/activate
python -m pip install --upgrade pip
python -m pip install -e .
python -m background_remover.app
```

FFmpeg is supplied by the imageio-ffmpeg Python package.

## Build

The NOCTURNE macOS Intel Build workflow runs on an x86_64 GitHub-hosted macOS runner, runs tests, and packages a .app artifact. A successful build on a newer runner is not by itself proof of compatibility with macOS 13.7; that must be verified with deployment-target checks and testing on the target OS.

## Licensing

The initial matting backend uses rembg and its U²-Net model. Review and comply with the licenses for the application dependencies and model weights before redistribution. The planned RVM backend also requires a separate license review before it is bundled.
