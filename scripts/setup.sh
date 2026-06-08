#!/bin/bash
# ===================================================
# Project L1 - SDN Infrastructure Setup Script
# ===================================================
# This script automates the full setup of the SDN lab:
#   1. Starts OVS (if not running)
#   2. Creates OVS bridge br-int
#   3. Connects br-int to Ryu controller
#   4. Launches Docker stack (Ryu + test containers)
#   5. Connects containers to OVS
#   6. Configures VXLAN tunnels
#   7. Verifies the setup
# ===================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
EVIDENCE_DIR="$PROJECT_DIR/evidence"
LOGS_DIR="$PROJECT_DIR/logs"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info()  { echo -e "${BLUE}[INFO]${NC}  $*"; }
log_ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

mkdir -p "$EVIDENCE_DIR" "$LOGS_DIR"

# Start timestamp
echo "============================================"
echo " Project L1 - SDN Setup"
echo " Started: $(date)"
echo "============================================"

# --------------------------------------------------
# Step 1: Verify/Start OVS
# --------------------------------------------------
log_info "Step 1: Checking OVS status..."
if ! sudo ovs-vsctl show &>/dev/null; then
    log_info "Starting OVS..."
    sudo /usr/share/openvswitch/scripts/ovs-ctl start
    sleep 2
fi
log_ok "OVS is running"

# --------------------------------------------------
# Step 2: Create OVS bridge br-int
# --------------------------------------------------
log_info "Step 2: Creating OVS bridge br-int..."
if sudo ovs-vsctl br-exists br-int; then
    log_info "Bridge br-int already exists, removing and recreating..."
    sudo ovs-vsctl del-br br-int
fi
sudo ovs-vsctl add-br br-int
sudo ovs-vsctl set bridge br-int protocols=OpenFlow13
log_ok "Bridge br-int created"

# --------------------------------------------------
# Step 3: Connect OVS to Ryu controller
# --------------------------------------------------
log_info "Step 3: Connecting br-int to Ryu controller..."
sudo ovs-vsctl set-controller br-int tcp:127.0.0.1:6653
sudo ovs-vsctl set bridge br-int other-config:disable-in-band=true
log_ok "Controller connection configured"

# --------------------------------------------------
# Step 4: Start Docker services
# --------------------------------------------------
log_info "Step 4: Starting Docker services..."
cd "$PROJECT_DIR"
sudo docker compose up -d 2>&1 | tee -a "$LOGS_DIR/docker-compose.log"
sleep 5
log_ok "Docker services started"

# --------------------------------------------------
# Step 5: Create OVS ports and connect containers
# --------------------------------------------------
log_info "Step 5: Attaching containers to OVS bridge..."

# Create OVS internal ports for containers
for host in host1 host2 host3; do
    # Create a veth pair for each container
    sudo ip link add "${host}-ovs" type veth peer name "${host}-eth"
    sudo ip link set "${host}-ovs" up
    sudo ip link set "${host}-eth" up

    # Attach one end to OVS
    sudo ovs-vsctl add-port br-int "${host}-ovs"

    # Move the other end into the container's network namespace
    CONTAINER_PID=$(sudo docker inspect --format '{{.State.Pid}}' "$host" 2>/dev/null || echo "")
    if [ -n "$CONTAINER_PID" ] && [ "$CONTAINER_PID" != "0" ]; then
        sudo mkdir -p /var/run/netns
        sudo ln -sf /proc/"$CONTAINER_PID"/ns/net /var/run/netns/"$host"
        sudo ip link set "${host}-eth" netns "$host"
        sudo ip netns exec "$host" ip link set "${host}-eth" name eth0
        sudo ip netns exec "$host" ip link set eth0 up
    fi

    log_info "  Container $host attached to br-int"
done

# --------------------------------------------------
# Step 6: Assign IP addresses
# --------------------------------------------------
log_info "Step 6: Assigning IP addresses..."

# Define IP assignments for the L2 network
sudo ip netns exec host1 ip addr add 10.0.0.1/24 dev eth0
sudo ip netns exec host2 ip addr add 10.0.0.2/24 dev eth0
sudo ip netns exec host3 ip addr add 10.0.0.3/24 dev eth0

log_ok "IP addresses assigned:"
echo "  host1: 10.0.0.1/24"
echo "  host2: 10.0.0.2/24"
echo "  host3: 10.0.0.3/24"

# --------------------------------------------------
# Step 7: Configure VXLAN
# --------------------------------------------------
log_info "Step 7: Configuring VXLAN tunnel..."

# Create VXLAN port on br-int for remote connectivity
# (In single-host lab, VXLAN terminates locally for demonstration)
sudo ovs-vsctl add-port br-int vxlan0 -- set interface vxlan0 type=vxlan \
    options:remote_ip=127.0.0.1 \
    options:key=100 \
    options:dst_port=4789

log_ok "VXLAN tunnel configured (VNI 100)"

# --------------------------------------------------
# Step 8: Verify setup
# --------------------------------------------------
log_info "Step 8: Verifying setup..."

# Save OVS status evidence
sudo ovs-vsctl show > "$EVIDENCE_DIR/ovs-vsctl-show.txt" 2>&1
log_ok "ovs-vsctl show saved"

sudo ovs-ofctl -O OpenFlow13 show br-int > "$EVIDENCE_DIR/ovs-ofctl-show.txt" 2>&1
log_ok "ovs-ofctl show saved"

# Check container connectivity
for host in host1 host2 host3; do
    if sudo ip netns exec "$host" ip addr show eth0 &>/dev/null; then
        log_ok "Container $host: $(sudo ip netns exec "$host" ip -4 addr show eth0 | grep inet)"
    else
        log_error "Container $host not properly configured"
    fi
done

# --------------------------------------------------
# Step 9: Verify controller connection
# --------------------------------------------------
log_info "Step 9: Checking controller connection..."
sleep 3
sudo ovs-vsctl show | grep -A2 "Controller" > "$EVIDENCE_DIR/controller-status.txt" 2>&1 || true
if sudo ovs-vsctl show | grep -q "is_connected: true"; then
    log_ok "Controller is connected"
else
    log_warn "Controller may not be connected yet (checking logs)..."
    sudo docker logs ryu-controller --tail 5 2>&1 | tee -a "$LOGS_DIR/ryu-controller.log" || true
fi

# --------------------------------------------------
# Summary
# --------------------------------------------------
echo ""
echo "============================================"
echo " SDN Setup Complete"
echo "============================================"
echo " Controller:  Ryu on port 6653 (REST API: 8080)"
echo " Switch:      br-int (OpenFlow 1.3)"
echo " VXLAN:       VNI 100, port 4789"
echo " Hosts:"
echo "   host1 - 10.0.0.1/24"
echo "   host2 - 10.0.0.2/24"
echo "   host3 - 10.0.0.3/24"
echo ""
echo " Evidence saved to: $EVIDENCE_DIR"
echo "============================================"
