#!/bin/bash
# ===================================================
# Test #1: Basic Connectivity Test
# Tests L2 forwarding between host1 -> host2 -> host3
# ===================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
EVIDENCE_DIR="$PROJECT_DIR/evidence"
LOGS_DIR="$PROJECT_DIR/logs"
TEST_LOG="$EVIDENCE_DIR/test-connectivity.log"
TIMESTAMP=$(date '+%Y%m%d_%H%M%S')

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

pass() { echo -e "${GREEN}[PASS]${NC} $*"; }
fail() { echo -e "${RED}[FAIL]${NC} $*"; }
info() { echo -e "${BLUE}[INFO]${NC} $*"; }

echo "============================================" | tee "$TEST_LOG"
echo " Connectivity Test - $(date)" | tee -a "$TEST_LOG"
echo "============================================" | tee -a "$TEST_LOG"

PASS_COUNT=0
FAIL_COUNT=0

check_ping() {
    local src=$1
    local dst=$2
    local dst_ip=$3
    local expected=$4  # "success" or "failure"

    echo "" | tee -a "$TEST_LOG"
    info "Testing: $src ($dst_ip) from $src" | tee -a "$TEST_LOG"

    # Run ping with 3 packets, 2 second timeout
    PING_OUTPUT=$(sudo ip netns exec "$src" ping -c 3 -W 2 "$dst_ip" 2>&1) || true
    echo "$PING_OUTPUT" >> "$TEST_LOG"

    if echo "$PING_OUTPUT" | grep -q " 0% packet loss"; then
        if [ "$expected" = "success" ]; then
            pass "Ping $src -> $dst_ip SUCCESSFUL (as expected)" | tee -a "$TEST_LOG"
            PASS_COUNT=$((PASS_COUNT + 1))
            return 0
        else
            fail "Ping $src -> $dst_ip SUCCEEDED (but expected failure!)" | tee -a "$TEST_LOG"
            FAIL_COUNT=$((FAIL_COUNT + 1))
            return 1
        fi
    else
        if [ "$expected" = "failure" ]; then
            pass "Ping $src -> $dst_ip BLOCKED (as expected)" | tee -a "$TEST_LOG"
            PASS_COUNT=$((PASS_COUNT + 1))
            return 0
        else
            fail "Ping $src -> $dst_ip FAILED (but expected success!)" | tee -a "$TEST_LOG"
            FAIL_COUNT=$((FAIL_COUNT + 1))
            return 1
        fi
    fi
}

# --------------------------------------------------
# Test 1a: host1 -> host2 (should succeed)
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
echo "--- Test 1a: Basic L2 forwarding ---" | tee -a "$TEST_LOG"
check_ping "host1" "host2" "10.0.0.2" "success"

# --------------------------------------------------
# Test 1b: host1 -> host3 (should succeed)
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
echo "--- Test 1b: host1 -> host3 ---" | tee -a "$TEST_LOG"
check_ping "host1" "host3" "10.0.0.3" "success"

# --------------------------------------------------
# Test 1c: host2 -> host1 (should succeed)
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
echo "--- Test 1c: host2 -> host1 (reverse) ---" | tee -a "$TEST_LOG"
check_ping "host2" "host1" "10.0.0.1" "success"

# --------------------------------------------------
# Test 1d: host2 -> host3 (should succeed)
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
echo "--- Test 1d: host2 -> host3 ---" | tee -a "$TEST_LOG"
check_ping "host2" "host3" "10.0.0.3" "success"

# --------------------------------------------------
# Summary
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
echo "============================================" | tee -a "$TEST_LOG"
echo " Connectivity Test Results" | tee -a "$TEST_LOG"
echo "============================================" | tee -a "$TEST_LOG"
echo " Passed: $PASS_COUNT" | tee -a "$TEST_LOG"
echo " Failed: $FAIL_COUNT" | tee -a "$TEST_LOG"
echo " Log:    $TEST_LOG" | tee -a "$TEST_LOG"

# Also save flow dump
sudo ovs-ofctl -O OpenFlow13 dump-flows br-int > "$EVIDENCE_DIR/ovs-ofctl-dump-flows-connectivity.txt" 2>&1 || true
info "Flow dump saved" | tee -a "$TEST_LOG"

exit $FAIL_COUNT
