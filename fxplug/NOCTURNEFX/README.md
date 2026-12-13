# NOCTURNE FX native FxPlug target

This directory contains the first native FxPlug 4 host adapter for the NOCTURNE
background-removal engine.

## Current implementation

- FxPlug 4 XPC service entry point using `FxPrincipal`.
- `FxTileableEffect` implementation based on Apple's installed FxPlug 4 template.
- Intel x86_64 build targeting macOS 13.0 or later (the product target is macOS 13.7).
- Vision person segmentation from the source IOSurface.
- Core Image alpha compositing to the destination IOSurface.
- Inspector control for matte quality (Fast / Balanced / Accurate).
- Full-frame rendering is requested because independent tiles cannot produce a
  consistent person segmentation matte.


## FxPlug 4 bundle layout

The build script places the XPC service at
`NOCTURNE FX.app/Contents/PlugIns/NOCTURNEFXService.pluginkit`, inside the
wrapper application. This is the two-layer FxPlug 4 layout (wrapper app plus
XPC service); the older `Contents/XPCServices` location is not used.

## Build on the Intel development Mac

The script uses the installed Command Line Tools compiler and the local FxPlug
SDK/frameworks. It does not invoke `xcodebuild` or require the Xcode application.

```bash
cd /path/to/background-remover
bash fxplug/NOCTURNEFX/build-intel.sh
bash fxplug/NOCTURNEFX/package-intel.sh
```

Optional deployment target override:

```bash
MACOSX_DEPLOYMENT_TARGET=13.7 bash fxplug/NOCTURNEFX/build-intel.sh
```

The app is written to `build/fxplug-intel/NOCTURNE FX.app`. The second command creates
`build/fxplug-intel/NOCTURNE-FX-Intel.pkg`, an installer that places the wrapper
app in `/Applications`. The package script checks the Intel executable, embedded
frameworks, and runtime framework paths before building the installer. The FxPlug service is
packaged as `Contents/PlugIns/NOCTURNEFXService.pluginkit`; the FxPlug and
PluginManager frameworks are embedded in that service bundle.

## Important release gates

This is the native XPC service build stage, not yet a finished Final Cut Pro
effect installer. Final Cut Pro requires the FxPlug service to be wrapped by a
Motion-authored Final Cut Effect template. Apple's documented workflow uses
Motion to create and publish that template. The final release still needs:

1. Compile the service on the target Intel Mac against the installed FxPlug SDK.
2. Build and install the Intel component package; launch the wrapper app once to
   register the FxPlug service with PlugInKit.
3. Validate FxPlug discovery and rendering in Motion.
4. Author and package the Final Cut Pro Effect template that references this
   plug-in, with the desired published controls.
5. Install and test in Final Cut Pro 10.8.1 on macOS 13.7.

The GitHub-hosted CI runner does not include Apple's FxPlug SDK. The licensed
SDK is not copied into this repository or uploaded to GitHub. The standalone
application workflow remains separate from this native plugin target.
