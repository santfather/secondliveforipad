# SecMon — iPad second monitor over Wi‑Fi

iPad client for [External Monitor](https://github.com/santfather/APP-external-monitor) (Mac agent). Receives H.264 video over TCP and displays it full-screen on an old iPad used as a wireless secondary display.

**Tested:** iPad mini 2, iOS 12.5.8 · Mac External Monitor.app on port **9876**

## Architecture

```
Mac (External Monitor.app)
  ScreenCaptureKit → VideoToolbox H.264
       ↓
  TcpFrameServer :9876  (EFRM wire protocol)
       ↓  Wi‑Fi LAN
iPad (SecMon.app)
  VideoReceiver  →  H264Decoder  →  AVSampleBufferDisplayLayer
```

| Component | File | Role |
|-----------|------|------|
| TCP client | `VideoReceiver.swift` | NWConnection, EFRM framing, reconnect |
| Decoder | `H264Decoder.swift` | SPS/PPS config → CMSampleBuffer |
| Display | `ViewController.swift` | HUD, `AVSampleBufferDisplayLayer`, safe Obj‑C enqueue |
| Logging | `AppLog.swift` | os_log + NSLog + `Documents/secmon.log` |
| Mac IP | `NetworkEndpoints.swift` | Injected by `build.sh` from `en0` |

Wire format matches `EFRM` packets from the Mac agent (`frameType`: 0=IDR, 1=P, 2=config).

## Requirements

- macOS with Xcode 16+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- iPad on the same Wi‑Fi subnet as the Mac
- Mac agent: **External Monitor.app** (build from `APP-external-monitor` or run via `build.sh`)
- Deploy tools: `ios-deploy`, `libimobiledevice` (`idevicesyslog`, optional)

## Quick start

1. **Build Mac agent** (separate repo) and start it, or let `build.sh` launch it from DerivedData.

2. **Configure your iPad UDID** in `build.sh` and `scripts/pull-logs.sh` (or export `IPAD_UDID` before running if you patch the scripts).

3. **Build and deploy:**

   ```bash
   cd IOS-app-monitor
   bash build.sh
   ```

   Open SecMon on the iPad when prompted. The script updates `NetworkEndpoints.swift` with your Mac’s Wi‑Fi IP (`ipconfig getifaddr en0`).

4. **Deploy only** (no log tail):

   ```bash
   DEPLOY_ONLY=1 bash build.sh
   ```

5. **Pull logs from iPad:**

   ```bash
   bash scripts/pull-logs.sh
   ```

   Combined log: `logs/secmon.log` (gitignored). On-device log: iPad **Files → SecMon → secmon.log** (`UIFileSharingEnabled`).

## Xcode workflow

```bash
xcodegen generate
open SecMon.xcodeproj
```

Shared scheme: `SecMon.xcodeproj/xcshareddata/xcschemes/SecMon.xcscheme`

Set **Development Team** in `project.yml` (`DEVELOPMENT_TEAM`) or Xcode signing settings.

## Network

| Setting | Default |
|---------|---------|
| Mac video port | `9876` |
| Mac host | Auto from `en0` in `build.sh` |
| iPad Wi‑Fi IP | `192.168.0.171` (used for ping checks in `build.sh`) |

Both devices must be on the same LAN. Mac agent must listen on `:9876` before the iPad connects.

## HUD states

| Badge | Meaning |
|-------|---------|
| OFFLINE | No TCP connection |
| ONLINE | Connected; waiting for decodable frames |
| LIVE | At least one frame enqueued |

FPS counter updates once streaming starts.

## Logging tags (debug)

| Tag | Source |
|-----|--------|
| `[PKT]` | Every EFRM packet received |
| `[CONFIG]` | SPS/PPS parameter sets |
| `[FRAME]` | CMSampleBuffer creation |
| `[ENQUEUE]` | Display layer enqueue |

Mac agent logs: `APP-external-monitor/logs/e2e.log`

## iOS 12 notes

- Minimum deployment target: **iOS 12.0**
- `ENABLE_DEBUG_DYLIB: NO` in `project.yml` (avoids DYLD issues on device)
- `AVSampleBufferDisplayLayer.enqueue` wrapped in Obj‑C `@try/@catch` (`ObjCExceptionHandler.m`) — Swift cannot catch those exceptions
- No `CMTimebase` on display layer (crashes on iOS 12 with newer Xcode)

## Project layout

```
├── project.yml          # XcodeGen spec (source of truth)
├── build.sh             # Build, deploy, Mac agent, logs
├── scripts/pull-logs.sh
├── SecMon/              # App source
└── SecMon.xcodeproj/    # Generated; shared scheme committed
```

## Related

- Mac agent + protocol: `APP-external-monitor` (External Monitor.app, `TcpFrameServer`, EFRM)
- Bundle ID: `com.secmon.app`

## License

Private project — all rights reserved unless otherwise noted.
