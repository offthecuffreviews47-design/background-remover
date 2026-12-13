# NOCTURNE Background Remover

A standalone desktop application for local video background removal. The first build target is **Intel Macs running macOS 13.0 or later**.

## Processing speed and quality

The app offers three AI working resolutions:
- **Fast (720p):** processes frames at up to 720p, then scales the foreground and matte back to the source dimensions before export. This reduces the expensive full-resolution matting/refinement work on HD and 4K footage.
- **Balanced (1080p):** caps AI processing at 1080p for a balance of speed and edge detail.
- **Maximum detail:** processes at the source resolution.

The source video is always exported at its original dimensions and frame rate. Lower AI working resolutions can soften fine hair and small edge details. OpenCV's optimized Gaussian blur is used for the blurred-background output.

## Processing engine

- **Robust Video Matting (RVM), MobileNetV3, ONNX FP32** for human video matting.
- Recurrent temporal state is carried from frame to frame to reduce flicker and improve edge consistency during movement.
- Resolution-aware internal downsampling with full-resolution foreground/alpha output at the selected AI working size.
- CPU-only ONNX Runtime configuration tuned for a desktop Intel CPU (up to four inference threads).
- FFmpeg decoding/encoding streams one frame at a time, so memory use does not grow with the total video duration.
- The model is bundled inside the application; no first-launch model download is needed.
- Source video remains local. Audio is retained in the exported file.

## Output modes

- Transparent QuickTime movie using ProRes 4444 with alpha.
- Blurred-original-background MP4.

## Build and verification

All build dependencies and the model are installed/downloaded by GitHub Actions. The workflow runs tests, including a real RVM inference smoke test, builds an Intel .app, checks its architecture and bundled model, smoke-tests startup, and creates a DMG and ZIP artifact.

The build is configured for macOS 13.0 deployment. GitHub's runner can verify architecture, packaging, and automated inference, but only a real Intel Mac running the target macOS can confirm actual performance on that exact machine.

## Model licensing

The bundled Robust Video Matting model is distributed under **GNU GPL-3.0** by its upstream project. Any redistribution of the resulting combined application must comply with the applicable GPL-3.0 requirements, including providing the corresponding source. Upstream project and license: https://github.com/PeterL1n/RobustVideoMatting
