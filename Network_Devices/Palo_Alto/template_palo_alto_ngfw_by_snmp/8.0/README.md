# Palo Alto NGFW by SNMP

## Overview

Standalone Zabbix 8.0 template for monitoring **Palo Alto Networks Next-Generation Firewalls (NGFW)** via SNMP (supports both **SNMPv2c** and **SNMPv3**).

Built using modern Zabbix 8.0 bulk SNMP collection (`walk[]` master items with `history: 0` + dependent items and `SNMP_WALK_TO_JSON` / `SNMP_WALK_VALUE` preprocessing) to keep polling lightweight on both the firewall Management Plane and the Zabbix database.

### Key Features
- **Universal VM-Series & PA-Series support:** Tested on **Palo Alto VM-300 (PAN-OS 11.1.6-h10)** and designed for physical PA-Series appliances. Hardware sensor LLD rules (`ENTITY-SENSOR-MIB`) cleanly yield 0 items on VM-Series with zero unsupported items.
- **System & Content Versions:** PAN-OS version, model, serial number, hardware/network uptime, App-ID, Threat, Antivirus, URL Filtering, GlobalProtect client, and WildFire versions.
- **High Availability (HA) & Panorama:** Local/peer HA state, HA mode, failover alerts, HA-aware interface link-down suppression on passive peers, and optional Panorama connection monitoring.
- **Sessions, SSL Proxy & GlobalProtect:** Global session counts (Total, TCP, UDP, ICMP, SSL Proxy), utilization percentages, GlobalProtect gateway active/max tunnels & utilization %, and device logging rates.
- **Comprehensive Low-Level Discovery (LLD):** Management Plane & Dataplane CPUs, Memory & Swap, Disk Partitions (using dynamic `hrStorageAllocationUnits`), Dataplane Packet Buffers & Descriptors, 64-bit Network Interfaces, Virtual Systems (VSYS sessions & CPS), Security Zone CPS, Hardware Temperature & Fan sensors.
- **Optional Modules (Disabled by default):** BGP Peers discovery (`BGP4-MIB`) and Palo Alto SNMP Traps (`snmptrap.fallback` & enterprise traps), ready to enable when needed.
- **Built-in Graphs & Multi-Page Dashboards:** 6 static graphs, 10 graph prototypes, and 2 native Zabbix 8.0 template dashboards (7 pages total).

## Requirements

- **Zabbix version:** 8.0 or higher
- **Tested device:** Palo Alto Networks VM-300 running PAN-OS `11.1.6-h10`
- **Compatibility:** Palo Alto NGFW (VM-Series and PA-Series running PAN-OS 10.x / 11.x)
- **MIBs used:** `SNMPv2-MIB`, `IF-MIB`, `HOST-RESOURCES-MIB`, `ENTITY-MIB`, `ENTITY-SENSOR-MIB`, `PAN-COMMON-MIB` (`1.3.6.1.4.1.25461.2.1.2`), and optionally `BGP4-MIB`

## Setup

1. **Enable SNMP on Palo Alto NGFW:**
   - Go to **Device → Setup → Operations → SNMP Setup** and configure **SNMPv2c** or **SNMPv3** (recommended: `authPriv` with SHA256/AES128).
   - Allow SNMP in the **Interface Management Profile** assigned to the polled interface and permit your Zabbix Server/Proxy IP.
2. **Import the template in Zabbix 8.0:**
   - Go to **Data collection → Templates → Import** and import `template_palo_alto_ngfw_by_snmp.yaml`.
3. **Configure the Host in Zabbix:**
   - Add a host with an **SNMP** interface (configure SNMPv2c community or SNMPv3 credentials at the host interface level — credentials are never hardcoded in the template).
   - Link the template **`Palo Alto NGFW by SNMP`**.
4. **Optional Host-Level Macro Tuning:**
   - **HA Active/Passive pairs:** Set `{$PA.HA.CHECK}` = `1` and `{$PA.HA.EXPECTED_STATE}` = `active` (primary) or `passive` (secondary). Interface link-down triggers on passive peers are suppressed automatically (`{$PA.HA.SUPPRESS_IF_PASSIVE}` = `1`).
   - **Panorama-managed firewalls:** Set `{$PA.PANORAMA.CHECK}` = `1` to enable Panorama disconnect alerts.
   - **BGP / SNMP Traps:** Enable the disabled items (`SNMP walk BGP peers`, `SNMP traps`) and the `BGP peers discovery` rule if used in your environment.

## Author

aktezed

## Template links

There are no template links in this template (standalone).

## Macros used

