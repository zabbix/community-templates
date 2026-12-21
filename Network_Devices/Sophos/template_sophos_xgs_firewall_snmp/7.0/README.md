# Sophos XGS Firewall SNMP

## Overview

Zabbix 7.0 template for Sophos Firewall (SFOS) over SNMP, built to raise **one root-cause alert per failure** instead of an alert storm. Template version 2.0.3.

- A down port suppresses its VLANs and the IPsec tunnels that use it; an unreachable firewall suppresses everything else on it.
- Interfaces are keyed by name, so items keep their history when SFOS renumbers ifIndex as xfrm interfaces come and go.
- VPN peer awareness: with a site code and WAN number in the IPsec connection names (for example `AA1_BB2`) and the same `{$SFOS.VPN.GROUP}` on a company's firewalls, a tunnel to an unreachable peer stays quiet.
- Multi-WAN reachability (up to four WAN addresses) with packet loss and response time per WAN.
- HA, CPU, memory, disk, twelve SFOS services, license expiry, IPS signature updates, hardware sensors (SFOS v22+), inventory.
- Optional SFOS v23 REST API: interface names as set on the firewall, and interface zone tracking.
- Uses Zabbix 7.0+ asynchronous SNMP polling (`walk[]` and `get[]`).
- The export also contains **Zabbix Internet Uplink**: link it to one host monitored by your Zabbix server or proxy, and firewall reachability alerts are suppressed while Zabbix itself has lost internet access.

Full documentation, helper scripts (SNMPv3 setup through the Zabbix API, an SNMPv3 test script, WAN report dashboards) and the changelog: https://github.com/richard10d/sophos-xgs-firewall-snmp

Tested on XGS 116, XGS 126 and XGS 2100 with SNMPv2c and SNMPv3; this 7.0 file passes Zabbix 7.0 import and item API validation.

## Author

