# IPU7 Camera Bridge — Troubleshooting Guide

This guide helps diagnose and fix issues with the IPU7 camera bridge on Lunar Lake (ThinkPad X9-14) with kernel 7.0.x.

## Quick Diagnostics

Run the built-in diagnostic script to check your system setup:

```bash
./tests/diagnose-setup.sh
```

This checks for:
- Kernel version compatibility
- Device nodes (`/dev/ipu7*`)
- Sensor configuration files
- Required kernel modules
- GStreamer plugins
- PipeWire status
- WirePlumber configuration

## Common Issues & Fixes

### Issue 1: "could not link camerasrc0 to videoflip0"

**Error Message**:
```
could not link camerasrc0 to videoflip0
camerasrc0 can't handle caps video/x-raw, format=(string)NV12, width=(int)1920, height=(int)1080
```

**Cause**: IMX471 sensor configuration has incorrect Bayer format. The configuration file must use SRGGB10 (with HFLIP=0, VFLIP=0) to activate the PSys pipeline workaround.

**Fix**:
1. Verify the configuration file exists and has the correct Bayer format:
   ```bash
   # Should exist at both paths:
   cat /etc/camera/ipu7x/sensors/imx471-uf.json | jq '.formats[0].bayer'
   # Expected output: "SRGGB10"
   ```

2. If the format is incorrect or file is missing, install the patched version:
   ```bash
   # Build from ipu7-camera-hal fix/imx471-lunar-lake branch
   cd /path/to/ipu7-camera-hal
   git checkout fix/imx471-lunar-lake
   # Install the configuration files to both paths
   sudo cp config/linux/ipu7x/sensors/imx471-uf.json /etc/camera/ipu7x/sensors/
   sudo cp config/linux/ipu75xa/sensors/imx471-uf.json /etc/camera/ipu75xa/sensors/
   ```

3. Test the pipeline:
   ```bash
   ./tests/verify-gst-pipeline.sh
   ```

### Issue 2: "No sensors available" (ipu7-camera logs)

**Error Message**:
```
CameraParserInvoker: parseSensors: No sensors available
```

**Causes**:
1. Sensor config file missing or has syntax errors
2. ipu7-camera-hal not rebuilt after config changes
3. Privacy shutter configuration error blocking sensor discovery

**Fix**:

1. Verify config file syntax:
   ```bash
   jq empty /etc/camera/ipu7x/sensors/imx471-uf.json && echo "✓ Config valid" || echo "✗ Config invalid"
   ```

2. Ensure config is installed to both IPU7 variants:
   ```bash
   ls -la /etc/camera/ipu7x/sensors/imx471-uf.json
   ls -la /etc/camera/ipu75xa/sensors/imx471-uf.json
   ```

3. Rebuild ipu7-camera-hal from the `fix/imx471-lunar-lake` branch:
   ```bash
   cd /path/to/ipu7-camera-hal
   git checkout fix/imx471-lunar-lake
   mkdir build && cd build
   cmake .. -DIPU_VER=ipu7x
   make -j$(nproc)
   sudo make install
   ```

4. Test again:
   ```bash
   ./tests/verify-ipu7-camera.sh
   ```

### Issue 3: "readlink sysName failed ret -1" (PSys device not found)

**Error Message**:
```
MediaControl: readlink sysName /sys/dev/char/0:0 failed ret -1
```

**Cause**: PSys kernel driver not loaded or device nodes not created. This happens on kernel 7.x when:
- Version check blocks PSys probe (ipu7_bus_ready_to_probe guard)
- Clang-built kernel not detected in dkms.conf
- Debugfs ipu7_dir field issues

**Fix**:

1. Verify PSys device nodes exist:
   ```bash
   ls -la /dev/ipu7_psys*
   ```

2. If missing, reinstall the kernel module from `fix/kernel-7.0-cachyos` branch:
   ```bash
   cd /path/to/ipu7-drivers
   git checkout fix/kernel-7.0-cachyos
   
   # Build via DKMS
   sudo dkms add .
   sudo dkms build -m ipu7 -v $(git describe --tags)
   sudo dkms install -m ipu7 -v $(git describe --tags)
   ```

3. Verify device nodes appeared:
   ```bash
   ls -la /dev/ipu7_psys*  # Should list one or more devices
   ```

4. Verify module loading and sysfs:
   ```bash
   lsmod | grep ipu7  # Should show ipu7_psys and ipu7_isys
   ls -la /sys/bus/pci/devices/*/ipu7*  # Should show IPU7 device
   ```

### Issue 4: DKMS build fails on CachyOS (or clang-built kernel)

**Error Message**:
```
error: unsupported compiler (clang)
```

**Cause**: dkms.conf doesn't detect clang-built kernels and pass LLVM=1 flag.

**Fix**:

1. Upgrade to the `fix/kernel-7.0-cachyos` branch which includes clang detection:
   ```bash
   cd /path/to/ipu7-drivers
   git checkout fix/kernel-7.0-cachyos
   ```

2. Verify dkms.conf has clang detection:
   ```bash
   grep -i "clang\|llvm" dkms.conf
   # Should show kernel version detection and LLVM=1 flag
   ```

