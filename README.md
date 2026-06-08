# PROJECT L1 — SDN Infrastructure with OVS, VXLAN, and Ryu
## Copy-paste commands for video demonstration

---

## 1. CLEAN START — Remove everything and start fresh

```bash
# Stop & remove L1 containers
sudo docker rm -f ryu-controller host1 host2 host3 2>/dev/null

# Remove OVS bridge completely
sudo ovs-vsctl --if-exists del-br br-int

# Clean up network namespaces
sudo rm -f /var/run/netns/host1 /var/run/netns/host2 /var/run/netns/host3 2>/dev/null

# Verify clean state
sudo ovs-vsctl show
sudo docker ps -a
```

---

## 2. CREATE OVS BRIDGE + SET CONTROLLER

```bash
# Create OVS bridge with OpenFlow 1.3
sudo ovs-vsctl add-br br-int
sudo ovs-vsctl set bridge br-int protocols=OpenFlow13

# Set the controller target (will connect when Ryu starts)
sudo ovs-vsctl set-controller br-int tcp:127.0.0.1:6653
sudo ovs-vsctl set bridge br-int other-config:disable-in-band=true

# Verify
sudo ovs-vsctl show | grep -E "Bridge|Controller|protocols"
```

---

## 3. START RYU CONTROLLER

```bash
# Start Ryu controller with the SDN firewall app
sudo docker run -d --name ryu-controller --privileged --network host \
    -v ~/projects/L1/controller:/controller \
    --entrypoint ryu-manager \
    unibaktr/ryu /controller/sdn_controller.py \
    --ofp-tcp-listen-port 6653 \
    --wsapi-port 8080

# Wait for controller to initialize
sleep 4

# Verify controller is connected
sudo ovs-vsctl show | grep is_connected
# Expected: is_connected: true

# Check controller logs
sudo docker logs ryu-controller --tail 5
```

---

## 4. CREATE 3 CONTAINERS (host1, host2, host3)

```bash
# Start 3 Alpine containers with network privileges
for host in host1 host2 host3; do
    sudo docker run -d --name $host --privileged \
        --network none --cap-add NET_ADMIN --cap-add NET_RAW \
        alpine tail -f /dev/null
done

# Verify containers are running
sudo docker ps --format 'table {{.Names}}\t{{.Status}}'
```

---

## 5. CONNECT CONTAINERS TO OVS BRIDGE

```bash
# Connect each container to OVS with a veth pair
for host in host1 host2 host3; do
    # Create veth pair
    sudo ip link add "${host}-ovs" type veth peer name "${host}-eth"
    sudo ip link set "${host}-ovs" up
    
    # Attach one end to OVS
    sudo ovs-vsctl add-port br-int "${host}-ovs"
    
    # Move the other end into the container
    PID=$(sudo docker inspect --format '{{.State.Pid}}' "$host")
    sudo mkdir -p /var/run/netns
    sudo ln -sf /proc/$PID/ns/net /var/run/netns/$host
    sudo ip link set "${host}-eth" netns "$host"
    sudo ip netns exec "$host" ip link set "${host}-eth" name eth0
    sudo ip netns exec "$host" ip link set eth0 up
    
    echo "$host connected"
done

# Verify OVS ports
sudo ovs-vsctl show | grep Port
```

---

## 6. ASSIGN IP ADDRESSES

```bash
# Assign IPs to each host
sudo ip netns exec host1 ip addr add 10.0.0.1/24 dev eth0
sudo ip netns exec host2 ip addr add 10.0.0.2/24 dev eth0
sudo ip netns exec host3 ip addr add 10.0.0.3/24 dev eth0

# Verify IPs
for host in host1 host2 host3; do
    echo "$host: $(sudo ip netns exec $host ip -4 addr show eth0 | grep inet)"
done
# Expected:
#   host1: 10.0.0.1/24
#   host2: 10.0.0.2/24
#   host3: 10.0.0.3/24
```

---

## 7. TEST CONNECTIVITY (ALL HOSTS CAN PING EACH OTHER)

