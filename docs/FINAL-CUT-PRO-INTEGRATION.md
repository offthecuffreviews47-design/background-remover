# NOCTURNE Final Cut Pro integration

## Compatibility target

- Intel x86-64 Macs
- macOS 13.7
- Final Cut Pro 10.8.1
- FxPlug 4 effect distributed as a Motion template

## Product modes

The standalone editor and the Final Cut effect are separate front ends to a shared matting/compositing design:

1. Transparent foreground (alpha output)
2. Still-image background replacement
3. Video background replacement
4. Original background / bypass

## Native plugin architecture

The Final Cut integration must be implemented as a native FxPlug 4 effect, with a Motion template that exposes its inspector parameters. It must not embed the PySide desktop application or launch a helper GUI for ordinary rendering.

The effect's render path should:
- Receive the source frame from Final Cut.
- Run person segmentation/matting using a model/runtime compatible with Intel macOS 13.7.
- Composite an optional still or connected background source behind the foreground.
- Preserve alpha in transparent mode.
- Expose background mode, image selection, scale/fit, position, edge feather, mask refinement, and processing quality in the inspector.
- Cache reusable analysis where FxPlug's render lifecycle permits it, while remaining deterministic under timeline scrubbing and Final Cut's out-of-order frame requests.

## Important build gate

A real FxPlug build requires Apple's FxPlug 4 SDK and a compatible Xcode toolchain. The GitHub Actions build must not report the effect as complete merely because a bundle-shaped directory exists. It must compile the native plugin against the SDK, package the Motion template, validate Intel architecture and deployment target, and run available plugin validation checks.

Until those requirements are met, the FxPlug effect is a planned native target, not an installable plugin. The standalone app remains independently buildable.
