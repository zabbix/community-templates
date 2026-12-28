# Rittal LCP by SNMP

## Overview

This template monitors a **Rittal Liquid Cooling Package (LCP)**, a cooling unit between or beside the racks of a data center, by SNMP. It is for units that work with cold water and have a control unit of the CMC III family: LCP Rack and LCP Inline of the series 3311, 3313 and 3314.

It is **not** for the LCP DX (with refrigerant). That one has another SNMP card with other tables.

It collects:

- every measured value: air temperatures before and after the unit, water temperatures, water flow, valve, fans, cooling capacity
- every status that the unit reports about its parts: leakage sensor, water flow, fans, sensors, boards
- the state of the control unit and of the devices on its bus

Author: Jathin (@Jathin04Jan)

## How it works

The unit has one large table with all its variables (`cmcIIIVarTable`). The numbers and the names of the variables are not the same in every series: the temperature of the incoming water is "In-Temperature" in the manual of the 3311, "Water In" for the 3313, and "Coolant Supply" for the 3314. So this template has no fixed list. It reads the names, types, units and scales from the unit itself, and finds the values (type `value`) and the states (type `status`).

What is a warning and what is an alarm is decided by the unit, with the limits that are set in it. The triggers look at two things and open if one of them is bad: the quality that the unit gives to a status (`cmcIIIVarQuality`), and the code of the status itself.

All values are read with one SNMP walk per minute, the names with one per hour. A unit has some 100 to 400 variables. How long a real unit needs for that is not known; if it is too slow, raise `{$LCP.INTERVAL}`.

## Requirements

- Zabbix 8.0
- An LCP with SNMP v2c or v3 (recommended: v3 with authentication and encryption)

No MIB has to be installed on the Zabbix server.

## Tested versions

**Tested with simulated units only, not with a real one.** Two units were simulated after the MIB and the manuals, with different names and numbers of the variables, by SNMP v3 and v2c. Tested with Zabbix 8.0.1. Please report how it works with a real unit, and with which series and software version.

## Setup

1. Switch on SNMP in the web page of the LCP, and allow the address of your Zabbix server or proxy.
2. Test it from there. The first command shows the type of the unit (4 is an LCP), the second one the names of all its variables:
   ```
   snmpget -v2c -c <community> <address> 1.3.6.1.4.1.2606.7.2.8.0
   snmpwalk -v2c -c <community> <address> 1.3.6.1.4.1.2606.7.4.2.2.1.3
   ```
3. Import the template, create a host with an SNMP interface, and link the template.
4. After some minutes the variables have been discovered. Compare some values with the web page of the LCP.

After you used "Reorganize" in the web page, the variables have other numbers. Go to the item "Rittal LCP: Get names" then and choose "Execute now", otherwise values can stand under wrong names until the next discovery.

## Macros used

| Macro | Default | Description |
|---|---|---|
| `{$LCP.DISCOVERY.INTERVAL}` | `1h` | How often the list of devices and variables is read. |
| `{$LCP.INTERVAL}` | `1m` | How often the values are read. |
| `{$LCP.NODATA.TIMEOUT}` | `5m` | The unit is reported as silent after this time without data. It has to be longer than two intervals. |
| `{$LCP.STATUS.HIGH.MATCHES}` | `(?i)(leak\|flow)` | Alarms of parts with these names have the severity High, all others Average. |
| `{$LCP.STATUS.NAME.MATCHES}` | `.*` | Only the status of parts with these names is discovered. |
| `{$LCP.STATUS.NAME.NOT_MATCHES}` | `CHANGE_IF_NEEDED` | The status of parts with these names is not discovered. |
| `{$LCP.VALUE.NAME.MATCHES}` | `.*` | Only measured values with these names are discovered. |
| `{$LCP.VALUE.NAME.NOT_MATCHES}` | `CHANGE_IF_NEEDED` | Measured values with these names are not discovered. |

## Items