3. Rebuild:
   ```bash
   sudo dkms remove -m ipu7 -v old_version --all
   sudo dkms add .
   sudo dkms build -m ipu7 -v $(git describe --tags)
   sudo dkms install -m ipu7 -v $(git describe --tags)
   ```

### Issue 5: WirePlumber holding /dev/video nodes

**Symptom**: `icamerasrc` fails to open camera because WirePlumber has exclusive access.

**Fix**:

1. Disable video capture in WirePlumber (while keeping audio):
   ```bash
   mkdir -p ~/.config/wireplumber/wireplumber.conf.d
   cat > ~/.config/wireplumber/wireplumber.conf.d/51-disable-ipu7-camera.conf << 'EOF'
   wireplumber.profiles = {
     main = {
       hardware.video-capture = disabled
     }
   }
   EOF
   ```

2. Restart WirePlumber/PipeWire:
   ```bash
   systemctl --user restart wireplumber
   ```

3. Test pipeline again:
   ```bash
   ./tests/verify-gst-pipeline.sh
   ```

### Issue 6: GLib-GObject critical errors

**Error Message**:
```
GLib-GObject-CRITICAL ** g_param_spec_enum
```

**Cause**: Usually related to privacy shutter configuration, can indicate missing device or config issue.

**Fix**:

1. If error appears in ipu7-camera output, upgrade ipu7-camera-hal to `fix/imx471-lunar-lake` which downgrades privacy shutter errors to warnings:
   ```bash
   cd /path/to/ipu7-camera-hal
   git checkout fix/imx471-lunar-lake
   # Rebuild and reinstall
   ```

2. Check for other GObject warnings in full log output:
   ```bash
   cameraDebug=127 ./scripts/ipu7-camera 2>&1 | grep -i "critical"
   ```

## Verification Steps

### Test 1: GStreamer pipeline produces frames

```bash
./tests/verify-gst-pipeline.sh
```

Expected output: `✅ SUCCESS: Pipeline produced at least 1 frame (num-buffers=1)`

### Test 2: ipu7-camera script runs without errors

```bash
./tests/verify-ipu7-camera.sh
```

Expected output: `✅ SUCCESS: ipu7-camera script ran (exit code: 124 for timeout)`

### Test 3: Full reproduction test with logs

```bash
./scripts/test-ipu7-reproduction.sh
```

This creates a dated log directory in `tests/reproduction-logs/run-YYYYMMDD-HHMMSS/` with:
- System state (device nodes, modules, configs)
- dmesg output
- gst-launch pipeline output
- ipu7-camera script output
- Error analysis summary

Review the `06-error-analysis.log` file for findings.

### Test 4: Firefox camera selection

1. Open Firefox
2. Go to `about:preferences#privacy`
3. Scroll to "Permissions" section
4. Click "Settings" next to "Camera"
5. In the permission list, you should see "IPU7 Camera" (or the PipeWire node name)

## Advanced Debugging

### Enable maximum logging

Run any test with maximum debug output:

```bash
# GStreamer debug
GST_DEBUG=3 ./tests/verify-gst-pipeline.sh

# Camera HAL debug
cameraDebug=127 ./tests/verify-ipu7-camera.sh

# Kernel driver debug (requires rebuild with debug symbols)
# Check dmesg after operations:
dmesg | tail -50
```

### Check PipeWire camera node

If pipeline works but Firefox doesn't see the camera, check PipeWire:

```bash
# List PipeWire nodes
pw-dump | grep -A10 -B10 'Video/Source\|camera'

# Or use pw-cli
pw-cli ls | grep -i video

# Check media.class
pw-cli dump-node [node-id]  # Look for "media.class" property
```

### Verify ISYS link negotiation

Check kernel logs for ISYS link validation:

```bash
dmesg | grep -i "isys\|link\|negot"
```

Expected: No "link failed" or "negotiation failed" messages.

## Getting Help

If none of these steps resolve your issue:

1. Run the diagnostic script and full reproduction test:
   ```bash
   ./tests/diagnose-setup.sh > diagnose.log 2>&1
   ./scripts/test-ipu7-reproduction.sh
   ```

2. Check the logs for error patterns:
   ```bash
   grep -i "err\|fail\|critical" tests/reproduction-logs/run-*/0*.log
   ```

3. Review the root cause analysis report in the parent session or project documentation

4. File an issue in the appropriate repo:
   - Sensor config/parsing issues → https://github.com/atisDu/ipu7-camera-hal
   - Kernel module/device issues → https://github.com/atisDu/ipu7-drivers
   - Setup/verification scripts → https://github.com/atisDu/ipu7-camera-setup

## Related Documentation

- **README.md** — Installation steps and configuration overview
- **diagnosis-report.md** — Detailed root cause analysis
- **ipu7-camera-hal** — Sensor configuration and camera HAL code
  - Branch: `fix/imx471-lunar-lake`
- **ipu7-drivers** — Kernel module for PSys device registration
  - Branch: `fix/kernel-7.0-cachyos`
