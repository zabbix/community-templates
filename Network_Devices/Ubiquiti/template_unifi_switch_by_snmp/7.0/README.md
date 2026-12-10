# Ubiquiti Unifi USW SNMPv3

## Overview

SNMP template for UniFi switches, modeled on the Cisco interface-discovery templates. It discovers Ethernet interfaces through IF-MIB and collects traffic rates, errors, discards, administrative and operational status, and link speed. It also collects the device description, name, uptime, and interface count.

The template uses standard numeric SNMP OIDs, IF-MIB, and EtherLike-MIB. With automatic host inventory, it maps system name and description to their matching inventory fields. The system name item uses a 15-minute base interval, a 50-second flexible interval, and a 12-hour unchanged-value heartbeat. Interface item names prefer `ifAlias` and include `ifName` as the fallback/port identifier. Interface and EtherLike-MIB availability can vary by model and firmware. It does not include model-specific PoE power or temperature sensors.

## Requirements

- Zabbix 7.0 or later
- SNMP enabled on the switch and reachable from the Zabbix server or proxy
- IF-MIB support, including 64-bit traffic counters (`ifHCInOctets` and `ifHCOutOctets`)
- A configured SNMP interface on the Zabbix host

## SNMPv3 configuration

### UniFi controller

In the UniFi controller, open **Settings > Services > SNMP v3**, enable SNMPv3, and set the username and password.

### Zabbix

Set the connection macros under the switch template's **Macros** tab. The exported template leaves authentication values blank so credentials are not stored in the repository:

|Macro|Value|
|-----|-----|
|`{$SNMP_PORT}`|SNMP port (default `161`; reference this macro in the host SNMP interface's port field)|
|`{$SNMP_USERNAME}`|SNMPv3 security name set in the controller|
|`{$SNMP_AUTHPASS}`|SNMPv3 authentication passphrase set in the controller|
|`{$SNMP_PRIVPASS}`|SNMPv3 privacy passphrase set in the controller|

For every host linked to this template, set its SNMP interface to use these macros. Zabbix resolves the template macros for each linked host, so changing the values on the template updates all those instances. The passphrase macros use secret-text values in Zabbix:

|SNMP interface field|Value|
|--------------------|-----|
|SNMP version|SNMPv3|
|Security name|`{$SNMP_USERNAME}`|
|Security level|Match the switch configuration (commonly `authPriv`)|
|Authentication protocol|Match the switch configuration (commonly SHA1)|
|Authentication passphrase|`{$SNMP_AUTHPASS}`|
|Privacy protocol|Match the switch configuration (commonly AES128)|
|Privacy passphrase|`{$SNMP_PRIVPASS}`|

Leave the context name empty unless configured on the switch. Store passphrases as secret-text macros. The template contains no credential values. SNMPv2c can also be used by configuring the host interface for SNMPv2c instead.

## Setup

1. Import `template_unifi_switch_by_snmp.yaml`.
2. Create or open the UniFi switch host and add an SNMP interface.
3. Configure the interface for SNMPv3, use the template macro references, and match the controller's security settings.
4. Set the host's inventory mode to **Automatic**.
5. Link the `Ubiquiti Unifi USW SNMPv3` template to the host.
6. Wait for the first poll and the hourly interface discovery.
7. Review the discovered port items in **Monitoring > Latest data**.

## Interface discovery and items

The discovery rule filters for `ifType=6` (Ethernet). Each discovered interface receives:

- The port alias from `ifAlias`, with the port name from `ifName` retained as fallback
- An `interface` tag containing `ifName` and a `description` tag containing `ifAlias`
- Inbound and outbound traffic in bits per second
- Inbound and outbound packet-error and discard rates
- Administrative status and operational status
- Link speed
- A traffic graph
- A link-down trigger when an administratively enabled interface transitions from up to down

Set `{$IFCONTROL:"<interface name>"}` to `0` on a host to disable the link-down trigger for a specific interface.

The template reads `sysName.0` and `sysDescr.0`. The tested UniFi Switch 16 POE-150W exposes no populated standard Power-Ethernet-MIB table, so per-port PoE power consumption is not available through that SNMP interface.
