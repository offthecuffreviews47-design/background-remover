# NOCTURNE FX native FxPlug target

This directory contains the native FxPlug 4 service and the packaging workflow for
the Final Cut Pro effect.

## Intel build

The build script uses the installed Command Line Tools compiler and local FxPlug
SDK/frameworks. It does not invoke `xcodebuild`.

```bash
bash fxplug/NOCTURNEFX/build-intel.sh
```

## One-time Motion template authoring

Final Cut Pro does not list a bare FxPlug service as a browser effect. Apple
requires the plug-in to be included in a published Motion Final Cut Effect
template. This is a one-time developer packaging step; end users will not need
Motion installed.

1. Launch Motion 5.8.
2. Create a new **Final Cut Effect** project.
3. In Motion's Library, locate **NOCTURNE FX – Background Remover** under Filters
   (the FxPlug service must be registered and discoverable).
4. Apply it to the **Effect Source** placeholder.
5. Save/publish the template with category **NOCTURNE FX** and name **NOCTURNE FX**.
6. Confirm Motion created:
   `~/Movies/Motion Templates/Effects/NOCTURNE FX/NOCTURNE FX/NOCTURNE FX.moef`.

The published folder should also contain Motion's preview assets and any Media
folder created by Motion. Do not hand-create or edit the .moef project file.

## Build the complete installer

After publishing the Motion template:

```bash
bash fxplug/NOCTURNEFX/package-intel.sh
```

The script validates the Intel service and embedded frameworks, requires the
actual Motion-authored `.moef` file, and builds
`build/fxplug-intel/NOCTURNE-FX-Intel.pkg`. The installer places the app in
`/Applications` and the template in the system-wide Final Cut Pro Effects
Templates folder.

If Motion saved the template elsewhere, set `NOCTURNE_MOTION_TEMPLATE` to the
published template folder before running the packaging script.

## Current limitations / validation gates

- The FxPlug service currently performs Vision person segmentation and alpha
  cutout, with Fast / Balanced / Accurate matte quality.
- Background replacement, edge refinement, and the full intended inspector
  controls are not implemented yet.
- The complete package still requires validation in Final Cut Pro 10.8.1 on
  Intel macOS 13.7. A successful package build is not proof of host discovery
  or correct rendering.
