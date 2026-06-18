# IPU7 Camera Setup — Lunar Lake (ThinkPad X9-14)

Getting Intel IPU7 hardware ISP working on Linux with kernel 7.0.x (tested on CachyOS 7.0.11).  
Hardware: ThinkPad X9-14, Lunar Lake, Sony IMX471 sensor.

The end result: `icamerasrc` GStreamer plugin produces hardware-ISP-processed NV12 frames via PSys,  
exposed to Firefox and other apps as a PipeWire camera node with much better quality than the SoftISP that was the only available option for this camera sensor.

Installation steps below

---

## Repositories and what was patched

### [ipu7-drivers](https://github.com/atisDu/ipu7-drivers) — branch `fix/kernel-7.0-cachyos`

Kernel module fixes for Linux 7.0.x and Clang/LLVM kernels (CachyOS).

| File | Change |
|------|--------|
| `dkms.conf` | Detect clang-built kernel and pass `LLVM=1` to make. Required on CachyOS and other distros using clang. |
| `drivers/.../ipu7.h` | Remove `ipu7_dir` debugfs field — absent in the 7.0.x staging driver, causing build failure in `ipu-psys.c`. |
| `drivers/.../psys/ipu-psys.c` | Guard `ipu7_bus_ready_to_probe` check behind `LINUX_VERSION_CODE < 7.0.0` so PSys probes on kernel 7.x. Fix `debugfs_create_dir` to pass `NULL` parent. Fix `ipu7_psys_remove` to not dereference the removed `ipu7_dir`. Improve `get_graph_id` error message. |

### [ipu7-camera-hal](https://github.com/atisDu/ipu7-camera-hal) — branch `fix/imx471-lunar-lake`

HAL fixes to get the PSys pipeline running for IMX471 on Lunar Lake.

| File | Change |
|------|--------|
| `config/linux/ipu7x/sensors/imx471-uf.json` | Set Bayer format to `SRGGB10` (RGGB, HFLIP=0 VFLIP=0). Add missing `stream=0` field and CSI2 pad 1 entry. See **Key insight** below. |
| `src/core/CameraDevice.cpp` | Downgrade privacy shutter configure failure from fatal error to `LOGW`. The shutter may be absent on some Lunar Lake SKUs and should not block camera open. |
| `cmake/FindIA_IMAGING.cmake` | Fix `ia_cca`/`ia_log` library suffix resolution when `IPU_VER` is set without `TARGET_SUFFIX`. |

#### Key insight — IMX471 Bayer format and PSys WA

The IMX471 sensor outputs different Bayer patterns depending on flip state:

| HFLIP | VFLIP | Bayer | mbus format |
|-------|-------|-------|-------------|
| 0 | 0 | RGGB | `SRGGB10_1X10` |
| 1 | 0 | GRBG | `SGRBG10_1X10` |
| 0 | 1 | GBRG | `SGBRG10_1X10` |
| 1 | 1 | BGGR | `SBGGR10_1X10` |

The PSys PG binary internally expects GRBG10, but `PipeManager::isSameStreamConfig()` in  
`src/core/processingUnit/PipeManager.cpp` contains a workaround that accepts  
`(internal=GRBG10, external=RGGB10)` and returns `true` — the PG crops RGGB→GRBG internally.

Using `SRGGB10` with `HFLIP=0 VFLIP=0` activates this WA, avoids the persistent kernel-side  
flip state problem (sensor flip state survives across process runs), and keeps the ISYS  
link validation happy since all pads agree on the same format.

The config must be installed to **both** paths:
```
/etc/camera/ipu7x/sensors/imx471-uf.json      # IPU7 / Lunar Lake
/etc/camera/ipu75xa/sensors/imx471-uf.json     # IPU7P5 / Arrow Lake
```

---

## Additional system configuration

### PSys device permissions

```
# /etc/udev/rules.d/99-ipu7-psys.rules
SUBSYSTEM=="ipu7-psys", MODE="0660", GROUP="video"
```

### Stop WirePlumber from grabbing the camera

