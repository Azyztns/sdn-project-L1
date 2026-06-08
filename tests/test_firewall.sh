#!/bin/bash
# ===================================================
# Test #2: SDN Firewall Test
# Tests ICMP blocking via Ryu SDN controller
# ===================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
EVIDENCE_DIR="$PROJECT_DIR/evidence"
LOGS_DIR="$PROJECT_DIR/logs"
TEST_LOG="$EVIDENCE_DIR/test-firewall.log"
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
echo " SDN Firewall Test - $(date)" | tee -a "$TEST_LOG"
echo "============================================" | tee -a "$TEST_LOG"

PASS_COUNT=0
FAIL_COUNT=0

# --------------------------------------------------
# Phase 1: Verify ICMP works before firewall
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
echo "--- Phase 1: Pre-firewall connectivity check ---" | tee -a "$TEST_LOG"

PRE_PING=$(sudo ip netns exec host1 ping -c 2 -W 2 10.0.0.2 2>&1) || true
echo "$PRE_PING" >> "$TEST_LOG"

if echo "$PRE_PING" | grep -q " 0% packet loss"; then
    pass "Pre-firewall: ping host1 -> host2 works" | tee -a "$TEST_LOG"
    PASS_COUNT=$((PASS_COUNT + 1))
else
    fail "Pre-firewall: ping host1 -> host2 failed (should work before firewall)" | tee -a "$TEST_LOG"
    FAIL_COUNT=$((FAIL_COUNT + 1))
fi

# --------------------------------------------------
# Phase 2: Enable ICMP blocking via REST API
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
info "Phase 2: Enabling ICMP blocking via Ryu REST API..." | tee -a "$TEST_LOG"

REST_RESPONSE=$(curl -s -X POST http://127.0.0.1:8080/sdn/v1/firewall/icmp/enable 2>&1) || true
echo "REST API response: $REST_RESPONSE" >> "$TEST_LOG"

if echo "$REST_RESPONSE" | grep -q "true"; then
    pass "ICMP blocking enabled via REST API" | tee -a "$TEST_LOG"
    PASS_COUNT=$((PASS_COUNT + 1))
else
    fail "Failed to enable ICMP blocking via REST API" | tee -a "$TEST_LOG"
    FAIL_COUNT=$((FAIL_COUNT + 1))
fi

sleep 2

# --------------------------------------------------
# Phase 3: Verify ICMP is blocked
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
echo "--- Phase 3: Post-firewall connectivity check ---" | tee -a "$TEST_LOG"

POST_PING=$(sudo ip netns exec host1 ping -c 2 -W 2 10.0.0.2 2>&1) || true
echo "$POST_PING" >> "$TEST_LOG"

if echo "$POST_PING" | grep -q " 0% packet loss"; then
    fail "Post-firewall: ping host1 -> host2 STILL WORKS (firewall should block it!)" | tee -a "$TEST_LOG"
    FAIL_COUNT=$((FAIL_COUNT + 1))
else
    pass "Post-firewall: ping host1 -> host2 BLOCKED correctly" | tee -a "$TEST_LOG"
    PASS_COUNT=$((PASS_COUNT + 1))
fi

# Test all pairs are blocked
for dst_ip in "10.0.0.2" "10.0.0.3"; do
    POST_PING2=$(sudo ip netns exec host1 ping -c 1 -W 2 "$dst_ip" 2>&1) || true
    if echo "$POST_PING2" | grep -q " 0% packet loss"; then
        fail "Post-firewall: ping host1 -> $dst_ip NOT blocked" | tee -a "$TEST_LOG"
        FAIL_COUNT=$((FAIL_COUNT + 1))
    else
        pass "Post-firewall: ping host1 -> $dst_ip blocked" | tee -a "$TEST_LOG"
        PASS_COUNT=$((PASS_COUNT + 1))
    fi
done

# --------------------------------------------------
# Phase 4: Disable ICMP blocking
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
info "Phase 4: Disabling ICMP blocking..." | tee -a "$TEST_LOG"

REST_RESPONSE2=$(curl -s -X POST http://127.0.0.1:8080/sdn/v1/firewall/icmp/disable 2>&1) || true
echo "REST API response: $REST_RESPONSE2" >> "$TEST_LOG"

if echo "$REST_RESPONSE2" | grep -q "false"; then
    pass "ICMP blocking disabled" | tee -a "$TEST_LOG"
    PASS_COUNT=$((PASS_COUNT + 1))
else
    fail "Failed to disable ICMP blocking" | tee -a "$TEST_LOG"
    FAIL_COUNT=$((FAIL_COUNT + 1))
fi

sleep 2

# --------------------------------------------------
# Phase 5: Verify connectivity restored
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
echo "--- Phase 5: Post-restore connectivity check ---" | tee -a "$TEST_LOG"

RESTORE_PING=$(sudo ip netns exec host1 ping -c 2 -W 2 10.0.0.2 2>&1) || true
echo "$RESTORE_PING" >> "$TEST_LOG"

if echo "$RESTORE_PING" | grep -q " 0% packet loss"; then
    pass "Post-restore: ping host1 -> host2 works again" | tee -a "$TEST_LOG"
    PASS_COUNT=$((PASS_COUNT + 1))
else
    fail "Post-restore: ping still blocked" | tee -a "$TEST_LOG"
    FAIL_COUNT=$((FAIL_COUNT + 1))
fi

# --------------------------------------------------
# Capture evidence
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
info "Capturing flow and firewall evidence..." | tee -a "$TEST_LOG"

# Save flow dump
sudo ovs-ofctl -O OpenFlow13 dump-flows br-int > "$EVIDENCE_DIR/ovs-ofctl-dump-flows-firewall.txt" 2>&1 || true

# Save controller status
curl -s http://127.0.0.1:8080/sdn/v1/status > "$EVIDENCE_DIR/controller-status-firewall.json" 2>&1 || true

# Save OVS config
sudo ovs-vsctl show > "$EVIDENCE_DIR/ovs-vsctl-show-firewall.txt" 2>&1 || true

# --------------------------------------------------
# Summary
# --------------------------------------------------
echo "" | tee -a "$TEST_LOG"
echo "============================================" | tee -a "$TEST_LOG"
echo " SDN Firewall Test Results" | tee -a "$TEST_LOG"
echo "============================================" | tee -a "$TEST_LOG"
echo " Passed: $PASS_COUNT" | tee -a "$TEST_LOG"
echo " Failed: $FAIL_COUNT" | tee -a "$TEST_LOG"
echo " Log:    $TEST_LOG" | tee -a "$TEST_LOG"

exit $FAIL_COUNT
