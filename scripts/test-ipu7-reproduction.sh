#!/bin/bash
# IPU7 camera bridge — automated reproduction test
# Captures gst-launch output, ipu7-camera logs, dmesg, and device state
# Saves results to ../tests/reproduction-logs/ for analysis

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
LOG_DIR="$REPO_ROOT/tests/reproduction-logs"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
RUNDIR="$LOG_DIR/run-$TIMESTAMP"

# Create output directory
mkdir -p "$RUNDIR"
echo "📋 IPU7 Camera Reproduction Test"
echo "=================================="
echo "Logs: $RUNDIR"
echo ""

# 1. Capture system state before testing
echo "[1/5] Capturing pre-test system state..."
{
    echo "=== Device nodes ==="
    ls -la /dev/video* 2>/dev/null || echo "(no /dev/video* nodes found)"
    echo ""
    echo "=== Character device nodes (PSys) ==="
    ls -la /dev/ipu7* 2>/dev/null || echo "(no /dev/ipu7* nodes found)"
    echo ""
    echo "=== Sysfs camera devices ==="
    ls -la /sys/dev/char/ 2>/dev/null | grep -E "ipu|camera" || echo "(no ipu/camera in /sys/dev/char)"
    echo ""
    echo "=== Camera HAL config files ==="
    for path in /etc/camera/ipu7x/sensors /etc/camera/ipu75xa/sensors; do
        if [ -d "$path" ]; then
            echo "Found: $path"
            ls -la "$path" 2>/dev/null || echo "(cannot read)"
        else
            echo "Missing: $path"
        fi
    done
    echo ""
    echo "=== lspci (camera device) ==="
    lspci 2>/dev/null | grep -i ipu || echo "(no IPU in lspci output)"
    echo ""
    echo "=== lsmod (kernel modules) ==="
    lsmod 2>/dev/null | grep -iE "ipu|camera|v4l2" || echo "(no ipu/camera/v4l2 modules loaded)"
} | tee "$RUNDIR/01-system-state-before.log"

# 2. Capture current dmesg
echo "[2/5] Capturing dmesg (last 100 lines)..."
dmesg | tail -100 > "$RUNDIR/02-dmesg-before.log" 2>&1 || echo "(dmesg not available)"
echo "  ✓ Saved to 02-dmesg-before.log"

# 3. Test gst-launch with NV12 caps
echo "[3/5] Running gst-launch-1.0 test (5-second timeout)..."
{
    echo "=== GStreamer pipeline test ==="
    echo "Command: cameraDebug=127 timeout 5 gst-launch-1.0 icamerasrc ! video/x-raw,format=NV12,width=1920,height=1080 ! fakesink num-buffers=1"
    echo ""
    echo "=== Output ==="
} > "$RUNDIR/03-gst-launch-test.log"

# Run with cameraDebug enabled, capture both stdout and stderr
if ! cameraDebug=127 timeout 5 gst-launch-1.0 icamerasrc \
    ! video/x-raw,format=NV12,width=1920,height=1080 \
    ! fakesink num-buffers=1 >> "$RUNDIR/03-gst-launch-test.log" 2>&1; then
    EXIT_CODE=$?
    echo "" >> "$RUNDIR/03-gst-launch-test.log"
    echo "=== EXIT CODE: $EXIT_CODE ===" >> "$RUNDIR/03-gst-launch-test.log"
    echo "⚠️  gst-launch test exited with code $EXIT_CODE (expected: 0 for success, 124 for timeout)"
else
    echo "" >> "$RUNDIR/03-gst-launch-test.log"
    echo "=== EXIT CODE: 0 (SUCCESS) ===" >> "$RUNDIR/03-gst-launch-test.log"
fi