WirePlumber holds `/dev/video*` nodes on startup, blocking `icamerasrc`.  
Disable video capture in the WirePlumber profile while keeping audio:

```
# ~/.config/wireplumber/wireplumber.conf.d/51-disable-ipu7-camera.conf
wireplumber.profiles = {
  main = {
    hardware.video-capture = disabled
  }
}
```

### v4l2loopback (optional — only needed for raw V4L2 consumers)

The IPU7 occupies `/dev/video0`–`/dev/video31`. Reserve a number above that:

```
# /etc/modules-load.d/v4l2loopback.conf
v4l2loopback

# /etc/modprobe.d/v4l2loopback.conf
options v4l2loopback video_nr=40 card_label="IPU7 Camera" exclusive_caps=1
```

---

## Camera bridge script

Exposes the hardware ISP output as a PipeWire `Video/Source` node  
(picked up by Firefox via `xdg-desktop-portal`):

```bash
#!/bin/bash
# ~/.local/bin/ipu7-camera
exec env PIPEWIRE_PROPS='media.class=Video/Source media.role=Camera node.name=ipu7-camera node.description="IPU7 Camera"' \
    gst-launch-1.0 icamerasrc \
    ! video/x-raw,format=NV12,width=1920,height=1080 \
    ! videoflip method=rotate-180 \
    ! videoconvert \
    ! video/x-raw,format=YUY2,width=1920,height=1080 \
    ! pipewiresink mode=provide
```

`videoflip method=rotate-180` corrects the physical 180° mount orientation of the IMX471  
in the ThinkPad X9-14 chassis. HFLIP=0/VFLIP=0 is kept at the sensor level to preserve  
the PSys Bayer WA — rotation is done post-ISP in GStreamer.

Run with `ipu7-camera`. Ctrl+C stops the pipeline and turns off the camera LED.

### Optional systemd user service

```ini
# ~/.config/systemd/user/ipu7-camera-bridge.service
[Unit]
Description=IPU7 Camera Bridge
After=graphical-session.target

[Service]
ExecStart=%h/.local/bin/ipu7-camera
Restart=on-failure
RestartSec=2

[Install]
WantedBy=graphical-session.target
```

The service is **not enabled by default** — start on demand:

```bash
systemctl --user start ipu7-camera-bridge   # turn camera on
systemctl --user stop  ipu7-camera-bridge   # turn camera off
```

---

## Installation order

1. Build and install `ipu7-drivers` (patched) via DKMS
2. Build and install `ipu7-camera-hal` (patched)
3. Install `ipu7-camera-bins` (unmodified, from Intel)
4. Install `icamerasrc` (unmodified, from Intel)
5. Install the JSON config to both `/etc/camera/` paths
6. Install udev rule and WirePlumber config
7. Reboot
8. Install `~/.local/bin/ipu7-camera` script, `chmod +x`

## Testing

```bash
# Verify PSys produces a frame (1 buffer, no display)
cameraDebug=127 timeout 5 gst-launch-1.0 icamerasrc \
  ! video/x-raw,format=NV12,width=1920,height=1080 \
  ! fakesink num-buffers=1 2>&1 | grep -E "ERR|not.negot|EOS"

# Start camera bridge and check Firefox sees "IPU7 Camera"
ipu7-camera
```

A successful run shows no `CamHAL[ERR]` lines and the AIQ writes ~41 KB of AIQD statistics,  
confirming real frames were processed through the hardware ISP.

---

## Known limitations

- **Resolution**: Only 1928×1088 (binned 2×2 from ~12MP physical array). The IMX471 kernel  
  driver has one compiled-in mode. 4K would require additional register timing sequences  
  (Sony NDA material) and a PSys graph binary with a 4K path.
- **Image orientation**: Corrected in software via `videoflip`. Sensor-level correction  
  (HFLIP=1/VFLIP=1 → BGGR Bayer) has no PSys WA and breaks the pipeline.
- **On-demand activation**: The bridge script runs continuously while active. True  
  on-demand (LED off until app requests camera) would require a custom PipeWire SPA  
  plugin or libcamera IPU7 support.