| Name | Description | Default |
| --- | --- | --- |
| `{$SNMP.TIMEOUT}` | Time interval for SNMP availability trigger. | `5m` |
| `{$ICMP_LOSS_WARN}` | Warning threshold of ICMP packet loss (%). | `20` |
| `{$ICMP_RESPONSE_TIME_WARN}` | Warning threshold of average ICMP response time (s). | `0.15` |
| `{$PA.CPU.UTIL.WARN}` | Warning threshold for CPU utilization (%). | `80` |
| `{$PA.CPU.UTIL.CRIT}` | Critical threshold for CPU utilization (%). | `90` |
| `{$PA.SESSION.UTIL.WARN}` | Warning threshold for session table utilization (%). | `75` |
| `{$PA.SESSION.UTIL.CRIT}` | Critical threshold for session table utilization (%). | `90` |
| `{$PA.SSL.UTIL.WARN}` | Warning threshold for SSL proxy session utilization (%). | `80` |
| `{$PA.GP.UTIL.WARN}` | Warning threshold for GlobalProtect gateway utilization (%). | `80` |
| `{$PA.GP.UTIL.CRIT}` | Critical threshold for GlobalProtect gateway utilization (%). | `90` |
| `{$PA.VSYS.SESSION.UTIL.WARN}` | Warning threshold for per-VSYS session utilization (%). | `80` |
| `{$PA.BUFFER.UTIL.WARN}` | Warning threshold for dataplane packet buffer/descriptor utilization (%). | `80` |
| `{$PA.BUFFER.UTIL.CRIT}` | Critical threshold for dataplane packet buffer/descriptor utilization (%). | `90` |
| `{$PA.HA.CHECK}` | Set to 1 on HA firewalls to enforce {$PA.HA.EXPECTED_STATE}. Keep 0 on standalone firewalls. | `0` |
| `{$PA.HA.EXPECTED_STATE}` | Expected local HA state when {$PA.HA.CHECK}=1 (set 'passive' on secondary node). | `active` |
| `{$PA.HA.SUPPRESS_IF_PASSIVE}` | Set to 1 to suppress interface Link Down alerts when local HA state is 'passive'. | `1` |
| `{$PA.PANORAMA.CHECK}` | Set to 1 on Panorama-managed firewalls to alert when Panorama connection is lost. | `0` |
| `{$PA.TEMP.WARN}` | Warning threshold for hardware temperature sensors (°C). Supports macro context by sensor name. | `65` |
| `{$PA.TEMP.CRIT}` | Critical threshold for hardware temperature sensors (°C). Supports macro context by sensor name. | `75` |
| `{$PA.FAN.MIN.RPM}` | Minimum healthy fan speed in RPM for hardware PA-Series. | `1000` |
| `{$VM.MEMORY.MATCHES}` | Regex filter for Memory (RAM) and Swap entries in HOST-RESOURCES-MIB::hrStorageTable. | `.*(Memory\|Swap).*` |
| `{$PA.MEM.UTIL.WARN}` | Warning threshold for memory/swap utilization (%). Supports macro context by memory name. | `80` |
| `{$PA.MEM.UTIL.CRIT}` | Critical threshold for memory/swap utilization (%). Supports macro context by memory name. | `90` |
| `{$VFS.STORAGE.MATCHES}` | Regex filter of disk storage descriptions to include in discovery. | `.*` |
| `{$VFS.STORAGE.NOT_MATCHES}` | Regex filter of storage entries excluded from Disk Storage discovery (handled separately by Memory & Dataplane Buffer discovery). | `.*(Memory\|Swap\|Packet\|Buffer\|Descriptor\|Work Queue).*` |
| `{$VFS.STORAGE.PUSED.WARN}` | Warning threshold for memory/storage utilization (%). Supports macro context by storage name. | `80` |
| `{$VFS.STORAGE.PUSED.CRIT}` | Critical threshold for memory/storage utilization (%). Supports macro context by storage name. | `90` |
| `{$IFCONTROL}` | Set to 0 (or {$IFCONTROL:"<ifName>"}=0) to suppress Link Down alerts for specific interfaces. | `1` |
| `{$IF.UTIL.MAX}` | Interface bandwidth utilization warning threshold (%). Supports macro context by interface name. | `90` |
| `{$IF.ERRORS.WARN}` | Interface packet error rate warning threshold (errors/sec). Supports macro context by interface name. | `2` |
| `{$NET.IF.IFNAME.MATCHES}` | Regex of interface names to discover on Palo Alto NGFW. | `^(ethernet\|ae\|tunnel\|vlan\|loopback\|mgmt\|ha\|hsci).*$` |
| `{$NET.IF.IFNAME.NOT_MATCHES}` | Regex of interface names to exclude from discovery (e.g., ^(tunnel\.\|loopback\.) if not needed). | `^CHANGE_IF_NEEDED$` |
| `{$NET.IF.IFADMINSTATUS.MATCHES}` | Ignore administratively down interfaces by setting this to ^1$. | `^.*$` |
| `{$NET.IF.IFADMINSTATUS.NOT_MATCHES}` | Excludes administratively down(2) interfaces by default. | `^2$` |
| `{$NET.IF.IFOPERSTATUS.MATCHES}` | Matches operational status for interface discovery. | `^.*$` |
| `{$NET.IF.IFOPERSTATUS.NOT_MATCHES}` | Excludes notPresent(6) interfaces from discovery. | `^6$` |
| `{$NET.IF.IFTYPE.MATCHES}` | Matches interface types for discovery. | `.*` |
| `{$NET.IF.IFTYPE.NOT_MATCHES}` | Excludes softwareLoopback(24) internal OS loopback by default. | `^(24)$` |

