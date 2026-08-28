#!/bin/bash
# Verify that ipu7-camera script works and reports sensors available

set -e

echo "🔍 IPU7 Camera Bridge Verification"
echo "===================================="
echo ""

SCRIPT_PATH="$(dirname "$(dirname "${BASH_SOURCE[0]}")")/scripts/ipu7-camera"

if [ ! -f "$SCRIPT_PATH" ]; then
    echo "❌ ERROR: ipu7-camera script not found at: $SCRIPT_PATH"
    exit 1
fi

echo "✓ Found ipu7-camera script"

# Check for required tools
for tool in gst-launch-1.0 pipewiresink; do
    if gst-inspect-1.0 "$tool" &> /dev/null 2>&1 || command -v "$tool" &> /dev/null 2>&1; then
        echo "✓ $tool available"
    else
        echo "⚠️  WARNING: $tool not found"
    fi
done

echo ""
echo "Testing ipu7-camera bridge script (10-second timeout)..."
echo ""

TIMEOUT=10
EXIT_CODE=0
TEMP_LOG=$(mktemp)

# Run the bridge script with timeout, capture output
timeout $TIMEOUT bash "$SCRIPT_PATH" > "$TEMP_LOG" 2>&1 || EXIT_CODE=$?

# Check output for error patterns
echo "=== Output sample (first 30 lines) ==="
head -30 "$TEMP_LOG"
echo ""

# Analyze output
if grep -qi "No sensors available" "$TEMP_LOG"; then
    echo "❌ ERROR: 'No sensors available' found in output"
    echo "   This indicates the camera sensor configuration is missing or invalid."
    rm "$TEMP_LOG"
    exit 1
fi

if grep -qi "CamHAL\[ERR\]" "$TEMP_LOG"; then
    echo "⚠️  WARNING: Camera HAL error found in output"
    echo "   Review the logs above for details."
fi

if grep -qi "readlink\|failed.*-1" "$TEMP_LOG"; then
    echo "⚠️  WARNING: Potential device readlink error detected"
fi

# Check if script ran (may timeout or exit with 143 when killed by Ctrl+C)
if [ $EXIT_CODE -eq 0 ] || [ $EXIT_CODE -eq 124 ] || [ $EXIT_CODE -eq 143 ] || [ $EXIT_CODE -eq 15 ]; then
    echo ""
    echo "✅ SUCCESS: ipu7-camera script ran (exit code: $EXIT_CODE)"
    echo "   Pipeline started successfully. Check the logs above for sensor status."
    rm "$TEMP_LOG"
    exit 0
else
    echo ""
    echo "❌ FAILED: ipu7-camera script exited with code $EXIT_CODE"
    rm "$TEMP_LOG"
    exit 1
fi
