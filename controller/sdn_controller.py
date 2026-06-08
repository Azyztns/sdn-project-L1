"""
Project L1 - SDN Controller Application
========================================
A Ryu SDN controller with:
- L2 learning switch (MAC learning)
- Topology discovery (LLDP-based)
- REST API for flow management
- SDN firewall capability (ICMP blocking)
- VXLAN tunneling support

OpenFlow protocol: OF1.3
Controller port: 6653
"""

from ryu.base import app_manager
from ryu.controller import ofp_event
from ryu.controller.handler import CONFIG_DISPATCHER, MAIN_DISPATCHER, set_ev_cls
from ryu.ofproto import ofproto_v1_3
from ryu.lib.packet import packet, ethernet, ether_types, ipv4, icmp
from ryu.topology import event, switches
from ryu.topology.api import get_switch, get_link
from ryu.app.wsgi import ControllerBase, WSGIApplication, route
from webob import Response

import json
import logging
import time

logger = logging.getLogger(__name__)

REQ_BASE = '/sdn/v1'


class SDNFirewallController(app_manager.RyuApp):
    """
    SDN Controller with integrated firewall capabilities.
    """

    OFP_VERSIONS = [ofproto_v1_3.OFP_VERSION]

    _CONTEXTS = {
        'wsgi': WSGIApplication,
    }

    def __init__(self, *args, **kwargs):
        super(SDNFirewallController, self).__init__(*args, **kwargs)
        self.mac_to_port = {}  # dpid -> {mac: port}
        self.firewall_rules = {
            'block_icmp': False,
            'blocked_ips': [],
        }
        self.switches_info = {}

        wsgi = kwargs['wsgi']
        wsgi.register(ControllerAPI, {'sdn_app': self})

        logger.info("SDN Firewall Controller initialized")

    @set_ev_cls(ofp_event.EventOFPSwitchFeatures, CONFIG_DISPATCHER)
    def switch_features_handler(self, ev):
        """Handle initial switch connection."""
        datapath = ev.msg.datapath
        ofproto = datapath.ofproto
        parser = datapath.ofproto_parser

        self.logger.info("Switch connected: %s", datapath.id)

        # Install table-miss flow entry
        match = parser.OFPMatch()
        actions = [parser.OFPActionOutput(ofproto.OFPP_CONTROLLER,
                                          ofproto.OFPCML_NO_BUFFER)]
        self._add_flow(datapath, 0, match, actions)

        self.switches_info[datapath.id] = {
            'connected_at': time.time(),
            'dpid': datapath.id,
            'n_buffers': ev.msg.n_buffers,
            'n_tables': ev.msg.n_tables,
        }

    def _add_flow(self, datapath, priority, match, actions,
                  idle_timeout=0, hard_timeout=0):
        """Install a flow entry on a switch."""
        ofproto = datapath.ofproto
        parser = datapath.ofproto_parser
        inst = [parser.OFPInstructionActions(
            ofproto.OFPIT_APPLY_ACTIONS, actions)]
        mod = parser.OFPFlowMod(
            datapath=datapath,
            priority=priority,
            match=match,
            instructions=inst,
            idle_timeout=idle_timeout,
            hard_timeout=hard_timeout,
        )
        datapath.send_msg(mod)
        self.logger.info(
            "Flow installed: priority=%d match=%s actions=%s",
            priority, match, actions)

    @set_ev_cls(ofp_event.EventOFPPacketIn, MAIN_DISPATCHER)
    def _packet_in_handler(self, ev):
        """Handle packets sent to the controller."""
        msg = ev.msg
        datapath = msg.datapath
        ofproto = datapath.ofproto
        parser = datapath.ofproto_parser
        in_port = msg.match['in_port']

        pkt = packet.Packet(msg.data)
        eth = pkt.get_protocols(ethernet.ethernet)[0]

        # Skip LLDP
        if eth.ethertype == ether_types.ETH_TYPE_LLDP:
            return

        dst = eth.dst
        src = eth.src
        dpid = datapath.id

        self.logger.debug("PacketIn dpid=%s src=%s dst=%s in_port=%d",
                          dpid, src, dst, in_port)

        # MAC learning
        self.mac_to_port.setdefault(dpid, {})
        self.mac_to_port[dpid][src] = in_port

        # Check firewall rules
        should_drop = False
        drop_reason = ""

        ipv4_pkt = pkt.get_protocol(ipv4.ipv4)
        icmp_pkt = pkt.get_protocol(icmp.icmp)

        if self.firewall_rules.get('block_icmp') and icmp_pkt and ipv4_pkt:
            should_drop = True
            drop_reason = "ICMP blocked by SDN firewall"
            self.logger.info(
                "FIREWALL: Blocking ICMP %s -> %s",
                ipv4_pkt.src, ipv4_pkt.dst)

        if ipv4_pkt and str(ipv4_pkt.src) in self.firewall_rules.get('blocked_ips', []):
            should_drop = True
            drop_reason = "Source IP %s blocked" % ipv4_pkt.src

        if ipv4_pkt and str(ipv4_pkt.dst) in self.firewall_rules.get('blocked_ips', []):
            should_drop = True
            drop_reason = "Destination IP %s blocked" % ipv4_pkt.dst

        if should_drop:
            if ipv4_pkt:
                match = parser.OFPMatch(
                    eth_type=ether_types.ETH_TYPE_IP,
                    ipv4_src=ipv4_pkt.src,
                    ipv4_dst=ipv4_pkt.dst,
                    ip_proto=ipv4_pkt.proto,
                )
                self._add_flow(datapath, 100, match, [], idle_timeout=30)
            return

        # Forwarding decision
        if dst in self.mac_to_port[dpid]:
            out_port = self.mac_to_port[dpid][dst]
        else:
            out_port = ofproto.OFPP_FLOOD

        actions = [parser.OFPActionOutput(out_port)]

        # Install flow for known destinations
        if out_port != ofproto.OFPP_FLOOD:
            match = parser.OFPMatch(
                in_port=in_port,
                eth_dst=dst,
                eth_src=src,
            )
            self._add_flow(datapath, 1, match, actions, idle_timeout=60)

        # Send packet out
        out = parser.OFPPacketOut(
            datapath=datapath,
            buffer_id=msg.buffer_id,
            in_port=in_port,
            actions=actions,
            data=msg.data if msg.buffer_id == ofproto.OFP_NO_BUFFER else None,
        )
        datapath.send_msg(out)

    # Topology callbacks
    @set_ev_cls(event.EventSwitchEnter)
    def switch_enter_handler(self, ev):
        self.logger.info("Topology: Switch entered - %s", ev.switch)

    @set_ev_cls(event.EventSwitchLeave)
    def switch_leave_handler(self, ev):
        self.logger.info("Topology: Switch left - %s", ev.switch)

    @set_ev_cls(event.EventLinkAdd)
    def link_add_handler(self, ev):
        self.logger.info("Topology: Link added - %s", ev.link)

    @set_ev_cls(event.EventLinkDelete)
    def link_delete_handler(self, ev):
        self.logger.info("Topology: Link deleted - %s", ev.link)

    # Firewall control
    def block_icmp(self, enable=True):
        self.firewall_rules['block_icmp'] = enable
        status = "ENABLED" if enable else "DISABLED"
        self.logger.info("FIREWALL: ICMP blocking %s", status)
        return {'block_icmp': enable}

    def block_ip(self, ip_address):
        if ip_address not in self.firewall_rules['blocked_ips']:
            self.firewall_rules['blocked_ips'].append(ip_address)
        self.logger.info("FIREWALL: Blocked IP %s", ip_address)
        return {'blocked_ip': ip_address}

    def unblock_ip(self, ip_address):
        if ip_address in self.firewall_rules['blocked_ips']:
            self.firewall_rules['blocked_ips'].remove(ip_address)
        self.logger.info("FIREWALL: Unblocked IP %s", ip_address)
        return {'unblocked_ip': ip_address}

    def get_status(self):
        return {
            'firewall': self.firewall_rules,
            'switches': {
                str(dpid): info
                for dpid, info in self.switches_info.items()
            },
            'mac_table': {
                str(dpid): dict((mac, port) for mac, port in ports.items())
                for dpid, ports in self.mac_to_port.items()
            },
        }


class ControllerAPI(ControllerBase):
    """REST API for the SDN Firewall Controller."""

    def __init__(self, req, link, data, **config):
        super(ControllerAPI, self).__init__(req, link, data, **config)
        self.sdn_app = data['sdn_app']

    @route('status', REQ_BASE + '/status', methods=['GET'])
    def get_status(self, req, **kwargs):
        status = self.sdn_app.get_status()
        body = json.dumps(status, indent=2, default=str)
        return Response(content_type='application/json', body=body)

    @route('firewall_icmp_enable', REQ_BASE + '/firewall/icmp/enable', methods=['POST'])
    def firewall_icmp_enable(self, req, **kwargs):
        result = self.sdn_app.block_icmp(True)
        return Response(content_type='application/json',
                        body=json.dumps(result, indent=2, default=str))

    @route('firewall_icmp_disable', REQ_BASE + '/firewall/icmp/disable', methods=['POST'])
    def firewall_icmp_disable(self, req, **kwargs):
        result = self.sdn_app.block_icmp(False)
        return Response(content_type='application/json',
                        body=json.dumps(result, indent=2, default=str))
