#!/bin/bash
# Verify that the gst-launch pipeline can produce frames at NV12 1920x1080

set -e

echo "🔍 GStreamer Pipeline Verification"
echo "===================================="
echo ""

# Check if gst-launch is available
if ! command -v gst-launch-1.0 &> /dev/null; then
    echo "❌ ERROR: gst-launch-1.0 not found. Install gstreamer1.0-tools."
    exit 1
fi

echo "✓ gst-launch-1.0 found"

# Check for icamerasrc plugin
if ! gst-inspect-1.0 icamerasrc &> /dev/null 2>&1; then
    echo "❌ ERROR: icamerasrc plugin not found. Check ipu7-camera-hal installation."
    exit 1
fi

echo "✓ icamerasrc plugin found"

# Try to link the pipeline (dry-run with fakesink to just check caps)
echo ""
echo "Testing pipeline: icamerasrc ! video/x-raw,format=NV12,width=1920,height=1080 ! fakesink num-buffers=1"
echo ""

TIMEOUT=10
EXIT_CODE=0

# Run the pipeline with timeout
cameraDebug=127 timeout $TIMEOUT gst-launch-1.0 -v icamerasrc \
    ! video/x-raw,format=NV12,width=1920,height=1080 \
    ! fakesink num-buffers=1 || EXIT_CODE=$?

echo ""
if [ $EXIT_CODE -eq 0 ]; then
    echo "✅ SUCCESS: Pipeline produced at least 1 frame (num-buffers=1)"
    exit 0
elif [ $EXIT_CODE -eq 124 ]; then
    echo "⚠️  TIMEOUT: Pipeline ran for $TIMEOUT seconds without completing"
    echo "   This may indicate the pipeline is processing frames but not reaching EOS."
    exit 1
else
    echo "❌ FAILED: Pipeline exited with code $EXIT_CODE"
    echo "   Check error messages above for 'could not link' or 'can't handle caps'."
    exit 1
fi