## Discovery rules

| Name | Key | Status | Description |
| --- | --- | --- | --- |
| CPU discovery | `cpu.discovery` | Enabled | Discovers Management Plane and Dataplane CPUs from HOST-RESOURCES-MIB::hrProcessorTable. |
| Memory & swap discovery | `vm.memory.discovery` | Enabled | Discovers Management Memory (RAM) and Swap from HOST-RESOURCES-MIB::hrStorageTable using actual hrStorageAllocationUnits. |
| Disk storage discovery | `vfs.storage.discovery` | Enabled | Discovers Management Memory, Swap, and disk partitions from HOST-RESOURCES-MIB::hrStorageTable using actual hrStorageAllocationUnits (accurate across VM-Series and PA-Series). |
| Dataplane packet buffer discovery | `pan.buffer.discovery` | Enabled | Discovers PAN-OS Dataplane Packet Buffers, Packet Descriptors, and Work Queues from HOST-RESOURCES-MIB::hrStorageTable. |
| Network interfaces discovery | `net.if.discovery` | Enabled | Discovers network interfaces (ethernet, ae, tunnel, vlan, loopback, mgmt) via IF-MIB 64-bit counters. |
| Virtual system (VSYS) discovery | `pan.vsys.discovery` | Enabled | Discovers Virtual Systems (VSYS) from PAN-COMMON-MIB::panVsysTable. |
| Security zone CPS discovery | `pan.zone.discovery` | Enabled | Discovers active TCP, UDP, and Other IP Connections Per Second per security zone (PAN-COMMON-MIB::panZoneTable). |
| Hardware temperature sensor discovery | `hw.temp.discovery` | Enabled | Discovers physical temperature sensors (entPhySensorType = celsius(8)) from ENTITY-SENSOR-MIB. Yields 0 items cleanly on VM-Series (e.g. VM-300) and automatically monitors all thermal sensors on PA-Series hardware. |
| Hardware fan sensor discovery | `hw.fan.discovery` | Enabled | Discovers physical fan RPM sensors (entPhySensorType = rpm(10)) from ENTITY-SENSOR-MIB. Yields 0 items cleanly on VM-Series (e.g. VM-300) and automatically monitors all fans on PA-Series hardware. |
| BGP peers discovery | `bgp.peer.discovery` | Disabled (optional) | [Optional - Disabled by default] Discovers BGP peers. Enable both 'SNMP walk BGP peers' item and this discovery rule when BGP is in use. |

## Items collected

### Static items