Richard Roderick (10D Tech), GitHub [richard10d](https://github.com/richard10d)

## Requirements

- Zabbix 7.0 server, and Zabbix 7.0 proxies where proxies are used.
- Sophos Firewall with SNMP enabled (v2c, or v3 with authPriv, SHA256 and AES). Hardware sensors need SFOS v22; the REST API features need SFOS v23.
- The Zabbix server or proxy must be allowed to reach the firewall over SNMP (UDP 161) and ping, and HTTPS on the admin port if the REST API is used.

## Setup

1. On the firewall, under *Administration > SNMP*, enable the agent and add an SNMPv3 user (SHA256 / AES) or a v2c community. Allow ping and SNMP from your Zabbix server or proxy only (*Administration > Device access*, local service ACL exception rule).
2. Import this template.
3. On the host, set the SNMP interface to the firewall's address and credentials. For SNMPv3, set **Max repetition count** to 50 so table walks take fewer round trips.
4. Link **Sophos XGS Firewall SNMP** to the host.
5. Optional, SFOS v23+: create a read-only API key (profile with *Network: Read-only*) and set `{$SFOS.API.KEY}`, plus `{$SFOS.API.URL}` (for example `https://<firewall>:4444`) for interface names.
6. Optional: set `{$SFOS.VPN.GROUP}` on firewalls that build tunnels to each other, `{$SFOS.WAN2.ADDRESS}` and `{$SFOS.WAN2.CHECK}` = 1 (also WAN3, WAN4) for extra WANs, and link **Zabbix Internet Uplink** to one host with an interface such as 127.0.0.1.

Step-by-step guide, verification and upgrade notes: https://github.com/richard10d/sophos-xgs-firewall-snmp/blob/main/docs/install.md

## Macros used

|Name|Description|Default|
|----|-----------|-------|
|{$CPU.UTIL.CRIT}||`90`|
|{$ICMP.LOSS.WARN}|Packet loss (%) sustained for 5 minutes before a Warning. Per WAN with context, e.g. {$ICMP.LOSS.WARN:"WAN2"}.|`20`|
|{$ICMP.RESPONSE.TIME.WARN}|Average response time in seconds over 5 minutes before a Warning. Per WAN with context, e.g. {$ICMP.RESPONSE.TIME.WARN:"WAN2"} = 0.6 for an LTE backup.|`0.15`|
|{$NET.IF.CHILD.DOWN.TIME}|How long a VLAN must be down (with parent up) before alerting. Keep longer than {$NET.IF.DOWN.TIME}.|`3m`|
|{$NET.IF.CONTROL}|Set to 0 with context, e.g. {$NET.IF.CONTROL:"Port7"}=0, to silence link alerts for one interface.|`1`|
|{$NET.IF.DISCARDS.WARN}|Outbound discarded packets per second, sustained for 5 minutes, before a Warning. Outbound discards mean a full send queue (congestion).|`10`|
|{$NET.IF.DOWN.TIME}|How long a port that had link must be down before alerting.|`2m`|
|{$NET.IF.ERRORS.WARN}|Errors per second threshold.|`2`|
|{$NET.IF.IFADMINSTATUS.MATCHES}|Discover admin-up interfaces only.|`^1$`|
|{$NET.IF.IFNAME.MATCHES}||`^.+$`|
|{$NET.IF.IFNAME.NOT_MATCHES}|Loopback, xfrm tunnel, kernel virtual and XGS internal interfaces (oct0 to the Xstream Flow Processor; switch-chip mv-pcimux0, mvmgmt0, pport_*, spq).|`^(lo\|xfrm[0-9]+\|ipsec[0-9]+\|tun[0-9]+\|gre[0-9]+\|gretap[0-9]+\|erspan[0-9]+\|sit[0-9]+\|ip6tnl[0-9]+\|ip6gre[0-9]+\|ip_vti[0-9]+\|ip6_vti[0-9]+\|dummy[0-9]+\|ifb[0-9]+\|teql[0-9]+\|imq[0-9]+\|oct[0-9]+\|mv-[a-z0-9]+\|mvmgmt[0-9]+\|pport_[a-z0-9_]+\|spq)$`|
|{$NET.IF.IFOPERSTATUS.NOT_MATCHES}|Ignore notPresent(6).|`^6$`|
|{$NET.IF.IN.DISCARDS.WARN}|Inbound discarded packets per second before a Warning; 0 = never alert on inbound discards (the default, since Sophos counts unhandled traffic such as LLDP or unused IPv6 as inbound discards). Set per port with context.|`0`|
|{$NET.IF.LINK.SEEN.WINDOW}|"Link down" alerts only for interfaces that had link within this window, so ports that were never connected (for example empty bridge members) stay quiet.|`30d`|
|{$NET.IF.VPN.MATCHES}|Interfaces that are VPN tunnels but report as Ethernet (RED tunnels). They get link state and traffic only, with no error, discard or speed items.|`^reds[0-9]+$`|
|{$NET.IF.WAN.BUSY.PCT}|Utilization (% of the plan speed) above which WAN time counts as busy in the reports.|`80`|
|{$NET.IF.WAN.DOWN.MBPS}|Plan download speed in Mbps, set per WAN port with context, e.g. {$NET.IF.WAN.DOWN.MBPS:"Port2"} = 500. 0 = not set; utilization items read 0.|`0`|
|{$NET.IF.WAN.MATCHES}|Set on each host to the WAN port names, e.g. ^(Port2\|Port3)$. Default matches nothing, so no WAN usage items are created until you set it.|`^$`|
|{$NET.IF.WAN.UP.MBPS}|Plan upload speed in Mbps, set per WAN port with context, e.g. {$NET.IF.WAN.UP.MBPS:"Port2"} = 50. 0 = not set; utilization items read 0.|`0`|
|{$NET.IF.WAN.ZONE.MATCHES}|With the REST API on, interfaces in a zone matching this regex are treated as WAN. Set to ^$ to use names only.|`^WAN$`|
|{$NET.IF.XFRM.MATCHES}||`^xfrm[0-9]+$`|
|{$SFOS.API.INTERVAL}|How often the REST API is polled for interface zones and API health.|`5m`|
|{$SFOS.API.KEY}|SFOS v23 REST API key (read-only admin). Set on each host as Secret text. Empty = REST API features off.|``|
|{$SFOS.API.PORT}|Firewall web admin port for the REST API poll. The address comes from the host interface.|`4444`|
|{$SFOS.API.URL}|Optional. Only needed for interface names on SNMP items (including xfrm tunnels) and WAN-by-zone, because discovery rules cannot see the host address. e.g. https://172.16.1.4:4444. Also overrides the address the API poll uses.|``|
|{$SFOS.DISK.PUSED.MAX}||`85`|
|{$SFOS.FAN.CONTROL}|Set to 0 with context, e.g. {$SFOS.FAN.CONTROL:"Fan 2"}=0, for a fan position that is not fitted.|`1`|
|{$SFOS.LIC.ACTIVE.LOOKBACK}|How far back the expired alert looks for the license having been subscribed or in trial. Licenses not seen active in this window do not alert. Keep it under the status history (400d).|`365d`|
|{$SFOS.LIC.CONTROL}|Set to 0 with the license name as context, e.g. {$SFOS.LIC.CONTROL:"Web Protection"}, to stop alerts for one license.|`1`|
|{$SFOS.LIC.EXPIRY.CRIT}|Days before expiry for the High alert.|`7`|
|{$SFOS.LIC.EXPIRY.WARN}|Days before expiry for the Warning alert.|`30`|
|{$SFOS.LIC.STATUS.MATCHES}|License statuses to discover: 1 evaluating, 3 subscribed, 4 expired, 5 deactivated. 0 none and 2 not subscribed are left out.|`^(1\|3\|4\|5)$`|
|{$SFOS.MEMORY.PUSED.MAX}||`90`|
|{$SFOS.NODATA.TIME}|Time without any stored ICMP or SNMP value before "No ICMP data for ..." or "No SNMP data for ..." fires.|`15m`|
|{$SFOS.OUTAGE.DISASTER.TIME}|Time every enabled WAN address must be unreachable before "Unavailable by ICMP ping for ..." (Disaster).|`10m`|
|{$SFOS.POE.UTIL.WARN}|Warn when a PoE port uses more than this percent of its configured limit.|`90`|
|{$SFOS.SERVICE.DOWN.TIME}|How long an expected service may report anything other than running before it alerts.|`15m`|
|{$SFOS.SERVICE.EXPECTED}|Set to 1 with the service as context on hosts where it must run, e.g. {$SFOS.SERVICE.EXPECTED:"ips"}. Contexts: dns, ha, ips, sslvpn, ipsec, database, network, av, webserver, ntp, logging, ssh.|`0`|
|{$SFOS.SIG.IPS.CHECK}|0 turns off the stale IPS signature alert.|`1`|
|{$SFOS.SIG.IPS.MAXAGE}|Alert if the IPS signature version has not changed for this long while the IPS service runs.|`7d`|
|{$SFOS.SIG.WEBCAT.CHECK}|1 turns on the stale web filter signature alert. Set it on firewalls with Web Protection.|`0`|
|{$SFOS.SIG.WEBCAT.MAXAGE}|Alert if the web filter category version has not changed for this long.|`14d`|
|{$SFOS.SWAP.PUSED.MAX}||`80`|
|{$SFOS.TEMP.CRIT}|Generic default. Baseline per model and override with context, e.g. {$SFOS.TEMP.CRIT:"NPU"}.|`95`|
|{$SFOS.TEMP.TIME}|How long a temperature must stay above the threshold.|`10m`|
|{$SFOS.TEMP.WARN}|Generic default. Baseline per model and override with context, e.g. {$SFOS.TEMP.WARN:"CPU"}.|`85`|
|{$SFOS.UPLINK.WINDOW}|The Zabbix uplink counts as up if it answered within this window. Keep it shorter than the 3 failed pings (about 3 minutes) that raise a firewall alert.|`2m`|
|{$SFOS.VPN.CONTROL}|Set to 0 with context, e.g. {$SFOS.VPN.CONTROL:"Branch_A"}=0, to silence one tunnel.|`1`|
|{$SFOS.VPN.DOWN.TIME}||`3m`|
|{$SFOS.VPN.GROUP}|VPN correlation group, e.g. a Client code (letters, digits, . _ -; compared in upper case). Tunnel alerts are only tied to peer firewalls with the same group. Empty = no peer correlation for this firewall.|``|
|{$SFOS.VPN.NAME.NOT_MATCHES}|Regex of connection names to skip.|`^$`|
|{$SFOS.VPN.NAME.REGEX}|Tunnel naming convention, with four groups in order: local site, local WAN, peer site, peer WAN. Default matches AA1_BB2 (AA WAN1 to BB WAN2). Avoid quotes and backslashes.|`^([A-Za-z]+)([0-9]+)_([A-Za-z]+)([0-9]+)$`|
|{$SFOS.VPN.PARENT.CHECK}|1 = tie tunnel alerts to the local gateway interface. 0 (host or per tunnel with context) = plain tunnel-down alert.|`1`|
|{$SFOS.VPN.PARTIAL.TIME}||`15m`|
|{$SFOS.VPN.PEER.WINDOW}|A peer WAN counts as reachable if it answered ping within this window.|`3m`|
|{$SFOS.VPN.TYPE.MATCHES}|1=host-to-host, 2=site-to-site, 3=tunnel-interface (route-based).|`^(2\|3)$`|
|{$SFOS.VPN.WAN.SETTLE}|After a local or peer WAN address answers ping again, tunnels using it get this long to re-establish before a tunnel-down or "all tunnels down" alert can fire.|`3m`|
|{$SFOS.WAN.DOWN.HIGH.TIME}|Time a single WAN address must be unreachable, while the firewall answers on another WAN, before its High alert.|`1h`|
|{$SFOS.WAN2.ADDRESS}|Second WAN address (public IP or DNS name), pinged by Zabbix. Set with {$SFOS.WAN2.CHECK} = 1. WAN1 is always the host interface address.|``|
|{$SFOS.WAN2.CHECK}|1 = ping {$SFOS.WAN2.ADDRESS} too. The firewall counts as unavailable only when every WAN that is turned on fails, with a Warning when one fails.|`0`|
|{$SFOS.WAN3.ADDRESS}|WAN3 address (public IP or DNS name). Set with {$SFOS.WAN3.CHECK} = 1.|``|
|{$SFOS.WAN3.CHECK}|1 = ping {$SFOS.WAN3.ADDRESS} too, like {$SFOS.WAN2.CHECK}.|`0`|
|{$SFOS.WAN4.ADDRESS}|WAN4 address (public IP or DNS name). Set with {$SFOS.WAN4.CHECK} = 1.|``|
|{$SFOS.WAN4.CHECK}|1 = ping {$SFOS.WAN4.ADDRESS} too, like {$SFOS.WAN2.CHECK}.|`0`|
|{$SFOS.ZONE.IFTYPE.NOT_MATCHES}|Interface types (from the REST API) to leave out of zone tracking. xfrm tunnels come and go.|`^xfrm$`|
|{$SNMP.TIMEOUT}||`5m`|

**Zabbix Internet Uplink** macros:

|Name|Description|Default|
|----|-----------|-------|
|{$UPLINK.TARGET.1}|First public address to ping.|`1.1.1.1`|
|{$UPLINK.TARGET.2}|Second public address to ping.|`8.8.8.8`|
|{$UPLINK.TARGET.3}|Third public address to ping.|`9.9.9.9`|

## Template links

There are no template links in this template.

## Discovery rules

|Name|Description|Type|Key and additional info|
|----|-----------|----|-----------------------|
|Network interfaces discovery|Admin-up interfaces only. Tunnel (xfrm) and kernel virtual interfaces are excluded; IPsec tunnels are monitored by name in the VPN discovery instead. With {$SFOS.API.URL} and {$SFOS.API.KEY} set, interface names and WAN-by-zone come from the SFOS v23 REST API (discovery rules cannot see the host add|`SNMP_AGENT`|net.if.discovery|
|Interface zones discovery (REST API)|Zone tracking for enabled interfaces only: admin-up over SNMP (and not marked disabled in the REST API when {$SFOS.API.URL} is set), using the same name filters as Network interfaces discovery; xfrm tunnels excluded. Runs only where {$SFOS.API.KEY} is set; the zone values come from the REST API poll|`SNMP_AGENT`|sfos.zone.discovery|
|Tunnel interfaces (xfrm) traffic discovery|Traffic graphs only for route-based VPN xfrm interfaces. No alerting here: tunnel up/down comes from the named VPN discovery. With {$SFOS.API.URL} and {$SFOS.API.KEY} set, xfrm interfaces you renamed on the firewall show that name, e.g. "Tunnel Branch-A (xfrm3)"; if that API call fails, this rule ke|`SNMP_AGENT`|net.if.xfrm.discovery|
|IPsec VPN connections discovery|SFOS-FIREWALL-MIB sfosIPSecVpnTunnelTable. Activated site-to-site and route-based (tunnel-interface) connections only. Tunnel names matching {$SFOS.VPN.NAME.REGEX} (e.g. AA1_BB2) also get a peer check: the down alert is suppressed while the peer firewall's WAN address it connects to is unreachable.|`SNMP_AGENT`|sfos.vpn.discovery|
|VPN peer site discovery|Peer site codes from this firewall's tunnel names ({$SFOS.VPN.NAME.REGEX}, e.g. AA1_BB2 = site BB). One set of items per peer site, and a High alert when every tunnel to that site is down while at least one is expected up.|`SNMP_AGENT`|sfos.vpn.peer.discovery|
|Hardware sensors discovery (SFOS v22+)|sfosXGSystemHealth: CPU/NPU temperature, fans, power supplies and PoE ports, depending on XGS model. Needs SFOS 22.0 GA Build 411 or later (earlier builds return values as strings). Virtual and cloud firewalls return nothing here.|`SNMP_AGENT`|sfos.hw.discovery|
|License discovery|sfosXGLicenseDetails: one entity per license the firewall holds (by default evaluating, subscribed, expired or deactivated; see {$SFOS.LIC.STATUS.MATCHES}). Licenses that are not subscribed are not discovered, so unused features raise nothing.|`SNMP_AGENT`|sfos.license.discovery|
|VPN site WAN discovery|Learns this firewall's site code and WAN numbers from its own tunnel names (e.g. BB2_AA1 = site BB, WAN2) and creates a "WAN n reachable" item per WAN (WAN1-WAN4), tagged with the site, for VPN peers to check. Runs only where {$SFOS.VPN.GROUP} is set; peers match on the same group and site. Follows |`SNMP_AGENT`|sfos.vpn.site.discovery|

## Items collected

|Group|Name|Type|Key|
|-----|----|----|---|
|raw|Raw: device information|`SNMP_AGENT`|sfos.walk.info|
|raw|Raw: HA information|`SNMP_AGENT`|sfos.walk.ha|
|raw|Raw: service status|`SNMP_AGENT`|sfos.walk.services|
|raw|Raw: interface status|`SNMP_AGENT`|net.if.walk.status|
|raw|Raw: interface counters|`SNMP_AGENT`|net.if.walk.counters|
|raw|Raw: interface speed|`SNMP_AGENT`|net.if.walk.speed|
|raw|Raw: IPsec tunnel status|`SNMP_AGENT`|sfos.vpn.walk|
|raw|Raw: hardware sensors|`SNMP_AGENT`|sfos.hw.walk|
|raw|Raw: licenses|`SNMP_AGENT`|sfos.license.walk|
|health|ICMP ping: WAN1 (host address)|`SIMPLE`|icmpping|
|health|ICMP ping: WAN2 address (used only when its check macro is 1)|`SIMPLE`|icmpping[{$SFOS.WAN2.ADDRESS}]|
|health|ICMP ping: WAN3 address (used only when its check macro is 1)|`SIMPLE`|icmpping[{$SFOS.WAN3.ADDRESS}]|
|health|ICMP ping: WAN4 address (used only when its check macro is 1)|`SIMPLE`|icmpping[{$SFOS.WAN4.ADDRESS}]|
|health|Other WANs reachable|`CALCULATED`|sfos.wan.other.up|
|health|ICMP packet loss: WAN1 (host address)|`SIMPLE`|icmppingloss|
|health|ICMP response time: WAN1 (host address)|`SIMPLE`|icmppingsec|
|health|ICMP packet loss: WAN2|`SIMPLE`|icmppingloss[{$SFOS.WAN2.ADDRESS}]|
|health|ICMP response time: WAN2|`SIMPLE`|icmppingsec[{$SFOS.WAN2.ADDRESS}]|
|health|ICMP packet loss: WAN3|`SIMPLE`|icmppingloss[{$SFOS.WAN3.ADDRESS}]|
|health|ICMP response time: WAN3|`SIMPLE`|icmppingsec[{$SFOS.WAN3.ADDRESS}]|
|health|ICMP packet loss: WAN4|`SIMPLE`|icmppingloss[{$SFOS.WAN4.ADDRESS}]|
|health|ICMP response time: WAN4|`SIMPLE`|icmppingsec[{$SFOS.WAN4.ADDRESS}]|
|health|SNMP agent availability|`INTERNAL`|zabbix[host,snmp,available]|
|system|System uptime|`SNMP_AGENT`|system.hw.uptime|
|cpu|CPU utilization|`SNMP_AGENT`|system.cpu.util|
|inventory|Device name|`DEPENDENT`|sfos.device.name|
|inventory|Device model|`DEPENDENT`|sfos.device.model|
|inventory|Serial number (appliance key)|`DEPENDENT`|sfos.device.serial|
|inventory|Firmware version|`DEPENDENT`|sfos.device.firmware|
|inventory|System contact|`SNMP_AGENT`|system.contact[sysContact.0]|
|inventory|System location|`SNMP_AGENT`|system.location[sysLocation.0]|
|inventory|System description|`SNMP_AGENT`|system.descr[sysDescr.0]|
|security|IPS signature version|`DEPENDENT`|sfos.sig.ips|
|security|Web filter signature version|`DEPENDENT`|sfos.sig.webcat|
|memory|Memory utilization|`SNMP_AGENT`|sfos.memory.pused|
|memory|Swap utilization|`SNMP_AGENT`|sfos.swap.pused|
|storage|Disk utilization|`SNMP_AGENT`|sfos.disk.pused|
|users|Live users|`SNMP_AGENT`|sfos.users.live|
|ha|HA mode|`DEPENDENT`|sfos.ha.mode|
|ha|HA state (this node)|`DEPENDENT`|sfos.ha.state|
|ha|HA state (peer)|`DEPENDENT`|sfos.ha.peer.state|
|ha|HA peer serial number (appliance key)|`DEPENDENT`|sfos.ha.peer.serial|
|ha|HA configuration mode|`DEPENDENT`|sfos.ha.config.mode|
|services|Service DNS status|`DEPENDENT`|sfos.service[dns]|
|services|Service HA status|`DEPENDENT`|sfos.service[ha]|
|services|Service IPS status|`DEPENDENT`|sfos.service[ips]|
|services|Service SSL VPN status|`DEPENDENT`|sfos.service[sslvpn]|
|services|Service IPsec VPN status|`DEPENDENT`|sfos.service[ipsec]|
|services|Service Database status|`DEPENDENT`|sfos.service[database]|
|services|Service Network status|`DEPENDENT`|sfos.service[network]|
|services|Service Antivirus status|`DEPENDENT`|sfos.service[av]|
|services|Service Web server status|`DEPENDENT`|sfos.service[webserver]|
|services|Service NTP status|`DEPENDENT`|sfos.service[ntp]|
|services|Service Logging status|`DEPENDENT`|sfos.service[logging]|
|services|Service SSH status|`DEPENDENT`|sfos.service[ssh]|
|api|Sophos REST API: interface data|`SCRIPT`|sfos.api.interfaces|
|api|Sophos REST API status|`DEPENDENT`|sfos.api.status|
|health|Zabbix uplink: monitored|`CALCULATED`|sfos.uplink.known|
|health|Zabbix uplink: up|`CALCULATED`|sfos.uplink.up|
|network|Interface {#IFLABEL}: Operational status|`DEPENDENT`|net.if.status[{#IFNAME}]|
|network|Interface {#IFLABEL}: Link state changes|`DEPENDENT`|net.if.status.changes[{#IFNAME}]|
|network|Interface {#IFLABEL}: Admin status|`DEPENDENT`|net.if.adminstatus[{#IFNAME}]|
|network|Interface {#IFLABEL}: Parent link status ({#IFPARENT.LABEL})|`CALCULATED`|net.if.parent.status[{#IFNAME}]|
|network|Interface {#IFLABEL}: Bits received|`DEPENDENT`|net.if.in[{#IFNAME}]|
|network|Interface {#IFLABEL}: Bits sent|`DEPENDENT`|net.if.out[{#IFNAME}]|
|network|Interface {#IFLABEL}: Inbound packets with errors|`DEPENDENT`|net.if.in.errors[{#IFNAME}]|
|network|Interface {#IFLABEL}: Outbound packets with errors|`DEPENDENT`|net.if.out.errors[{#IFNAME}]|
|network|Interface {#IFLABEL}: Inbound packets discarded|`DEPENDENT`|net.if.in.discards[{#IFNAME}]|
|network|Interface {#IFLABEL}: Outbound packets discarded|`DEPENDENT`|net.if.out.discards[{#IFNAME}]|
|network|Interface {#IFLABEL}: Speed|`DEPENDENT`|net.if.speed[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN downloaded, previous hour|`CALCULATED`|net.if.wan.in.bytes.hour[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN downloaded, previous month|`CALCULATED`|net.if.wan.in.bytes.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download average, previous month|`CALCULATED`|net.if.wan.in.avg.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download peak, previous month|`CALCULATED`|net.if.wan.in.peak.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download 95th percentile, last 30 days|`CALCULATED`|net.if.wan.in.p95[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN downloaded, previous week|`CALCULATED`|net.if.wan.in.bytes.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download average, previous week|`CALCULATED`|net.if.wan.in.avg.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download peak, previous week|`CALCULATED`|net.if.wan.in.peak.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download 95th percentile, previous week|`CALCULATED`|net.if.wan.in.p95.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN uploaded, previous hour|`CALCULATED`|net.if.wan.out.bytes.hour[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN uploaded, previous month|`CALCULATED`|net.if.wan.out.bytes.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload average, previous month|`CALCULATED`|net.if.wan.out.avg.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload peak, previous month|`CALCULATED`|net.if.wan.out.peak.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload 95th percentile, last 30 days|`CALCULATED`|net.if.wan.out.p95[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN uploaded, previous week|`CALCULATED`|net.if.wan.out.bytes.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload average, previous week|`CALCULATED`|net.if.wan.out.avg.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload peak, previous week|`CALCULATED`|net.if.wan.out.peak.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload 95th percentile, previous week|`CALCULATED`|net.if.wan.out.p95.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download utilization|`CALCULATED`|net.if.wan.in.util[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download peak utilization, previous week|`CALCULATED`|net.if.wan.in.peak.util.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download 95th percentile utilization, previous week|`CALCULATED`|net.if.wan.in.p95.util.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download time above busy threshold, previous week|`CALCULATED`|net.if.wan.in.busy.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download peak utilization, previous month|`CALCULATED`|net.if.wan.in.peak.util.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download 95th percentile utilization, last 30 days|`CALCULATED`|net.if.wan.in.p95.util.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN download time above busy threshold, last 30 days|`CALCULATED`|net.if.wan.in.busy.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload utilization|`CALCULATED`|net.if.wan.out.util[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload peak utilization, previous week|`CALCULATED`|net.if.wan.out.peak.util.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload 95th percentile utilization, previous week|`CALCULATED`|net.if.wan.out.p95.util.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload time above busy threshold, previous week|`CALCULATED`|net.if.wan.out.busy.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload peak utilization, previous month|`CALCULATED`|net.if.wan.out.peak.util.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload 95th percentile utilization, last 30 days|`CALCULATED`|net.if.wan.out.p95.util.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN upload time above busy threshold, last 30 days|`CALCULATED`|net.if.wan.out.busy.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN availability, previous week|`CALCULATED`|net.if.wan.avail.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN downtime, previous week|`CALCULATED`|net.if.wan.downtime.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN outages, previous week|`CALCULATED`|net.if.wan.outages.week[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN availability, last 30 days|`CALCULATED`|net.if.wan.avail.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN downtime, last 30 days|`CALCULATED`|net.if.wan.downtime.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: WAN outages, last 30 days|`CALCULATED`|net.if.wan.outages.month[{#IFNAME}]|
|network|Interface {#IFLABEL}: Zone|`DEPENDENT`|sfos.zone[{#IFNAME}]|
|vpn|Tunnel {#IFLABEL}: Bits received|`DEPENDENT`|net.if.xfrm.in[{#IFNAME}]|
|vpn|Tunnel {#IFLABEL}: Bits sent|`DEPENDENT`|net.if.xfrm.out[{#IFNAME}]|
|vpn|VPN {#VPN.NAME}: Connection status|`DEPENDENT`|sfos.vpn.status["{#VPN.NAME}"]|
|vpn|VPN {#VPN.NAME}: Activation status|`DEPENDENT`|sfos.vpn.activated["{#VPN.NAME}"]|
|vpn|VPN {#VPN.NAME}: Local gateway interface status ({#VPN.PARENT})|`CALCULATED`|sfos.vpn.parent.status["{#VPN.NAME}"]|
|vpn|VPN {#VPN.NAME}: Peer {#VPN.PEER.SITE} WAN{#VPN.PEER.WAN} monitored|`CALCULATED`|sfos.vpn.peer.known["{#VPN.NAME}"]|
|vpn|VPN {#VPN.NAME}: Peer {#VPN.PEER.SITE} WAN{#VPN.PEER.WAN} reachable|`CALCULATED`|sfos.vpn.peer.up["{#VPN.NAME}"]|
|vpn|VPN {#VPN.NAME}: Local WAN{#VPN.LOCAL.WAN} reachable|`CALCULATED`|sfos.vpn.local.up["{#VPN.NAME}"]|
|vpn|VPN {#VPN.NAME}: Expected up (local WAN only)|`CALCULATED`|sfos.vpn.expected["{#VPN.NAME}",local]|
|vpn|VPN {#VPN.NAME}: Expected up (local WAN and peer reachable)|`CALCULATED`|sfos.vpn.expected["{#VPN.NAME}",peer]|
|vpn|VPN to site {#PEER.SITE}: tunnels monitored|`CALCULATED`|sfos.vpn.site.tunnels[{#PEER.SITE}]|
|vpn|VPN to site {#PEER.SITE}: tunnels up|`CALCULATED`|sfos.vpn.site.up[{#PEER.SITE}]|
|vpn|VPN to site {#PEER.SITE}: peer firewall WANs monitored|`CALCULATED`|sfos.vpn.site.peer.known[{#PEER.SITE}]|
|vpn|VPN to site {#PEER.SITE}: peer firewall WANs reachable|`CALCULATED`|sfos.vpn.site.peer.up[{#PEER.SITE}]|
|vpn|VPN to site {#PEER.SITE}: tunnels expected up|`CALCULATED`|sfos.vpn.site.expected[{#PEER.SITE}]|
|hardware|Temperature: {#HW.NAME}|`DEPENDENT`|sfos.hw.temp[{#HW.ID}]|
|hardware|Fan speed: {#HW.NAME}|`DEPENDENT`|sfos.hw.fan[{#HW.ID}]|
|hardware|Power supply: {#HW.NAME}|`DEPENDENT`|sfos.hw.psu[{#HW.ID}]|
|hardware|PoE {#HW.NAME}: power status|`DEPENDENT`|sfos.hw.poe.enabled[{#HW.ID}]|
|hardware|PoE {#HW.NAME}: power limit|`DEPENDENT`|sfos.hw.poe.limit[{#HW.ID}]|
|hardware|PoE {#HW.NAME}: power used|`DEPENDENT`|sfos.hw.poe.used[{#HW.ID}]|
|hardware|PoE {#HW.NAME}: voltage|`DEPENDENT`|sfos.hw.poe.voltage[{#HW.ID}]|
|hardware|PoE {#HW.NAME}: current|`DEPENDENT`|sfos.hw.poe.current[{#HW.ID}]|
|license|License {#LIC.NAME}: Status|`DEPENDENT`|sfos.license.status[{#LIC.ID}]|
|license|License {#LIC.NAME}: Expiry date|`DEPENDENT`|sfos.license.expiry[{#LIC.ID}]|
|license|License {#LIC.NAME}: Days until expiry|`DEPENDENT`|sfos.license.days[{#LIC.ID}]|
|vpn|VPN group {#GROUP}, site {#SITE}: WAN{#WAN} reachable (for peers)|`CALCULATED`|sfos.wan.up[{#WAN}]|

## Triggers

|Name|Severity|
|----|--------|
|Unavailable by ICMP ping|Average|
|Unavailable by ICMP ping for {$SFOS.OUTAGE.DISASTER.TIME}|Disaster|
|Host address (WAN1) unreachable, reachable on another WAN|Average|
|WAN1 (host address) unreachable for {$SFOS.WAN.DOWN.HIGH.TIME}|High|
|WAN2 address unreachable|Average|
|WAN2 address unreachable for {$SFOS.WAN.DOWN.HIGH.TIME}|High|
|WAN3 address unreachable|Average|
|WAN3 address unreachable for {$SFOS.WAN.DOWN.HIGH.TIME}|High|
|WAN4 address unreachable|Average|
|WAN4 address unreachable for {$SFOS.WAN.DOWN.HIGH.TIME}|High|
|HA: this node is in faulty state|High|
|HA: peer node is in faulty state|High|
|Zabbix server has lost internet access|Disaster|
|No SNMP data collection|Warning|
|No SNMP data for {$SFOS.NODATA.TIME}|Average|
|Sophos REST API: requests failing|Warning|
|HA state changed (now {ITEM.VALUE2})|Warning|
|IPS signatures not updated for {$SFOS.SIG.IPS.MAXAGE}|Warning|
|High ICMP packet loss on WAN1 (host address) (over {$ICMP.LOSS.WARN:"WAN1"}% for 5m)|Warning|
|High ICMP response time on WAN1 (host address) (over {$ICMP.RESPONSE.TIME.WARN:"WAN1"}s for 5m)|Warning|
|High ICMP packet loss on WAN2 (over {$ICMP.LOSS.WARN:"WAN2"}% for 5m)|Warning|
|High ICMP response time on WAN2 (over {$ICMP.RESPONSE.TIME.WARN:"WAN2"}s for 5m)|Warning|
|High ICMP packet loss on WAN3 (over {$ICMP.LOSS.WARN:"WAN3"}% for 5m)|Warning|
|High ICMP response time on WAN3 (over {$ICMP.RESPONSE.TIME.WARN:"WAN3"}s for 5m)|Warning|
|High ICMP packet loss on WAN4 (over {$ICMP.LOSS.WARN:"WAN4"}% for 5m)|Warning|
|High ICMP response time on WAN4 (over {$ICMP.RESPONSE.TIME.WARN:"WAN4"}s for 5m)|Warning|
|No ICMP data for {$SFOS.NODATA.TIME}|Average|
|Firewall has been restarted (uptime < 10m)|Warning|
|High CPU utilization (over {$CPU.UTIL.CRIT}% for 5m)|Warning|
|Firmware version changed (now {ITEM.VALUE})|Information|
|Web filter signatures not updated for {$SFOS.SIG.WEBCAT.MAXAGE}|Warning|
|High memory utilization (over {$SFOS.MEMORY.PUSED.MAX}% for 15m)|Average|
|High swap utilization (over {$SFOS.SWAP.PUSED.MAX}% for 30m)|Warning|
|High disk utilization (over {$SFOS.DISK.PUSED.MAX}%)|Warning|
|Service DNS is dead or frozen|Average|
|Service DNS is not running|Average|
|Service HA is dead or frozen|Average|
|Service HA is not running|Average|
|Service IPS is dead or frozen|Average|
|Service IPS is not running|Average|
|Service SSL VPN is dead or frozen|Average|
|Service SSL VPN is not running|Average|
|Service IPsec VPN is dead or frozen|Average|
|Service IPsec VPN is not running|Average|
|Service Database is dead or frozen|Average|
|Service Database is not running|Average|
|Service Network is dead or frozen|Average|
|Service Network is not running|Average|
|Service Antivirus is dead or frozen|Average|
|Service Antivirus is not running|Average|
|Service Web server is dead or frozen|Average|
|Service Web server is not running|Average|
|Service NTP is dead or frozen|Average|
|Service NTP is not running|Average|
|Service Logging is dead or frozen|Average|
|Service Logging is not running|Average|
|Service SSH is dead or frozen|Average|
|Service SSH is not running|Average|
|Interface {#IFLABEL}: Link down|Average|
|VLAN {#IFLABEL}: Link down (parent {#IFPARENT.LABEL} is up)|Average|
|Interface {#IFLABEL}: High error rate (over {$NET.IF.ERRORS.WARN:"{#IFNAME}"}/s for 5m)|Warning|
|Interface {#IFLABEL}: High outbound discard rate (over {$NET.IF.DISCARDS.WARN:"{#IFNAME}"}/s for 5m)|Warning|
|Interface {#IFLABEL}: Ethernet has changed to lower speed|Information|
|Interface {#IFLABEL}: Zone changed (now {ITEM.VALUE})|Warning|
|VPN {#VPN.NAME}: Tunnel down (gateway {#VPN.PARENT} is up)|Average|
|VPN {#VPN.NAME}: Tunnel down (no gateway check)|Average|
|VPN {#VPN.NAME}: Tunnel down (gateway {#VPN.PARENT} and peer {#VPN.PEER.SITE} WAN{#VPN.PEER.WAN} are up)|Average|
|VPN {#VPN.NAME}: Tunnel down (peer {#VPN.PEER.SITE} WAN{#VPN.PEER.WAN} is up, no gateway check)|Average|
|VPN {#VPN.NAME}: Tunnel partially active for {$SFOS.VPN.PARTIAL.TIME}|Warning|
|VPN to site {#PEER.SITE}: all tunnels down|High|
|PoE {#HW.NAME}: power near limit (over {$SFOS.POE.UTIL.WARN}%)|Warning|
|Temperature: {#HW.NAME} above {$SFOS.TEMP.CRIT:"{#HW.NAME}"}°C|High|
|Temperature: {#HW.NAME} above {$SFOS.TEMP.WARN:"{#HW.NAME}"}°C|Warning|
|Fan speed: {#HW.NAME} stopped|Average|
|Power supply: {#HW.NAME} failed|High|
|License {#LIC.NAME} expires within {$SFOS.LIC.EXPIRY.CRIT:"{#LIC.NAME}"} days|Average|
|License {#LIC.NAME} expires within {$SFOS.LIC.EXPIRY.WARN:"{#LIC.NAME}"} days|Warning|
|License {#LIC.NAME} has expired|High|

## Feedback

Report problems or suggestions at https://github.com/richard10d/sophos-xgs-firewall-snmp/issues. Remove IP addresses, serial numbers, names and credentials from anything you post.

Copyright (c) 2026 Richard Roderick (10D Tech). Released under the MIT License.
