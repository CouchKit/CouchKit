# ThreeFog3D

A Three.js r187 `WebGLRenderer` running on CouchKit3D's WebGL 2 context. The camera drifts down a pillared hall through volumetric fog. The fog is a 32³ `Data3DTexture`, uploaded with `texStorage3D` and `texSubImage3D` and raymarched in the fragment shader. The HUD in the corner shows the shader precision formats, the active attribute and uniform counts Three read from `getActiveAttrib`/`getActiveUniform`, and the frame rate.

It exists to exercise the shader-query and 3D-texture APIs on real Apple TV hardware.

## Run it

```bash
cp tvos/Config/Local.xcconfig.example tvos/Config/Local.xcconfig   # set your team and bundle id prefix
DEVICE_ID=<apple-tv-udid> ./deploy.sh
```

`deploy.sh` bundles `src/main.js` with esbuild, builds the tvOS app in Release, then installs and launches it. Arguments after the script name are passed to the app:

- `-tf_render_scale 0.6` sets the drawing-buffer scale. The default is 0.6 on Apple TV HD and 0.75 on Apple TV 4K.
- `-tf_capture 1` saves `frame-6s.png` and `frame-12s.png` to the app's `Library/Caches`, next to the `report.json` stats file. `deploy.sh` prints the `devicectl device copy from` command that fetches them.