| Name | Key | Type | Interval | Description |
| --- | --- | --- | --- | --- |
| SNMP agent availability | `zabbix[host,snmp,available]` | `INTERNAL` | `—` | Availability of SNMP checks on the host. The value of this item corresponds to availability icons in the host list. |
| ICMP ping | `icmpping` | `SIMPLE` | `—` | Host accessibility by ICMP. |
| ICMP loss | `icmppingloss` | `SIMPLE` | `—` | Percentage of lost ICMP packets. |
| ICMP response time | `icmppingsec` | `SIMPLE` | `—` | ICMP round-trip response time in seconds. |
| System description | `system.descr[sysDescr.0]` | `SNMP_AGENT` | `15m` | Full textual description of the Palo Alto Networks device. |
| System object ID | `system.objectid[sysObjectID.0]` | `SNMP_AGENT` | `15m` | The vendor's authoritative identification of the network management subsystem. |
| System contact details | `system.contact[sysContact.0]` | `SNMP_AGENT` | `15m` | Contact person for this managed node. |
| System name | `system.name[sysName.0]` | `SNMP_AGENT` | `15m` | An administratively-assigned name (hostname/FQDN) for this firewall. |
| System location | `system.location[sysLocation.0]` | `SNMP_AGENT` | `15m` | Physical location of this firewall. |
| Uptime (network) | `system.net.uptime[sysUpTime.0]` | `SNMP_AGENT` | `30s` | Time since the network management portion of the system was last re-initialized. |
| Uptime (hardware) | `system.hw.uptime[hrSystemUptime.0]` | `SNMP_AGENT` | `30s` | The amount of time since this host was last initialized. |
| PAN-OS software version | `system.sw.os[panSysSwVersion.0]` | `SNMP_AGENT` | `1h` | Full PAN-OS software version (e.g., 11.1.6-h10). |
| Hardware version | `system.hw.version[panSysHwVersion.0]` | `SNMP_AGENT` | `1h` | Hardware version of the Palo Alto Networks unit. |
| Hardware serial number | `system.hw.serialnumber[panSysSerialNumber.0]` | `SNMP_AGENT` | `1h` | The serial number of the firewall unit. |
| Hardware model (Chassis type) | `system.hw.model[panChassisType.0]` | `SNMP_AGENT` | `1h` | Chassis type / model for this Palo Alto device (e.g., PA-VM, PA-440, PA-1410, PA-3410). |
| App-ID content version | `pan.content.app[panSysAppVersion.0]` | `SNMP_AGENT` | `1h` | Currently installed application definition version. |
| Antivirus signature version | `pan.content.av[panSysAvVersion.0]` | `SNMP_AGENT` | `1h` | Currently installed antivirus signature version. |
| Threat signature version | `pan.content.threat[panSysThreatVersion.0]` | `SNMP_AGENT` | `1h` | Currently installed threat (IPS/IDS) definition version. |
| URL filtering version | `pan.content.url[panSysUrlFilteringVersion.0]` | `SNMP_AGENT` | `1h` | Currently installed URL filtering database version. |
| URL filtering database | `pan.content.url_db[panSysUrlFilteringDatabase.0]` | `SNMP_AGENT` | `1h` | Currently installed URL filtering database provider (e.g., pan-db). |
| GlobalProtect client package version | `pan.content.gp_client[panSysGlobalProtectClientVersion.0]` | `SNMP_AGENT` | `1h` | Currently installed GlobalProtect client package version. |
| WildFire signature version | `pan.content.wildfire[panSysWildfireVersion.0]` | `SNMP_AGENT` | `1h` | Currently installed WildFire content version. |
| HA local state | `pan.ha.state[panSysHAState.0]` | `SNMP_AGENT` | `1m` | Current high-availability local state (e.g., disabled, active, passive, active-primary, active-secondary, suspended, non-functional). |
| HA peer state | `pan.ha.peer.state[panSysHAPeerState.0]` | `SNMP_AGENT` | `1m` | Current peer high-availability state. |
| HA mode | `pan.ha.mode[panSysHAMode.0]` | `SNMP_AGENT` | `15m` | Current high-availability mode (disabled, active-passive, or active-active). |
| Panorama primary connection status | `pan.mgmt.panorama1[panMgmtPanoramaConnected.0]` | `SNMP_AGENT` | `5m` | Current connection status to primary Panorama server (connected / not-connected). |
| Panorama secondary connection status | `pan.mgmt.panorama2[panMgmtPanorama2Connected.0]` | `SNMP_AGENT` | `5m` | Current connection status to secondary Panorama server (connected / not-connected). |
| Session utilization | `pan.session.util[panSessionUtilization.0]` | `SNMP_AGENT` | `1m` | Session table utilization percentage (0-100%). |
| Maximum sessions supported | `pan.session.max[panSessionMax.0]` | `SNMP_AGENT` | `15m` | Total number of sessions supported by this firewall model. |
| Active sessions (total) | `pan.session.active[panSessionActive.0]` | `SNMP_AGENT` | `1m` | Total number of currently active sessions. |
| Active TCP sessions | `pan.session.active.tcp[panSessionActiveTcp.0]` | `SNMP_AGENT` | `1m` | Total number of currently active TCP sessions. |
| Active UDP sessions | `pan.session.active.udp[panSessionActiveUdp.0]` | `SNMP_AGENT` | `1m` | Total number of currently active UDP sessions. |
| Active ICMP sessions | `pan.session.active.icmp[panSessionActiveICMP.0]` | `SNMP_AGENT` | `1m` | Total number of currently active ICMP sessions. |
| Active SSL proxy sessions | `pan.session.active.ssl[panSessionActiveSslProxy.0]` | `SNMP_AGENT` | `1m` | Total number of currently active SSL proxy sessions. |
| SSL proxy session utilization | `pan.session.ssl.util[panSessionSslProxyUtilization.0]` | `SNMP_AGENT` | `1m` | SSL proxy session utilization percentage (0-100%). |
| GlobalProtect gateway utilization | `pan.gp.util[panGPGWUtilizationPct.0]` | `SNMP_AGENT` | `1m` | GlobalProtect gateway tunnel utilization percentage. |
| GlobalProtect gateway maximum tunnels | `pan.gp.tunnels.max[panGPGWUtilizationMaxTunnels.0]` | `SNMP_AGENT` | `15m` | Maximum number of GlobalProtect tunnels allowed on this gateway. |
| GlobalProtect gateway active tunnels | `pan.gp.tunnels.active[panGPGWUtilizationActiveTunnels.0]` | `SNMP_AGENT` | `1m` | Current number of active GlobalProtect tunnels. |
| Device incoming log rate | `pan.logging.rate.in[panDeviceIncomingLogRate.0]` | `SNMP_AGENT` | `1m` | Incoming log rate in logs/s on the device. |
| Device write log rate | `pan.logging.rate.write[panDeviceWriteLogRate.0]` | `SNMP_AGENT` | `1m` | Write log rate in logs/s on the device. |
| SNMP walk CPU | `system.cpu.walk` | `SNMP_AGENT` | `1m` | Master walk item for discovering and polling Management Plane & Dataplane CPUs. |
| Number of CPUs | `system.cpu.num` | `DEPENDENT` | `—` | Count of monitored CPU planes/cores discovered in HOST-RESOURCES-MIB::hrProcessorTable. |
| CPU utilization (average across planes) | `system.cpu.util.avg` | `CALCULATED` | `1m` | Average CPU utilization across all discovered Management Plane and Dataplane CPUs. |
| CPU utilization (peak across planes) | `system.cpu.util.max` | `CALCULATED` | `1m` | Peak CPU utilization across all discovered Management Plane and Dataplane CPUs. |
| SNMP walk storage and buffers | `vfs.storage.walk` | `SNMP_AGENT` | `2m` | Master walk item for memory, disk partitions, and dataplane packet buffers/descriptors. |
| SNMP walk network interfaces | `net.if.walk` | `SNMP_AGENT` | `1m` | Master walk item for 64-bit interface counters, statuses, speeds, errors, and discards. |
| SNMP walk virtual systems (VSYS) | `pan.vsys.walk` | `SNMP_AGENT` | `1m` | Master walk item for panVsysTable (per-VSYS sessions and CPS). |
| SNMP walk security zones CPS | `pan.zone.walk` | `SNMP_AGENT` | `1m` | Master walk item for panZoneTable (active TCP/UDP/Other IP CPS per security zone). |
| SNMP walk hardware sensors | `hw.sensor.walk` | `SNMP_AGENT` | `2m` | Master walk item for physical hardware temperature and fan sensors. Safely returns no sensor rows on VM-Series (e.g. VM-300) without causing unsupported items. |
| SNMP walk BGP peers *(disabled by default)* | `bgp.peer.walk` | `SNMP_AGENT` | `2m` | [Optional - Disabled by default] Enable this item and the 'BGP peers discovery' rule if BGP routing is used on this firewall. |
| SNMP traps (fallback) *(disabled by default)* | `snmptrap.fallback` | `SNMP_TRAP` | `—` | [Optional - Disabled by default] Collects all SNMP traps unmatched by specific snmptrap items. Enable if Zabbix SNMP trapper (snmptrapd) is configured. |
| SNMP traps (Palo Alto Enterprise) *(disabled by default)* | `snmptrap["1.3.6.1.4.1.25461"]` | `SNMP_TRAP` | `—` | [Optional - Disabled by default] Captures Palo Alto Networks enterprise traps (PAN-TRAPS). Enable if Zabbix SNMP trapper (snmptrapd) is configured. |