# 4. Run ipu7-camera bridge script with timeout
echo "[4/5] Running ipu7-camera bridge script (10-second timeout)..."
{
    echo "=== ipu7-camera bridge script test ==="
    echo "Script path: $REPO_ROOT/scripts/ipu7-camera"
    echo "Timeout: 10 seconds"
    echo ""
    echo "=== Output ==="
} > "$RUNDIR/04-ipu7-camera-test.log"

# Check if script exists
if [ ! -f "$REPO_ROOT/scripts/ipu7-camera" ]; then
    echo "⚠️  Script not found: $REPO_ROOT/scripts/ipu7-camera" | tee -a "$RUNDIR/04-ipu7-camera-test.log"
else
    # Run with timeout, capture output
    if ! timeout 10 bash "$REPO_ROOT/scripts/ipu7-camera" >> "$RUNDIR/04-ipu7-camera-test.log" 2>&1; then
        EXIT_CODE=$?
        echo "" >> "$RUNDIR/04-ipu7-camera-test.log"
        echo "=== EXIT CODE: $EXIT_CODE ===" >> "$RUNDIR/04-ipu7-camera-test.log"
        echo "⚠️  ipu7-camera script exited with code $EXIT_CODE (expected: 124 for timeout, 143 for signal)"
    fi
fi

# 5. Capture final dmesg and system state
echo "[5/5] Capturing post-test system state..."
{
    echo "=== dmesg (last 50 lines after tests) ==="
    dmesg | tail -50
} | tee "$RUNDIR/05-dmesg-after.log"

# Analysis summary
echo ""
echo "=== ANALYSIS SUMMARY ==="
echo ""

# Check for specific error patterns
echo "📊 Error Pattern Detection:"
{
    echo ""
    echo "1. Caps negotiation errors:"
    if grep -i "could not link\|can't handle caps\|not.negotiated" "$RUNDIR/03-gst-launch-test.log" 2>/dev/null; then
        echo "  ❌ FOUND caps negotiation errors"
    else
        echo "  ✅ No caps negotiation errors detected"
    fi
    
    echo ""
    echo "2. Readlink/sysfs errors:"
    if grep -i "readlink" "$RUNDIR"/*.log 2>/dev/null; then
        echo "  ❌ FOUND readlink errors"
    else
        echo "  ✅ No readlink errors detected"
    fi
    
    echo ""
    echo "3. Sensor discovery errors:"
    if grep -i "No sensors available\|CameraParserInvoker" "$RUNDIR"/*.log 2>/dev/null; then
        echo "  ❌ FOUND sensor discovery errors"
    else
        echo "  ✅ No sensor discovery errors detected"
    fi
    
    echo ""
    echo "4. Critical GLib errors:"
    if grep -i "CRITICAL" "$RUNDIR"/*.log 2>/dev/null; then
        echo "  ❌ FOUND GLib-GObject critical errors"
    else
        echo "  ✅ No GLib critical errors detected"
    fi
    
    echo ""
    echo "5. Camera HAL errors:"
    if grep -i "CamHAL\[ERR\]" "$RUNDIR"/*.log 2>/dev/null; then
        echo "  ❌ FOUND Camera HAL errors"
    else
        echo "  ✅ No Camera HAL errors detected"
    fi
    
    echo ""
    echo "6. EOS/successful frame:"
    if grep -i "EOS\|num-buffers" "$RUNDIR/03-gst-launch-test.log" 2>/dev/null; then
        echo "  ✅ Pipeline completed successfully (EOS found)"
    else
        echo "  ⚠️  No EOS message (pipeline may not have completed)"
    fi
} | tee "$RUNDIR/06-error-analysis.log"

echo ""
echo "=================================="
echo "✅ Test complete!"
echo "📁 All logs saved to: $RUNDIR"
echo ""
echo "Next steps:"
echo "1. Review the logs: ls -la $RUNDIR"
echo "2. Check for errors: grep -i 'ERR\|fail\|readlink' $RUNDIR/*.log"
echo "3. Full analysis: cat $RUNDIR/06-error-analysis.log"
