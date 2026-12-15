# NOCTURNE FX native FxPlug target

This directory contains the native FxPlug 4 service, Intel build script, and
one-command local installer.

## Build, install, and register on the Intel Mac

The local script uses the installed Command Line Tools compiler and FxPlug SDK.
It does not invoke `xcodebuild`.

After pulling this branch, run this single command from the repository root:

```bash
bash fxplug/NOCTURNEFX/install-intel.sh
```

It builds the x86_64 FxPlug service, packages it, installs it in
`/Applications/NOCTURNE FX.app`, registers it for the logged-in macOS user
with PlugInKit, and verifies the plug-in UUID appears in that user's FxPlug
registration list. The installer prompts for the Mac administrator password.

## First host validation

After the script reports successful registration:

1. Open Motion 5.8.
2. Look in the Filters library for **NOCTURNE FX::Background Remover**.
3. Apply the filter to a clip and verify that it produces a transparent person
   cutout.

Do not create a Final Cut Pro template yet. The immediate release gate is
successful discovery and rendering in Motion. Once that is verified, the
developer workflow will create and package the Final Cut Pro Effect template.

## Current implementation and limitations

- Native FxPlug 4 filter using Vision person segmentation.
- Fast / Balanced / Accurate Vision person-segmentation quality control, with Fast selected by default for Intel Macs.
- Adjustable Edge Feather control for softening the matte boundary.
- Reuses a serialized Vision segmentation request across frames to reduce per-frame setup overhead and avoid concurrent request mutation.
- Transparent alpha cutout output.
- Intel x86_64 target with macOS 13.0 deployment minimum.
- The first pass segments all visible people together; individual click-to-select, add/subtract brush points, temporal subject tracking, hair-specific refinement, and background replacement remain planned.
- Final Cut Pro template packaging and validation are not complete.
- The effect is not considered finished until it is tested in Final Cut Pro
  10.8.1 on Intel macOS 13.7.

## CircleCI installable build

The CircleCI pipeline on `codex/app-bundle-packaging` now runs the Intel
x86_64 FxPlug build and package scripts and publishes these artifacts after a
successful build:

- `NOCTURNE-FX-Intel.pkg` — the installer to run on the Intel Mac.
- `NOCTURNE-FX-Intel-App.zip` — the packaged app bundle for inspection.

The hosted CircleCI macOS executor does not include Apple's licensed FxPlug
SDK. The build therefore requires the SDK 4.3.6 and its matching
`FxPlug.framework` and `PluginManager.framework` to be made available to the
job. Either run the job on a self-hosted Intel Mac runner with the SDK already
installed at the expected paths, or configure the CircleCI project with
`FXPLUG_SDK_ARCHIVE_URL` and `FXPLUG_SDK_ARCHIVE_SHA256` pointing to a
private, access-controlled tar.gz containing this layout:

```
FxPlug.sdk/
Frameworks/
  FxPlug.framework/
  PluginManager.framework/
```

The SDK archive must remain private and must only be shared in a way permitted
by Apple's SDK license. Without the SDK, the packaging job intentionally fails
rather than reporting a misleading green build with no installer.
