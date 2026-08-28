#!/bin/bash
# Diagnose IPU7 camera setup issues by checking configs and device state

echo "🔧 IPU7 Camera Setup Diagnostics"
echo "================================="
echo ""

# Check kernel version
echo "=== Kernel Version ==="
uname -r
echo ""

# Check device nodes
echo "=== Device Nodes ==="
if [ -c /dev/ipu7_psys ]; then
    echo "✓ /dev/ipu7_psys exists"
    ls -la /dev/ipu7* 2>/dev/null
else
    echo "❌ /dev/ipu7_psys not found (PSys device not registered)"
fi
echo ""

# Check sensor config paths
echo "=== Camera HAL Sensor Configs ==="
for path in /etc/camera/ipu7x/sensors /etc/camera/ipu75xa/sensors; do
    if [ -d "$path" ]; then
        echo "✓ Found: $path"
        if [ -f "$path/imx471-uf.json" ]; then
            echo "  ✓ imx471-uf.json exists"
            # Check for required fields
            if grep -q '"SRGGB10"' "$path/imx471-uf.json"; then
                echo "  ✓ Bayer format SRGGB10 found (correct for HFLIP=0/VFLIP=0 + GRBG10 WA)"
            else
                echo "  ⚠️  WARNING: Bayer format may not be SRGGB10"
            fi
            if grep -q '"stream".*:.*0' "$path/imx471-uf.json"; then
                echo "  ✓ stream field set to 0"
            else
                echo "  ⚠️  WARNING: stream field not found or not set to 0"
            fi
        else
            echo "  ❌ imx471-uf.json NOT found"
        fi
    else
        echo "❌ Missing: $path"
    fi
done
echo ""

# Check kernel modules
echo "=== Kernel Modules ==="
for mod in ipu7_psys ipu7_isys v4l2_core videobuf2_core; do
    if lsmod 2>/dev/null | grep -q "^$mod "; then
        echo "✓ $mod loaded"
    else
        echo "⚠️  $mod not loaded"
    fi
done
echo ""

# Check sysfs structure
echo "=== PSys in Sysfs ==="
if [ -d /sys/bus/pci/devices ]; then
    if ls /sys/bus/pci/devices/*/ipu7* &>/dev/null 2>&1; then
        echo "✓ IPU7 PCI device found in /sys/bus/pci/devices"
    else
        echo "⚠️  No IPU7 PCI device found"
    fi
fi
echo ""

# Check GStreamer plugins
echo "=== GStreamer Plugins ==="
for plugin in icamerasrc videoflip videoconvert pipewiresink fakesink; do
    if gst-inspect-1.0 "$plugin" &>/dev/null 2>&1; then
        echo "✓ $plugin available"
    else
        echo "❌ $plugin NOT available"
    fi
done
echo ""

# Check for PipeWire
echo "=== PipeWire Status ==="
if pidof pipewire &>/dev/null; then
    echo "✓ PipeWire daemon is running"
else
    echo "⚠️  PipeWire daemon not running"
fi
echo ""

# Check WirePlumber config (should disable video capture)
echo "=== WirePlumber Configuration ==="
WB_CONF="$HOME/.config/wireplumber/wireplumber.conf.d/51-disable-ipu7-camera.conf"
if [ -f "$WB_CONF" ]; then
    echo "✓ Found: $WB_CONF"
    if grep -q "hardware.video-capture = disabled" "$WB_CONF"; then
        echo "  ✓ video-capture disabled (correct)"
    else
        echo "  ⚠️  WARNING: video-capture not disabled"
    fi
else
    echo "⚠️  Missing: $WB_CONF"
    echo "   WirePlumber may be holding /dev/video nodes"
fi
echo ""

# Summary
echo "=== Diagnostic Summary ==="
MISSING_COUNT=0

[ -c /dev/ipu7_psys ] || ((MISSING_COUNT++))
[ -d /etc/camera/ipu7x/sensors ] || ((MISSING_COUNT++))
[ -f /etc/camera/ipu7x/sensors/imx471-uf.json ] || ((MISSING_COUNT++))
gst-inspect-1.0 icamerasrc &>/dev/null 2>&1 || ((MISSING_COUNT++))

if [ $MISSING_COUNT -eq 0 ]; then
    echo "✅ All critical components present. Issues likely in:"
    echo "   - Sensor config content (check Bayer format, stream field, CSI2 pad)"
    echo "   - Kernel driver (PSys device registration, readlink logic)"
    echo "   - ipu7-camera-hal code (sensor parsing, caps negotiation)"
else
    echo "❌ Missing $MISSING_COUNT critical components."
    echo "   Review the checks above to identify what needs to be installed/configured."
fi