| Name | Key | Unit | Description |
|---|---|---|---|
| Rittal LCP: Get data | `rittal.lcp.data.walk` |  | Reads the state of the control unit, of its devices, and the value and quality of every variable with one SNMP walk. MIB: RITTAL-CMC-III-MIB: cmcIIIUnit, cmcIIIOverallDevStatus, cmcIIIDevStatus, cmcIIIVarValueInt, cmcIIIVarQuality. |
| Rittal LCP: Get names | `rittal.lcp.name.walk` |  | Reads what the variables are called, and their type, unit and scale. The numbers of the variables differ between the series of the LCP, so the template finds them by this list. MIB: RITTAL-CMC-III-MIB: cmcIIIDevName, cmcIIIVarName, cmcIIIVarType, cmcIIIVarUnit, cmcIIIVarDataType, cmcIIIVarScale. |
| Rittal LCP: Control unit: Status | `rittal.lcp.unit.status[cmcIIIUnitStatus.0]` |  | General state of the control unit itself, not of the cooling. 1 = ok, 2 = failed, 3 = overload (it draws too much current). |
| Rittal LCP: Control unit: Type | `rittal.lcp.unit.type[cmcIIIUnitType.0]` |  | An LCP answers with 4. Other CMC III devices have the same tables, but this template is not made for them. |
| Rittal LCP: Control unit: Firmware version | `rittal.lcp.unit.firmware[cmcIIIUnitFWRev.0]` |  | MIB: RITTAL-CMC-III-MIB::cmcIIIUnitFWRev |
| Rittal LCP: Control unit: Serial number | `rittal.lcp.unit.serial[cmcIIIUnitSerial.0]` |  | MIB: RITTAL-CMC-III-MIB::cmcIIIUnitSerial |
| Rittal LCP: Control unit: Uptime | `rittal.lcp.unit.uptime[cmcIIIUnitUpTime.0]` | uptime | How long the control unit has been running. It comes with every poll, so it also shows whether the unit still answers. |
| Rittal LCP: Overall status of all devices | `rittal.lcp.device.overall_status[cmcIIIOverallDevStatus.0]` |  | The worst state of all devices of the control unit, in its own words. It has no trigger: the triggers for each status say what it is. |
| Rittal LCP: Number of variables in alarm | `rittal.lcp.variable.alarm.count` |  | How many variables have the quality "alarm" (4 or 24). MIB: RITTAL-CMC-III-MIB::cmcIIIVarQuality |

## Triggers

| Name | Severity | Expression | Description |
|---|---|---|---|
| Rittal LCP: Control unit has failed | High | `last(/.../rittal.lcp.unit.status[cmcIIIUnitStatus.0])=2` | The control unit of the LCP reports that it has failed. It regulates the fans and the water valve, so the cooling can stop or run without control. |
| Rittal LCP: Control unit is overloaded | Average | `last(/.../rittal.lcp.unit.status[cmcIIIUnitStatus.0])=3` | The control unit draws too much current. Check the devices that are connected to its CAN bus. |
| Rittal LCP: Control unit has been restarted | Warning | `last(/.../rittal.lcp.unit.uptime[cmcIIIUnitUpTime.0])<10m` | The uptime of the control unit is less than 10 minutes. Depends on: Unit does not answer. |
| Rittal LCP: Unit does not answer | High | `nodata(/.../rittal.lcp.unit.uptime[cmcIIIUnitUpTime.0],{$LCP.NODATA.TIMEOUT})=1` | Nothing has been read from the unit for {$LCP.NODATA.TIMEOUT}. All other values of this host are old, and its other triggers cannot see anything now. Check the power and the network of the unit, and its SNMP settings. |

## Discovery rules

### Device discovery

`rittal.lcp.device.discovery`: Finds the devices of the control unit: the LCP itself and the sensors on its bus.

