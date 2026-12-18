# SNMP Blockbit NGFW Devices (Zabbix 7.4)

## Overview

Blockbit NGFW Services, Connection num, Sessions num, CPU%, RAM%, Disk (Total and Used), Interface data (link and speed), Throughput TX + RX, Temperature.

This folder contains three templates:

- **Blockbit NGFW by SNMP** — main device template (`template_blockbit_ngfw_snmp_templates_zabbix_7_4.yaml`).
- **Blockbit NGFW HA by SNMP** — HA cluster monitoring (`template_blockbit_ngfw_snmp_template_cluster_monitoring_7_4.yaml`).
- **Blockbit NGFW VPN IPSec by SNMP** — IPSec VPN tunnels (`template_blockbit_ngfw_snmp_template_ipsec_monitoring_7_4.yaml`).

## Author

Acélio Carvalho

## Discovery rules

|Name|Description|Type|
|----|-----------|----|
|CPU Temperature| <p>Discover CPU temperature entities in Blockbit Sensors</p>|`SNMP agent`|
|Network Interfaces|<p>Discovering interfaces from IF-MIB.</p>|`SNMP agent`|
|Block devices|<p>Block devices are discovered from UCD-DISKIO-MIB::diskIOTable</p>|`SNMP agent`|
|Mounted filesytem|<p>HOST-RESOURCES-MIB::hrStorage discovery with storage filter</p>|`SNMP agent`|
|CPU|<p>This discovery will create set of per core CPU metrics from UCD-SNMP-MIB, using {#CPU.COUNT} in preprocessing. That's the only reason why LLD is used.</p>|`SNMP agent`|