```bash
# Clear any old flows so controller makes fresh decisions
sudo ovs-ofctl -O OpenFlow13 del-flows br-int
sudo ovs-ofctl -O OpenFlow13 add-flow br-int "priority=0 actions=CONTROLLER:65535"
sleep 2

# Test 1: host1 -> host2 (should succeed)
echo "=== host1 -> host2 ==="
sudo ip netns exec host1 ping -c 4 10.0.0.2
# Expected: 4 packets transmitted, 4 received, 0% packet loss

# Clear flows for next test
sudo ovs-ofctl -O OpenFlow13 del-flows br-int
sudo ovs-ofctl -O OpenFlow13 add-flow br-int "priority=0 actions=CONTROLLER:65535"
sleep 2

# Test 2: host1 -> host3 (should succeed)
echo "=== host1 -> host3 ==="
sudo ip netns exec host1 ping -c 4 10.0.0.3
# Expected: 4 packets transmitted, 4 received, 0% packet loss

# Clear flows for next test
sudo ovs-ofctl -O OpenFlow13 del-flows br-int
sudo ovs-ofctl -O OpenFlow13 add-flow br-int "priority=0 actions=CONTROLLER:65535"
sleep 2

# Test 3: host2 -> host3 (should succeed)
echo "=== host2 -> host3 ==="
sudo ip netns exec host2 ping -c 4 10.0.0.3
# Expected: 4 packets transmitted, 4 received, 0% packet loss
```

---

## 8. TEST SDN FIREWALL — ICMP BLOCKING

### Step 8a: Verify connectivity works BEFORE firewall

```bash
sudo ovs-ofctl -O OpenFlow13 del-flows br-int
sudo ovs-ofctl -O OpenFlow13 add-flow br-int "priority=0 actions=CONTROLLER:65535"
sleep 2

echo "=== BEFORE firewall — ping should WORK ==="
sudo ip netns exec host1 ping -c 3 10.0.0.2
# Expected: 3 packets transmitted, 3 received, 0% packet loss
```

### Step 8b: ENABLE firewall (block ICMP)

```bash
curl -s -X POST http://127.0.0.1:8080/sdn/v1/firewall/icmp/enable
# Expected: {"block_icmp": true}

# Clear flows so new packets trigger the firewall check
sudo ovs-ofctl -O OpenFlow13 del-flows br-int
sudo ovs-ofctl -O OpenFlow13 add-flow br-int "priority=0 actions=CONTROLLER:65535"
sleep 2

echo "=== AFTER firewall ENABLED — ping should FAIL ==="
sudo ip netns exec host1 ping -c 3 -W 2 10.0.0.2
# Expected: 3 packets transmitted, 0 received, 100% packet loss
```

### Step 8c: DISABLE firewall (restore ICMP)

```bash
curl -s -X POST http://127.0.0.1:8080/sdn/v1/firewall/icmp/disable
# Expected: {"block_icmp": false}

# Clear flows so new packets are allowed
sudo ovs-ofctl -O OpenFlow13 del-flows br-int
sudo ovs-ofctl -O OpenFlow13 add-flow br-int "priority=0 actions=CONTROLLER:65535"
sleep 2

echo "=== AFTER firewall DISABLED — ping should WORK again ==="
sudo ip netns exec host1 ping -c 3 10.0.0.2
# Expected: 3 packets transmitted, 3 received, 0% packet loss
```

---

## 9. CHECK OVS FLOWS

```bash
# See the installed OpenFlow rules
sudo ovs-ofctl -O OpenFlow13 dump-flows br-int
```

---

## PROJECT STRUCTURE

```
~/projects/L1/
├── controller/
│   └── sdn_controller.py      # Ryu SDN app (learning switch + firewall)
├── scripts/
│   └── setup.sh               # Full automated setup
├── tests/
│   ├── test_connectivity.sh   # Automated connectivity test
│   └── test_firewall.sh       # Automated firewall test
├── evidence/                  # Test results and logs
├── docker-compose.yml         # Docker service definitions
└── README.md                  # This file
```

---

## CLEANUP (to switch to L2 project)

```bash
sudo docker rm -f ryu-controller host1 host2 host3
sudo ovs-vsctl --if-exists del-br br-int
sudo rm -f /var/run/netns/host1 /var/run/netns/host2 /var/run/netns/host3
```