### Discovered item prototypes

| Discovery rule | Name | Key | Type |
| --- | --- | --- | --- |
| CPU discovery | CPU {#CPU.DESCR} (#{#SNMPINDEX}): Utilization | `system.cpu.util[hrProcessorLoad.{#SNMPINDEX}]` | `DEPENDENT` |
| CPU discovery | CPU {#CPU.DESCR} (#{#SNMPINDEX}): Status | `system.cpu.status[hrDeviceStatus.{#SNMPINDEX}]` | `DEPENDENT` |
| Memory & swap discovery | Memory [{#STORAGE.DESCR}]: Total | `vm.memory.total[hrStorageSize.{#SNMPINDEX}]` | `DEPENDENT` |
| Memory & swap discovery | Memory [{#STORAGE.DESCR}]: Used | `vm.memory.used[hrStorageUsed.{#SNMPINDEX}]` | `DEPENDENT` |
| Memory & swap discovery | Memory [{#STORAGE.DESCR}]: Utilization | `vm.memory.pused[{#SNMPINDEX}]` | `CALCULATED` |
| Disk storage discovery | Storage [{#STORAGE.DESCR}]: Total space | `vfs.storage.total[hrStorageSize.{#SNMPINDEX}]` | `DEPENDENT` |
| Disk storage discovery | Storage [{#STORAGE.DESCR}]: Used space | `vfs.storage.used[hrStorageUsed.{#SNMPINDEX}]` | `DEPENDENT` |
| Disk storage discovery | Storage [{#STORAGE.DESCR}]: Space utilization | `vfs.storage.pused[{#SNMPINDEX}]` | `CALCULATED` |
| Dataplane packet buffer discovery | Dataplane [{#STORAGE.DESCR}]: Total | `pan.buffer.total[hrStorageSize.{#SNMPINDEX}]` | `DEPENDENT` |
| Dataplane packet buffer discovery | Dataplane [{#STORAGE.DESCR}]: Used | `pan.buffer.used[hrStorageUsed.{#SNMPINDEX}]` | `DEPENDENT` |
| Dataplane packet buffer discovery | Dataplane [{#STORAGE.DESCR}]: Utilization | `pan.buffer.pused[{#SNMPINDEX}]` | `CALCULATED` |
| Network interfaces discovery | Interface {#IFNAME}({#IFALIAS}): Administrative status | `net.if.adminstatus[ifAdminStatus.{#SNMPINDEX}]` | `DEPENDENT` |
| Network interfaces discovery | Interface {#IFNAME}({#IFALIAS}): Operational status | `net.if.status[ifOperStatus.{#SNMPINDEX}]` | `DEPENDENT` |
| Network interfaces discovery | Interface {#IFNAME}({#IFALIAS}): Bits received | `net.if.in[ifHCInOctets.{#SNMPINDEX}]` | `DEPENDENT` |
| Network interfaces discovery | Interface {#IFNAME}({#IFALIAS}): Bits sent | `net.if.out[ifHCOutOctets.{#SNMPINDEX}]` | `DEPENDENT` |
| Network interfaces discovery | Interface {#IFNAME}({#IFALIAS}): Inbound packets with errors | `net.if.in.errors[ifInErrors.{#SNMPINDEX}]` | `DEPENDENT` |
| Network interfaces discovery | Interface {#IFNAME}({#IFALIAS}): Outbound packets with errors | `net.if.out.errors[ifOutErrors.{#SNMPINDEX}]` | `DEPENDENT` |
| Network interfaces discovery | Interface {#IFNAME}({#IFALIAS}): Inbound packets discarded | `net.if.in.discards[ifInDiscards.{#SNMPINDEX}]` | `DEPENDENT` |
| Network interfaces discovery | Interface {#IFNAME}({#IFALIAS}): Outbound packets discarded | `net.if.out.discards[ifOutDiscards.{#SNMPINDEX}]` | `DEPENDENT` |
| Network interfaces discovery | Interface {#IFNAME}({#IFALIAS}): Speed | `net.if.speed[ifHighSpeed.{#SNMPINDEX}]` | `DEPENDENT` |
| Network interfaces discovery | Interface {#IFNAME}({#IFALIAS}): Interface type | `net.if.type[ifType.{#SNMPINDEX}]` | `DEPENDENT` |
| Virtual system (VSYS) discovery | VSYS {#VSYS.NAME} (ID {#VSYS.ID}): Session utilization | `pan.vsys.session.util[panVsysSessionUtilizationPct.{#SNMPINDEX}]` | `DEPENDENT` |
| Virtual system (VSYS) discovery | VSYS {#VSYS.NAME} (ID {#VSYS.ID}): Active sessions | `pan.vsys.session.active[panVsysActiveSessions.{#SNMPINDEX}]` | `DEPENDENT` |
| Virtual system (VSYS) discovery | VSYS {#VSYS.NAME} (ID {#VSYS.ID}): Maximum sessions | `pan.vsys.session.max[panVsysMaxSessions.{#SNMPINDEX}]` | `DEPENDENT` |
| Virtual system (VSYS) discovery | VSYS {#VSYS.NAME} (ID {#VSYS.ID}): Active TCP CPS | `pan.vsys.cps.tcp[panVsysActiveTcpCps.{#SNMPINDEX}]` | `DEPENDENT` |
| Virtual system (VSYS) discovery | VSYS {#VSYS.NAME} (ID {#VSYS.ID}): Active UDP CPS | `pan.vsys.cps.udp[panVsysActiveUdpCps.{#SNMPINDEX}]` | `DEPENDENT` |
| Virtual system (VSYS) discovery | VSYS {#VSYS.NAME} (ID {#VSYS.ID}): Active Other IP CPS | `pan.vsys.cps.other[panVsysActiveOtherIpCps.{#SNMPINDEX}]` | `DEPENDENT` |
| Security zone CPS discovery | Zone {#ZONE.NAME}: Active TCP CPS | `pan.zone.cps.tcp[panZoneActiveTcpCps.{#SNMPINDEX}]` | `DEPENDENT` |
| Security zone CPS discovery | Zone {#ZONE.NAME}: Active UDP CPS | `pan.zone.cps.udp[panZoneActiveUdpCps.{#SNMPINDEX}]` | `DEPENDENT` |
| Security zone CPS discovery | Zone {#ZONE.NAME}: Active Other IP CPS | `pan.zone.cps.other[panZoneActiveOtherIpCps.{#SNMPINDEX}]` | `DEPENDENT` |
| Hardware temperature sensor discovery | Temperature [{#SENSOR.DESCR}]: Value | `sensor.temp.value[entPhySensorValue.{#SNMPINDEX}]` | `DEPENDENT` |
| Hardware temperature sensor discovery | Temperature [{#SENSOR.DESCR}]: Operational status | `sensor.temp.status[entPhySensorOperStatus.{#SNMPINDEX}]` | `DEPENDENT` |
| Hardware fan sensor discovery | Fan [{#SENSOR.DESCR}]: Speed | `sensor.fan.speed[entPhySensorValue.{#SNMPINDEX}]` | `DEPENDENT` |
| Hardware fan sensor discovery | Fan [{#SENSOR.DESCR}]: Operational status | `sensor.fan.status[entPhySensorOperStatus.{#SNMPINDEX}]` | `DEPENDENT` |
| BGP peers discovery | BGP Peer {#BGP.PEER.ADDR} (AS{#BGP.PEER.AS}): State | `bgp.peer.state[bgpPeerState.{#SNMPINDEX}]` | `DEPENDENT` |
| BGP peers discovery | BGP Peer {#BGP.PEER.ADDR} (AS{#BGP.PEER.AS}): Admin status | `bgp.peer.admin[bgpPeerAdminStatus.{#SNMPINDEX}]` | `DEPENDENT` |
| BGP peers discovery | BGP Peer {#BGP.PEER.ADDR} (AS{#BGP.PEER.AS}): Established uptime | `bgp.peer.uptime[bgpPeerFsmEstablishedTime.{#SNMPINDEX}]` | `DEPENDENT` |

## Triggers

| Name | Severity | Scope / Discovery | Description |
| --- | --- | --- | --- |
| Palo Alto: No SNMP data collection | `WARNING` | Static | SNMP is not available for polling. Please check device connectivity, firewall management profile, and SNMPv2c/v3 credentials. |
| Palo Alto: Unavailable by ICMP ping | `HIGH` | Static | Last three attempts returned timeout. Please check device connectivity. |
| Palo Alto: High ICMP ping loss | `WARNING` | Static | ICMP ping packet loss detected. |
| Palo Alto: High ICMP ping response time | `WARNING` | Static | Average ICMP response time is too high. |
| Palo Alto: System name has changed | `INFO` | Static | The name of the system has changed. Acknowledge to close the problem manually. |
| Palo Alto: Host has been restarted | `WARNING` | Static | Uptime is less than 10 minutes. |
| Palo Alto: PAN-OS version has changed | `INFO` | Static | Operating system version has changed. Acknowledge to close manually. |
| Palo Alto: Device has been replaced | `INFO` | Static | Device serial number has changed. Acknowledge to close manually. |
| Palo Alto: HA local state has changed | `AVERAGE` | Static | High Availability local state has changed (possible HA failover). Acknowledge to close manually. |
| Palo Alto: HA local state is not expected | `WARNING` | Static | Set {$PA.HA.CHECK}=1 on HA firewalls and set {$PA.HA.EXPECTED_STATE} to 'active' or 'passive' per node. Keep {$PA.HA.CHECK}=0 on standalone firewalls. |
| Palo Alto: HA local state is non-functional or suspended | `HIGH` | Static | Firewall High Availability state is non-functional or suspended. |
| Palo Alto: HA peer state has changed | `WARNING` | Static | High Availability peer state has changed. Acknowledge to close manually. |
| Palo Alto: Primary Panorama connection lost | `WARNING` | Static | Set {$PA.PANORAMA.CHECK}=1 on Panorama-managed firewalls to alert on Panorama disconnection. |
| Palo Alto: Session utilization is critically high | `HIGH` | Static | Firewall session table utilization has exceeded {$PA.SESSION.UTIL.CRIT}% for 5 minutes. |
| Palo Alto: Session utilization is high | `WARNING` | Static | Firewall session table utilization has exceeded {$PA.SESSION.UTIL.WARN}% for 5 minutes. |
| Palo Alto: SSL proxy utilization is high | `WARNING` | Static | SSL proxy session utilization exceeded {$PA.SSL.UTIL.WARN}% for 5 minutes. |
| Palo Alto: GlobalProtect gateway utilization is critically high | `HIGH` | Static | GlobalProtect gateway utilization exceeded {$PA.GP.UTIL.CRIT}% for 5 minutes. |
| Palo Alto: GlobalProtect gateway utilization is high | `WARNING` | Static | GlobalProtect gateway utilization exceeded {$PA.GP.UTIL.WARN}% for 5 minutes. |
| Palo Alto: Critical HA or Dataplane trap received *(disabled)* | `HIGH` | Static | A critical HA or Dataplane SNMP trap was received from Palo Alto Networks firewall. |
| Palo Alto: CPU {#CPU.DESCR} (#{#SNMPINDEX}): High utilization (critical) | `HIGH` | CPU discovery | CPU utilization has exceeded {$PA.CPU.UTIL.CRIT}% for 5 minutes. |
| Palo Alto: CPU {#CPU.DESCR} (#{#SNMPINDEX}): High utilization | `WARNING` | CPU discovery | CPU utilization has exceeded {$PA.CPU.UTIL.WARN}% for 5 minutes. |
| Palo Alto: CPU {#CPU.DESCR} (#{#SNMPINDEX}): Status is down | `HIGH` | CPU discovery | Processor operational status reported as down(5). |
| Palo Alto: Memory [{#STORAGE.DESCR}]: Critically high usage | `HIGH` | Memory & swap discovery | Memory/swap utilization exceeded critical threshold for 10 minutes. |
| Palo Alto: Memory [{#STORAGE.DESCR}]: High usage | `WARNING` | Memory & swap discovery | Memory/swap utilization exceeded warning threshold for 10 minutes. |
| Palo Alto: Storage [{#STORAGE.DESCR}]: Critically high usage | `HIGH` | Disk storage discovery | Storage/memory usage exceeded critical threshold for 10 minutes. |
| Palo Alto: Storage [{#STORAGE.DESCR}]: High usage | `WARNING` | Disk storage discovery | Storage/memory usage exceeded warning threshold for 10 minutes. |
| Palo Alto: Dataplane [{#STORAGE.DESCR}]: Critically high utilization | `HIGH` | Dataplane packet buffer discovery | Dataplane buffer/descriptor exhaustion can cause severe packet drops. |
| Palo Alto: Dataplane [{#STORAGE.DESCR}]: High utilization | `WARNING` | Dataplane packet buffer discovery | Dataplane buffer/descriptor utilization is elevated. |
| Palo Alto: Interface {#IFNAME}({#IFALIAS}): Link down | `AVERAGE` | Network interfaces discovery | Fires when an administratively up interface transitions to operationally down. Automatically suppressed on passive HA peers when {$PA.HA.SUPPRESS_IF_PASSIVE}=1. Override {$IFCONTROL:"{#IFNAME}"}=0 to mute specific interfaces. |
| Palo Alto: Interface {#IFNAME}({#IFALIAS}): High bandwidth usage | `WARNING` | Network interfaces discovery | Interface utilization is close to its maximum reported bandwidth. |
| Palo Alto: Interface {#IFNAME}({#IFALIAS}): High error rate | `WARNING` | Network interfaces discovery | High packet error rate detected on interface. |
| Palo Alto: VSYS {#VSYS.NAME}: High session utilization | `WARNING` | Virtual system (VSYS) discovery | Virtual system session utilization exceeded {$PA.VSYS.SESSION.UTIL.WARN}% for 5 minutes. |
| Palo Alto: Temperature [{#SENSOR.DESCR}]: Above critical threshold | `HIGH` | Hardware temperature sensor discovery | Hardware sensor temperature exceeded critical threshold. |
| Palo Alto: Temperature [{#SENSOR.DESCR}]: Above warning threshold | `WARNING` | Hardware temperature sensor discovery | Hardware sensor temperature exceeded warning threshold. |
| Palo Alto: Temperature [{#SENSOR.DESCR}]: Sensor status is not OK | `AVERAGE` | Hardware temperature sensor discovery | Temperature sensor operational status is not ok(1). |
| Palo Alto: Fan [{#SENSOR.DESCR}]: Speed is too low | `WARNING` | Hardware fan sensor discovery | Fan rotation speed dropped below minimum threshold. |
| Palo Alto: Fan [{#SENSOR.DESCR}]: Status is not OK | `HIGH` | Hardware fan sensor discovery | Fan operational status is not ok(1). |
| Palo Alto: BGP Peer {#BGP.PEER.ADDR} (AS{#BGP.PEER.AS}) is down | `AVERAGE` | BGP peers discovery | Administratively enabled BGP peer is not in Established(6) state. |

## Graphs & Dashboards

### Static graphs
- Palo Alto: Sessions overview
- Palo Alto: Session & SSL proxy utilization
- Palo Alto: GlobalProtect gateway tunnels
- Palo Alto: CPU utilization summary
- Palo Alto: Device logging rate
- Palo Alto: ICMP ping response time & loss

### Graph prototypes
- CPU {#CPU.DESCR} (#{#SNMPINDEX}): Utilization *(CPU discovery)*
- Memory [{#STORAGE.DESCR}]: Usage *(Memory & swap discovery)*
- Storage [{#STORAGE.DESCR}]: Usage *(Disk storage discovery)*
- Dataplane [{#STORAGE.DESCR}]: Utilization *(Dataplane packet buffer discovery)*
- Interface {#IFNAME}({#IFALIAS}): Network traffic *(Network interfaces discovery)*
- VSYS {#VSYS.NAME}: Active sessions *(Virtual system (VSYS) discovery)*
- VSYS {#VSYS.NAME}: Connections per second (CPS) *(Virtual system (VSYS) discovery)*
- Zone {#ZONE.NAME}: Connections per second (CPS) *(Security zone CPS discovery)*
- Temperature sensor [{#SENSOR.DESCR}]: Temperature *(Hardware temperature sensor discovery)*
- Fan [{#SENSOR.DESCR}]: Speed *(Hardware fan sensor discovery)*

### Template dashboards
- **Palo Alto NGFW: Overview** — Pages: Overview, Sessions & GlobalProtect, Content & High Availability
- **Palo Alto NGFW: Resources & Network** — Pages: CPU & Memory, Disk Storage & Dataplane Buffers, Network Interfaces, Zones & Hardware Sensors