| Name | Key | Unit | Description |
|---|---|---|---|
| Rittal LCP: [{#SNMPINDEX} {#DEVNAME}]: Device status | `rittal.lcp.device.status[cmcIIIDevStatus.{#SNMPINDEX}]` |  | Whether the control unit sees this device on its bus. 1 = not available, 2 = OK, 3 = detected (confirmation required), 4 = lost (confirmation required), 5 = changed, 6 = error, 7 = firmware update pending, 8 = firmware update running. |

| Name | Severity | Expression | Description |
|---|---|---|---|
| Rittal LCP: [{#SNMPINDEX} {#DEVNAME}]: Device is lost or has an error | Average | `last(/.../rittal.lcp.device.status[cmcIIIDevStatus.{#SNMPINDEX}])=4 or last(/.../rittal.lcp.device.status[cmcIIIDevStatus.{#SNMPINDEX}])=6` | The control unit does not reach this device any more, or the device reports an error. Its values are old. After the repair, the change has to be confirmed at the unit. |
| Rittal LCP: [{#SNMPINDEX} {#DEVNAME}]: Device needs a confirmation | Warning | `last(/.../rittal.lcp.device.status[cmcIIIDevStatus.{#SNMPINDEX}])=3 or last(/.../rittal.lcp.device.status[cmcIIIDevStatus.{#SNMPINDEX}])=5` | The control unit has found a new or a changed device. Somebody has to confirm this at the unit. |

### Measured value discovery

`rittal.lcp.value.discovery`: Finds every measured value: temperatures of air and water, water flow, valve, fans, cooling capacity. They are found by the type in the table and not by number, because names and numbers differ between the series of the LCP.

| Name | Key | Unit | Description |
|---|---|---|---|
| Rittal LCP: [{#DEVINDEX} {#DEVNAME}]: {#VARNAME} | `rittal.lcp.value[cmcIIIVarValueInt.{#SNMPINDEX}]` | {#UNIT} | The measured value, with the unit (cmcIIIVarUnit) and the scale (cmcIIIVarScale) that the LCP gives for it. What it means is in the manual of the LCP, in the section about the monitoring tab. |

### Status discovery

`rittal.lcp.status.discovery`: Finds every status that the unit reports about its parts, for example leakage sensor, water flow, fans, and sensors.

| Name | Key | Unit | Description |
|---|---|---|---|
| Rittal LCP: [{#DEVINDEX} {#DEVNAME}]: {#VARPATH}: Status | `rittal.lcp.status[cmcIIIVarValueInt.{#SNMPINDEX}]` |  | The status in the words of the unit. The codes are those of cmcIIIMsgStatus: every status variable causes a message with this status. |
| Rittal LCP: [{#DEVINDEX} {#DEVNAME}]: {#VARPATH}: Quality | `rittal.lcp.quality[cmcIIIVarQuality.{#SNMPINDEX}]` |  | How the unit itself judges this status, by its own limits. 2 = ok, 3 = warning, 4 = alarm, 5 = info, 1 = undefined. 20 more (21 to 25) means the same, without a value. |

| Name | Severity | Expression | Description |
|---|---|---|---|
| Rittal LCP: [{#DEVINDEX} {#DEVNAME}]: {#VARPATH}: Alarm | Average | `last(/.../rittal.lcp.quality[cmcIIIVarQuality.{#SNMPINDEX}])=4 or last(/.../rittal.lcp.quality[cmcIIIVarQuality.{#SNMPINDEX}])=24 or count(/.../rittal.lcp.status[cmcIIIVarValueInt.{#SNMPINDEX}],#1,"regexp","^(3\|5\|7\|8\|21\|24\|25\|29)$")=1` | The unit reports an alarm for this part: a limit that is set in the unit has been passed, a sensor or module has failed or is lost, or a leak was found. Alarms about leaks and about the flow of the water have the severity High. The trigger looks at the quality and at the code of the status: 3 = error, 5 = alarm, 7 = too low, 8 = too high, 21 = lost, 24 and 25 = sensor cable broken or short, 29 = no power. |
| Rittal LCP: [{#DEVINDEX} {#DEVNAME}]: {#VARPATH}: Warning | Warning | `last(/.../rittal.lcp.quality[cmcIIIVarQuality.{#SNMPINDEX}])=3 or last(/.../rittal.lcp.quality[cmcIIIVarQuality.{#SNMPINDEX}])=23 or count(/.../rittal.lcp.status[cmcIIIVarValueInt.{#SNMPINDEX}],#1,"regexp","^(2\|6\|9\|22\|23\|31\|33)$")=1` | The unit reports a warning for this part. For a fan it means that the fan is slower than its limit. The trigger looks at the quality and at the code of the status: 2 = configuration has changed, 6 = high warning, 9 = low warning, 22 = detected, 23 = battery low, 31 = control board exchanged, 33 = warning. |

Alarms of parts that match `{$LCP.STATUS.HIGH.MATCHES}` (leaks and water flow) have the severity High, all others Average.

## Good to know

- There are no limits in the template. Set the limits for warnings and alarms in the unit, then the unit, its display and Zabbix say the same.
- The unit watches the lower limit of the water flow only while its valve is open by more than 90 % (manual of the series 3313, section 8.5.5).
- A fan that is too slow is a warning for the unit, not an alarm.
- Operating modes (automatic, manual, off) are not collected: the MIB does not say what their numbers mean.
- Old values stay visible in Zabbix when the unit is silent. The trigger "Unit does not answer" tells you that.
- The table also has sensors on the bus of the LCP, and the control unit itself. They are discovered in the same way. Use the macros for the names if that is too much.

## Dashboard

"Rittal LCP: Overview" shows the control unit, the number of variables in alarm, the state of all parts, temperatures, water flow, fans and cooling capacity.

## References

1. RITTAL-CMC-III-MIB, revision 2019-04-10, by Rittal. Rittal offers it for download with its CMC III products. A copy to read: <https://mibs.observium.org/mib/RITTAL-CMC-III-MIB/>
2. Rittal, "HowTo: Query the values of the CMC III by SNMP and MIB browser". It also shows how to download a list of all OIDs from your own unit: <https://www.rittal.de/downloads/rimatrix5/security/CMCIII/Howto_CMCIII_MIB_und_ServersCheck_MIB-Browser_en.pdf>
3. Rittal, manual of the LCP 3311 series, section 9.5 "Observation index tab": <https://www.rittal.com/imf/none/3_4723/3311560_Manual_EN>
4. Rittal, manual of the LCP 3313 series, section 8.5 "Monitoring index tab": <https://www.rittal.com/imf/none/3_8938>
5. Rittal, manual of the LCP 3314 series, section 8.5 "Monitoring index tab": <https://www.rittal.com/imf/none/3_10581/3314130_Manual_EN>

That the numbers of a status variable are the codes of `cmcIIIMsgStatus` follows from the MIB in two steps: "All status vars available in cmcIIIVarTable will cause a message in cmcIIIMsgTable" (`cmcIIINumberOfMsgs`), and `cmcIIIMsgVarIdx` is the "index of variable 'Status' in variable table generating this message".
