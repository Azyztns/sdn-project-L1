# OpenFlow Protocol Analysis

## 1. Overview

OpenFlow is the foundational protocol in Software-Defined Networking (SDN). It enables remote control of network switches by separating the control plane (where routing decisions are made) from the data plane (where packets are forwarded).

In this lab, we implement OpenFlow 1.3 between:
- **Controller**: Ryu SDN Framework (port 6653)
- **Switch**: Open vSwitch (bridge br-int)

## 2. OpenFlow 1.3 Features Used

### 2.1 Flow Table Architecture

OpenFlow 1.3 supports multiple flow tables (pipeline processing). This lab uses a single table:
- **Table 0 (Default)**: All forwarding rules and the table-miss entry

### 2.2 Match Fields

The following match fields are used to classify packets:

```
+------------------+------------------------------+
| Match Field      | Example Value                |
+------------------+------------------------------+
| in_port          | 1, 2, 3 (OVS port numbers)   |
| eth_src          | MAC of sender                |
| eth_dst          | MAC of recipient             |
| eth_type         | 0x0800 (IPv4), 0x0806 (ARP) |
| ipv4_src         | 10.0.0.1                     |
| ipv4_dst         | 10.0.0.2                     |
| ip_proto         | 1 (ICMP), 6 (TCP), 17 (UDP) |
+------------------+------------------------------+
```

### 2.3 Instructions and Actions

#### Table-Miss Entry (Priority 0)
```
Match: all packets
Action: send to controller (OFPP_CONTROLLER)
Packet handling: PacketIn event triggers controller processing
```

#### Learning Switch Entry (Priority 1)
```
Match: in_port, eth_src, eth_dst
Action: output to learned port
Purpose: Direct forwarding after MAC learning
```

#### Firewall Drop Entry (Priority 100)
```
Match: eth_type=0x0800, ip_proto=1 (ICMP)
Action: drop (empty action list)
Purpose: Block ICMP traffic when firewall is enabled
```

## 3. Packet Flow Walkthrough

### Scenario A: Normal L2 Forwarding (host1 → host2)

```
Step 1: host1 sends ARP for host2's IP
  ↓
Step 2: Packet arrives at br-int, no matching flow entry
  ↓
Step 3: PacketIn sent to Ryu controller
  ↓
Step 4: Ryu learns host1's MAC on port 1
  ↓
Step 5: Ryu floods ARP request out all ports (except ingress)
  ↓
Step 6: host2 responds with ARP reply
  ↓
Step 7: Ryu learns host2's MAC on port 2
  ↓
Step 8: Ryu installs flow entry:
    match(eth_dst=host2_mac) → output:port2
  ↓
Step 9: host1 pings host2
  ↓
Step 10: First packet goes to controller → installed flow
  ↓
Step 11: Subsequent packets are forwarded directly in hardware
```

### Scenario B: SDN Firewall Blocking ICMP

```
Step 1: REST API call: POST /sdn/v1/firewall/icmp/enable
  ↓
Step 2: Ryu sets firewall_rules['block_icmp'] = True
  ↓
Step 3: host1 pings host2 (ICMP Echo Request)
  ↓
Step 4: Packet arrives at br-int
  ↓
Step 5: PacketIn sent to controller
  ↓
Step 6: Ryu parses packet → ICMP detected + firewall active
  ↓
Step 7: Ryu discards the packet (NO PacketOut sent)
  ↓
Step 8: Ryu installs drop flow entry:
    match(eth_type=IP, ip_proto=ICMP) → drop
  ↓
Step 9: Subsequent ICMP packets are dropped at the switch
  ↓
Step 10: host1 sees "100% packet loss" / "Destination Unreachable"
```

## 4. OpenFlow Message Types

### Symmetric Messages
- **HELLO**: Connection setup, version negotiation
- **ECHO_REQUEST/REPLY**: Liveness keepalive (every 5 seconds)
- **ERROR**: Protocol error notifications

### Controller-to-Switch Messages
- **FEATURES_REQUEST/REPLY**: Capability negotiation (switch features)
- **PACKET_OUT**: Send a packet out a specific port
- **FLOW_MOD**: Add/modify/delete flow table entries
- **SET_CONFIG**: Controller configuration on switch
- **BARRIER_REQUEST/REPLY**: Synchronization point

### Asynchronous Messages
- **PACKET_IN**: Packet sent to controller (table-miss or TTL expiry)
- **FLOW_REMOVED**: Flow entry expired or deleted
- **PORT_STATUS**: Port state changes

## 5. OVS Flow Table Analysis

### Command: `ovs-ofctl dump-flows br-int`

```
$ sudo ovs-ofctl -O OpenFlow13 dump-flows br-int

OFPST_FLOW reply (OF1.3) (xid=0x2):
 cookie=0x0, duration=10.000s, table=0, n_packets=0, n_bytes=0,
   priority=0 actions=CONTROLLER:65535
```

### Flow Entry Components

| Field | Description |
|-------|-------------|
| cookie | Controller-issued identifier |
| duration | Time since flow installed |
| table | Flow table ID |
| n_packets | Packets matched |
| n_bytes | Bytes matched |
| priority | Flow priority (higher = more specific) |
| idle_timeout | Remove flow after N seconds idle |
| hard_timeout | Remove flow after N seconds absolute |
| match | Packet matching criteria |
| actions | Instructions to execute |

## 6. Protocol Diagram

```
┌────────────────┐                    ┌────────────────┐
│    OVS Switch   │                    │  Ryu Controller │
│   (br-int)      │                    │  (port 6653)    │
└───────┬────────┘                    └───────┬────────┘
        │                                    │
        │  ──── TCP Connect (port 6653) ────►│
        │  ◄─── OFPT_HELLO (v1.3) ────────── │
        │  ──── OFPT_HELLO (v1.3) ──────────►│
        │  ◄─── OFPT_FEATURES_REQUEST ────── │
        │  ──── OFPT_FEATURES_REPLY ────────►│
        │  ◄─── OFPT_SET_CONFIG ──────────── │
        │  ◄─── OFPT_FLOW_MOD (table-miss) ─ │
        │                                    │
        │  (ARP from host1 arrives)          │
        │  ──── OFPT_PACKET_IN ────────────►│
        │  ◄─── OFPT_PACKET_OUT (flood) ─── │
        │  ◄─── OFPT_FLOW_MOD (learn MAC) ─ │
        │                                    │
        │  (ICMP from host1 to host2)        │
        │  ──── OFPT_PACKET_IN ────────────►│
        │  ◄─── firewall drops ◄─────────── │
        │  ◄─── OFPT_FLOW_MOD (drop ICMP) ─ │
        │                                    │
        │  ◄─── OFPT_ECHO_REQUEST ───────── │
        │  ──── OFPT_ECHO_REPLY ───────────►│
        └────────────────────────────────────┘
```

## 7. Key Observations

1. **Flow installation is reactive**: Flows are installed only when first packet of a conversation matches a table-miss
2. **Controller is not in the data path**: After flow installation, packets bypass the controller entirely
3. **Firewall is stateful per-flow**: Once a drop rule is installed, all matching packets are blocked at the switch
4. **Timeout is critical**: Idle timeout (60s) ensures stale flows are removed automatically
5. **Priority dictates matching order**: Higher priority flows (firewall at 100) are matched before lower priority (learned at 1)
