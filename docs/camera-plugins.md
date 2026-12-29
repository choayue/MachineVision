# Camera Plugins

## Scope

The application supports Aravis GenICam and Hikrobot MVS camera provider
plugins, plus the built-in simulator for development and regression testing.
Camera plugins are process-level C++ plugins, not QML plugins. Once a provider
has created a camera, its library remains loaded until explicit plugin reload
or application exit. Reload first releases cameras and algorithm instances
created by the plugin.

Runtime ownership is split as follows:

```text
QML -> CameraManager (UI facade) -> CameraWorker (I/O thread) -> VendorCameraPlugin
                 |
                 +-> PluginManager -> ICameraProvider
```

- `PluginManager` discovers manifests, loads providers on first use, validates
  the API version, and keeps loaded libraries resident.
- `CameraManager` is the UI-thread facade. It queues work and publishes cached
  state plus completion signals without calling vendor SDK functions itself.
- Each camera has a `CameraWorker` in a dedicated thread. Connect, disconnect,
  capture, parameter reads, and parameter updates run there so a slow SDK call
  cannot block QML or the state-machine script thread. The initial parameter
  and schema snapshot is also read through this worker instead of the GUI thread.
- `AravisCameraPlugin` owns GenICam devices exposed by Aravis and translates
  Aravis buffers into the common camera meta-object contract.
- `HikCameraPlugin` owns Hikrobot devices and translates the MVS SDK result into
  the same contract.

The main application never includes Aravis or Hikrobot SDK headers. Only the
vendor plugins do. The stable provider contract lives in `src/plugin_api/`;
vendor plugins include it through `plugin_api/CameraProvider.h`.

## Aravis SDK

The Aravis plugin is built automatically when `pkg-config` can find
`aravis-0.8`. On macOS:

```bash
brew install aravis
cmake -S . -B build
cmake --build build --target appMachineVision -j4
```

The provider id is `aravis.genicam`. Camera providers are ordered by the
manifest `priority` field, so Aravis is selected by default for new connections
when available (priority 100; Hikrobot MVS uses 50).

Aravis ships a virtual GigE camera, so camera integration can be tested without
hardware:

```bash
arv-fake-gv-camera-0.8 -i 127.0.0.1 -s MV-FAKE-01
```

Run this command in one terminal, then refresh devices on the connection page.
The Aravis smoke test starts the same virtual camera, enumerates it, connects,
and captures two frames:

```bash
ctest --test-dir build -R aravis_camera_smoke --output-on-failure
```

Supported buffer formats are Mono8, Mono16, RGB8, BGR8, RGBA8, BGRA8 and the
four common 8-bit Bayer layouts. When no format is requested, the plugin prefers
RGB8, BGR8, an 8-bit Bayer format, then Mono8/Mono16.

The Aravis schema exposes gain in `0..1000` and `timeoutMs` in `100..60000`.
`applyParameters()` rejects values outside those ranges instead of silently
clamping them.

## Hikrobot SDK

Official download centers:

- Chinese: https://www.hikrobotics.com/cn/machinevision/service/download/?module=0
- English: https://www.hikrobotics.com/en/machinevision/service/download/?module=0

Download the MVS package matching the deployment operating system and CPU
architecture. MVS packages are available for Windows, Linux and macOS. The SDK
must match both the target operating system and the architecture of the Qt
application, for example macOS arm64 with an arm64 Qt build.

## Hikrobot Build

Point CMake at the extracted SDK root:

```bash
cmake -S . -B build -DHIK_MVS_ROOT=/absolute/path/to/MVS
cmake --build build --target appMachineVision -j4
```

If automatic discovery does not find the files, set both paths explicitly:

```bash
cmake -S . -B build \
  -DHIK_MVS_INCLUDE_DIR=/absolute/path/to/MVS/include \
  -DHIK_MVS_LIBRARY=/absolute/path/to/MVS/lib/MvCameraControl
```

The current build should report one of:

```text
Hikrobot MVS SDK enabled: /path/to/MvCameraControl
Hikrobot MVS SDK not found; hikCameraPlugin will build in diagnostic mode
```

On macOS, the installer may place the provider as a framework. CMake searches
`/Library/Frameworks/MvCameraControl.framework` automatically. If the package
uses a different layout, set `HIK_MVS_INCLUDE_DIR` and `HIK_MVS_LIBRARY`
explicitly.

