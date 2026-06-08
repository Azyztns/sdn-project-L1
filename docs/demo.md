# Project L1: SDN Infrastructure Lab

## Architecture Overview

```
┌─────────────────────────────────────────────────────┐
│                   Host Machine                       │
│                                                      │
│  ┌─────────────┐     ┌──────────────────────┐       │
│  │  Container   │     │  Container           │       │
│  │  host1       │     │  host2               │       │
│  │  10.0.0.1/24 │     │  10.0.0.2/24         │       │
│  └──────┬──────┘     └──────┬───────────────┘       │
│         │                   │                        │
│         │    ┌──────────────┴──────────────┐         │
│         └────┤  OVS Bridge (br-int)        ├────┐   │
│              │  OpenFlow 1.3               │    │   │
│              └──────────────┬──────────────┘    │   │
│                             │                   │   │
│                    ┌────────┴────────┐          │   │
│                    │  Ryu Controller │  VXLAN   │   │
│                    │  Port 6653      │  VNI 100 │   │
│                    │  REST API: 8080 │          │   │
│                    └─────────────────┘          │   │
│              ┌──────────────────────────┐       │   │
│              │  Container host3         │       │   │
│              │  10.0.0.3/24            │◄──────┘   │
│              └──────────────────────────┘           │
│                                                      │
└─────────────────────────────────────────────────────┘
```

## Components

| Component | Technology | Details |
|-----------|-----------|---------|
| Controller | Ryu SDN Framework | OpenFlow 1.3, port 6653, REST API on 8080 |
| Switch | Open vSwitch (OVS) | Bridge: br-int, kernel datapath |
| Tunnel | VXLAN | VNI 100, UDP port 4789 |
| Hosts | Docker (Alpine) | 3 containers with network namespaces |

## Network Addressing

| Host | IP Address | MAC (auto-learned) | OVS Port |
|------|-----------|-------------------|---------|
| host1 | 10.0.0.1/24 | Learning | host1-ovs |
| host2 | 10.0.0.2/24 | Learning | host2-ovs |
| host3 | 10.0.0.3/24 | Learning | host3-ovs |

## SDN Features

### 1. L2 Learning Switch
The Ryu controller implements MAC learning: when a packet arrives from an unknown source MAC, the controller records the source port. Subsequent packets to that MAC are forwarded directly without involving the controller.

### 2. Topology Discovery
Using LLDP (Link Layer Discovery Protocol), the Ryu controller discovers the network topology automatically. This is built into the Ryu topology module.

### 3. SDN Firewall
The controller exposes a REST API for dynamic firewall rule management:
- `POST /sdn/v1/firewall/icmp/enable` - Block all ICMP traffic
- `POST /sdn/v1/firewall/icmp/disable` - Allow ICMP traffic
- `GET /sdn/v1/status` - Full controller status

### 4. VXLAN Tunneling
VXLAN (Virtual Extensible Networking) provides Layer 2 overlay networking:
- VNI 100 for tenant isolation
- UDP destination port 4789

## Getting Started

### Prerequisites
- Docker and Docker Compose
- Open vSwitch (OVS)
- Python 3.x (for controller)

### Full Setup

```bash
# 1. Make scripts executable
chmod +x scripts/setup.sh tests/*.sh

# 2. Run the setup
cd ~/projects/L1
sudo ./scripts/setup.sh

# 3. Wait for controller to initialize
sleep 10

# 4. Run connectivity tests
sudo ./tests/test_connectivity.sh

# 5. Run firewall tests
sudo ./tests/test_firewall.sh
```