Diagnostic mode is valid. The plugin still builds and loads, but reports that
the SDK is not configured when devices are refreshed or a camera is connected.

## Plugin Layout

Each manifest and plugin must stay in the same directory:

```text
aravis_camera.plugin.json
aravisCameraPlugin.<platform extension>
hik_camera.plugin.json
hikCameraPlugin.<platform extension>
```

Default runtime locations:

- macOS: `appMachineVision.app/Contents/PlugIns/MachineVision`
- Windows/Linux: `<application directory>/plugins`

`MACHINEVISION_PLUGIN_PATH` can add one or more directories. Use the platform
path-list separator when specifying multiple directories.

Camera manifests and algorithm manifests share the same optional
`dependencies` contract for version constraints, optional dependencies,
transitive blocking, installation rollback, and safe unload ordering. See
`docs/algorithm-plugins.md` for the manifest schema and status semantics.

## Installing and Removing Plugins

The **System → Plugin Manager** page installs and removes both camera and
algorithm plugins. Choose a folder containing the manifest, plugin library, and
any sibling dependencies; the whole folder is copied into the user plugin
directory and the plugin runtime is reloaded.

The user plugin directory is resolved in this order:

1. `MACHINEVISION_USER_PLUGIN_PATH`
2. `$MACHINEVISION_BASE_DIR/Plugins`
3. `plugins` under Qt's application data directory

Only plugins inside the user plugin directory are removable from the page.
Bundled plugins deployed beside the application are marked as bundled and stay
read-only. Installing, removing, or reloading plugins unloads all plugin
libraries and releases plugin-created cameras and plugin algorithm instances;
built-in algorithms are unaffected. Saved connection and recipe entries remain
available for the next time the plugin is loaded.

## Camera Configuration

New camera configuration files use:

```json
{
  "type": "camera",
  "pluginId": "aravis.genicam",
  "deviceId": "ARAVIS_DEVICE_ID",
  "config": {
    "timeoutMs": 3000,
    "pixelFormat": "Mono8",
    "exposureTimeUs": 5000,
    "gain": 0,
    "frameRate": 10,
    "width": 1920,
    "height": 1080,
    "offsetX": 0,
    "offsetY": 0,
    "triggerSource": "Line1"
  },
  "autoConnect": true
}
```

An empty `deviceId` selects the first device found by that provider. A device id
from the device list is recommended when more than one camera is connected.
Optional config fields are ignored when absent. Leaving `triggerSource` empty
disables triggers for free-running acquisition. Older `{"type":"camera"}` files
without `pluginId` are not mapped to any implicit provider; select a loaded
camera plugin before using them.

The script API remains unchanged:

```javascript
var frame = capture("camera1")
showResult(frame)
```

`capture()` waits on the camera I/O thread, not the UI thread. Image data remains
an RGBA byte list in the script-facing result.

QML should use the non-blocking manager methods (`connectCamera`,
`disconnectCamera`, `captureCamera`, and `applyCameraParametersAsync`) and react
to `cameraStateChanged`, `cameraCaptureFinished`, and
`cameraOperationFinished` signals.

## Declarative Parameter Schema

Camera pages no longer hard-code exposure, gain, ROI or pixel-format controls.
A provider or device may describe its editable parameters with a declarative
`parameterSchema` map. `CameraManager` resolves it in this order:

1. the camera object's invokable `parameterSchema()` method (source `device`);
2. `metadata().parameterSchema` from the provider manifest (source `provider`);
3. types inferred from the current parameter values (source `inferred`).

Device schema reads happen on the camera I/O thread. Every snapshot from a
camera that implements `parameterSchema()` carries the key, including an empty
map, so a schema can change or disappear at runtime. `CameraManager` compares
the normalized `schemaFingerprint` and advances `schemaRevision` on a real
change; an empty device schema falls back to provider or inferred metadata,
while parameter-only reports do not rewrite an already established device
schema.

```json
{
  "schemaVersion": 1,
  "id": "acme.industrial.camera",
  "revision": 7,
  "title": "Acme Camera",
  "groups": [
    { "id": "exposure", "label": "Exposure", "order": 10,
      "collapsedByDefault": false }
  ],
  "parameters": [
    {
      "key": "exposureTimeUs",
      "type": "number",
      "label": "Exposure",
      "unit": "us",
      "group": "exposure",
      "minimum": 1,
      "maximum": 10000000,
      "step": 1,
      "decimals": 3,
      "required": true
    }
  ]
}
```

Supported parameter types are `number`, `integer`, `boolean`, `string` and
`enum`. Numeric fields accept `minimum`, `maximum`, `step` and `decimals`;
strings accept `minLength`, `maxLength` and `pattern`; enums accept `options`
as plain values or `{ "value": ..., "label": ... }` objects. All parameter
entries may set `label`, `labelKey`, `description`, `unit`, `group`, `order`,
`required`, `advanced`, `nullable`, `readOnly` and `readOnlyReason`. Unknown
types normalize to `unsupported` and stay read-only.

The schema is descriptive metadata, not a closed list of parameters: parameter
maps remain the source of truth. Keys that are not described by the schema,
including nested vendor objects and arrays, are preserved verbatim on apply,
in `cameraInfo().parameters`, and when recipes are saved or migrated. A schema
with a future `schemaVersion` is marked unsupported and rendered read-only;
the current version is `1`. Normalization bounds the document (128 parameters,
64 groups, 256 options, 128-character keys, 16 KiB string maximum) and reports
definition problems in `issues`. `schemaFingerprint` is stable across key/group
ordering and ignores `issues` so recipes can detect real schema changes without
churn from ordering.

Validation runs against the merged candidate (desired baseline plus patch) on
`CameraManager` before anything reaches the device. Out-of-range, off-step,
non-integer, malformed-string and unknown-enum values are rejected with
per-field error codes. A read-only or unsupported field may only be carried
through unchanged from the current baseline; an unknown enum value already
present on the device is likewise preserved. Failed validation never writes
the desired configuration. On success the manager merges only the fields the
device reports back, so a device that returns a subset of parameters cannot
drop unreported patch values or vendor extensions.

Desired intent and runtime observations are stored separately. Creation config
and successful apply keys are explicit desired values; automatic or read-only
changes reported by the device remain runtime state. `cameraInfo().parameters`
resolves runtime values with explicit desired keys overlaid, so device-side
changes stay visible and never become desired implicitly.

`null` is valid only when `nullable` is true. For strings it is distinct from
the empty string, so length and pattern rules still apply to `""`. Nullable
string, boolean and enum fields render an explicit "set null" state; numeric
fields use an empty input for null. An invalid C++ `QVariant` that QML presents
as `undefined` is also treated as null when the key is present.

`captureWithParams` applies per-capture parameters through
`applyCameraParametersForCapture()`, which keeps the trusted script
`run.execute` authorization boundary and does not add a `camera.configure`
requirement. Interactive `applyCameraParameters` and
`applyCameraParametersAsync` still require `camera.configure`. Pending async
applies are tagged with the schema revision and latest request id; a newer
apply, schema change or camera removal marks old results
`{ ok: false, stale: true }` and discards their state.

Camera recipes store `providerId`, `deviceId`, `schemaId`, `schemaVersion` and
`schemaFingerprint` alongside `parameters`. `CameraRecipeManager::compatibility`
classifies them as `exact`, `differentProvider`, `sameProviderDifferentDevice`,
`schemaChanged` or `unknownIdentity`, and `migrateParameters` filters a legacy
preset through the current schema without rewriting the original file. Saving
an updated preset overlays `parameters` key by key and preserves top-level
extensions. Migration preserves keys not declared by the target schema verbatim,
including nested vendor objects and arrays, and filters only declared keys
whose values are incompatible.

## Extending To More Vendors

Create another dynamic library that implements `ICameraProvider`, exposing the
same camera properties and invokable methods. Add a manifest with a unique `id`
and matching `libraryStem`. Declare camera-specific capabilities in
`metadata()` instead of branching on provider ids in QML:

```cpp
return {
    { QStringLiteral("pixelFormats"), QVariantList{
        QVariantMap{{ QStringLiteral("display"), QStringLiteral("Mono8") },
                    { QStringLiteral("value"), QStringLiteral("Mono8") }}
    } },
    { QStringLiteral("parameterSchema"),
      parameterSchemaDefinition() }
};
```

Expose the same declarative schema from the camera object's invokable
`QVariantMap parameterSchema() const` when the available parameters depend on
the connected device.

`display` is rendered in the UI and `value` is sent to the SDK. When a provider
omits `pixelFormats`, `CameraManager::cameraCapabilities()` supplies the common
Mono8 / RGB8 / BGR8 fallback. Optional manifest `priority` is a signed integer
used to order camera providers for default selection; higher values come first.
Do not add vendor SDK headers to the main application target.
