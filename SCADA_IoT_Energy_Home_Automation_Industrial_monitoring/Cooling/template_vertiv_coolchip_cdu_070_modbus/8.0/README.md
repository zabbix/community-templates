# Vertiv CoolChip CDU 070 by Modbus

## Overview

This template monitors the liquid cooling unit **Vertiv CoolChip CDU 070 (liquid to air)** with the Modbus plugin of Zabbix agent 2. Such a unit circulates coolant through servers with direct liquid cooling, for example racks with GPUs, and gives the heat to the air of the room.

It collects:

- the mode of the unit, and its role in a group
- temperatures, pressures, flow, cooling power, speed of pumps and fans, runtimes
- the setpoints for temperature, differential pressure and flow
- all 52 alarms that the register table of the maker lists, each with a trigger of its own

The registers are read with three questions (one for each table). The template only reads, it never writes to the unit.

Author: Jathin (@Jathin04Jan)

## Requirements

- Zabbix 8.0
- Zabbix agent 2 on a machine that reaches the unit. The Modbus plugin is part of it. Zabbix server cannot read Modbus itself. The classic Zabbix agent has the key `modbus.get` too, but this template was not tested with it.
- One of these ways to the unit:
  - its RS-485 port at a serial port of that machine (Modbus RTU), or
  - a Modbus gateway between the RS-485 port and the network (Modbus TCP).

About Modbus over the Ethernet ports of the unit: the planning guide [1] describes Modbus only for the RS-485 port, and the data sheet [3] names "Modbus RTU (RS485) and TCP/IP". If your unit answers Modbus TCP on its own address, the template works with that too, but the guides do not say how to switch it on.

## Tested versions

**Tested with a simulated unit only, not with a real one.** The simulation answers with the register table of the guide, by Modbus TCP and by Modbus RTU over a virtual serial line. Tested with Zabbix 8.0.1 and Zabbix agent 2 8.0.1. Please report how it works with a real unit.

## Setup

1. At the touch screen of the unit, look up the Modbus address (setting P070, default 1) and the speed (P071, default 9600). The write access (P072) can stay off.
2. If you use a serial port, let the user of Zabbix agent 2 open it. On many systems this is the group `dialout`.
3. Test the way to the unit on the machine with the agent. This reads register 1, the mode; a running unit answers 5:
   ```
   zabbix_agent2 -t 'modbus.get[rtu:///dev/ttyUSB0:9600:8n1,1,4,0,1,uint16]'
   zabbix_agent2 -t 'modbus.get[tcp://192.0.2.10:502,1,4,0,1,uint16]'
   ```
   The guides give the speed, but not parity and stop bits. `8n1` is an example here.
4. Import the template and create a host for the unit. The address of its **agent interface** is the machine with Zabbix agent 2, not the unit.
5. Set `{$CDU070.MODBUS.ENDPOINT}` on the host, and `{$CDU070.MODBUS.SLAVE_ID}` if it is not 1.
6. Compare some values with the touch screen of the unit: mode, supply temperature T3, return temperature T4.

### Addresses

The tables of the maker count registers from 1. Modbus and Zabbix count addresses from 0, so register 1 has the address 0 [4]. The template reads every table as a whole, therefore a mistake by one normally gives the error "illegal data address". But if the unit or a gateway answers anyway, the values are wrong without an error: the return temperature stands where the supply temperature should be. That is why step 6 is important. If all values are off by one place, set `{$CDU070.MODBUS.BASE_ADDRESS}` to `1`.

## Macros used

| Macro | Default | Description |
|---|---|---|
| `{$CDU070.INTERVAL}` | `1m` | How often the registers and the alarm bits are read. |
| `{$CDU070.MODBUS.BASE_ADDRESS}` | `0` | The Modbus address of register 1. Zabbix counts from 0, the register tables of the maker from 1. Change it to 1 only if all values are off by one place. |
| `{$CDU070.MODBUS.ENDPOINT}` |  | Has to be set. Where the unit is, as Zabbix agent 2 wants it: rtu://<port>:<speed>:<data bits, parity, stop bits> or tcp://<address>:<port>. |
| `{$CDU070.MODBUS.SLAVE_ID}` | `1` | Setting P070 of the unit (1 to 243). If the unit is behind a gateway, the ID that the gateway expects. |
| `{$CDU070.NODATA.TIMEOUT}` | `5m` | The unit is reported as silent after this time without data. It has to be longer than two intervals. |

## Items

| Name | Key | Unit | Description |
|---|---|---|---|
| CoolChip CDU 070: Get alarm bits | `modbus.get[{$CDU070.MODBUS.ENDPOINT},{$CDU070.MODBUS.SLAVE_ID},2,{$CDU070.MODBUS.BASE_ADDRESS},53,bit]` |  | Reads all 53 discrete inputs with one question (function 02): the common alarm and the alarms A01 to A52. Table B.1 of the Application and Planning Guide SL-80015. |
| CoolChip CDU 070: Get input registers | `modbus.get[{$CDU070.MODBUS.ENDPOINT},{$CDU070.MODBUS.SLAVE_ID},4,{$CDU070.MODBUS.BASE_ADDRESS},33,uint16]` |  | Reads all 33 input registers with one question (function 04): state, temperatures, pressures, flow and runtimes. Table B.2 of the Application and Planning Guide SL-80015. |
| CoolChip CDU 070: Get setpoints | `modbus.get[{$CDU070.MODBUS.ENDPOINT},{$CDU070.MODBUS.SLAVE_ID},3,{$CDU070.MODBUS.BASE_ADDRESS},3,uint16]` |  | Reads the 3 holding registers with one question (function 03). This template only reads, it never writes to the unit. Table B.4 of the Application and Planning Guide SL-80015. |
| CoolChip CDU 070: Mode | `cdu070.mode` |  | Input register 1. What the unit is doing. 0 = not configured, 1 = shutdown by remote start/stop, 2 = shutdown by network, 3 = full manual control, 4 = standby, 5 = online (running), 6 = online (filling), 7 = filling, 8 = shutdown because of a fault, 9 = group standby. |
| CoolChip CDU 070: Group: Control mode | `cdu070.group.mode` |  | Input register 2. The role of the unit in a group. 0 = standalone, 1 = primary, 2 = secondary, 3 = independent because of a network fault. |
| CoolChip CDU 070: Pump 1 speed, in % | `cdu070.pump1.speed` | % | Input register 3. Usually one pump runs and the other is the spare, so 0 % alone is not a fault. |
| CoolChip CDU 070: Pump 2 speed, in % | `cdu070.pump2.speed` | % | Input register 4. Usually one pump runs and the other is the spare, so 0 % alone is not a fault. |
| CoolChip CDU 070: Fan speed, in % | `cdu070.fan.speed` | % | Input register 5. |
| CoolChip CDU 070: Cooling demand, in % | `cdu070.cooling.demand` | % | Input register 6. How much of its cooling the unit asks for. A value near 100 % for a long time means that there is no reserve. |
| CoolChip CDU 070: Air outlet temperature T1 | `cdu070.temp.air.outlet` | °C | Input register 7. |
| CoolChip CDU 070: Air inlet temperature T2 | `cdu070.temp.air.inlet` | °C | Input register 8. The unit gives the heat to this air. If it gets warmer, the fluid gets warmer too. |
| CoolChip CDU 070: Fluid supply temperature T3a | `cdu070.temp.supply.a` | °C | Input register 9. |
| CoolChip CDU 070: Fluid supply temperature T3b | `cdu070.temp.supply.b` | °C | Input register 10. |
| CoolChip CDU 070: Fluid supply temperature T3c | `cdu070.temp.supply.c` | °C | Input register 11. |
| CoolChip CDU 070: Fluid supply temperature T3 | `cdu070.temp.supply` | °C | Input register 12. The temperature of the fluid that goes to the IT equipment, and the most important value of the unit. |
| CoolChip CDU 070: Fluid return temperature T4 | `cdu070.temp.return` | °C | Input register 13. |
| CoolChip CDU 070: Fluid return pressure PS1a | `cdu070.pressure.return.a` | bar | Input register 14. |
| CoolChip CDU 070: Fluid return pressure PS1b | `cdu070.pressure.return.b` | bar | Input register 15. |
| CoolChip CDU 070: Fluid return pressure PS1 | `cdu070.pressure.return` | bar | Input register 16. A pressure that falls slowly can be the first sign of a leak. |
| CoolChip CDU 070: Fluid supply pressure PS2a | `cdu070.pressure.supply.a` | bar | Input register 17. |
| CoolChip CDU 070: Fluid supply pressure PS2b | `cdu070.pressure.supply.b` | bar | Input register 18. |
| CoolChip CDU 070: Fluid supply pressure PS2 | `cdu070.pressure.supply` | bar | Input register 19. |
| CoolChip CDU 070: Differential pressure (PS2 - PS1) | `cdu070.pressure.diff` | bar | Input register 20. |
| CoolChip CDU 070: Filter 1 outlet pressure PS3a | `cdu070.pressure.filter1.outlet` | bar | Input register 21. |
| CoolChip CDU 070: Filter 2 outlet pressure PS3b | `cdu070.pressure.filter2.outlet` | bar | Input register 22. |
| CoolChip CDU 070: Fluid inlet pressure PS4 | `cdu070.pressure.inlet` | bar | Input register 23. |
| CoolChip CDU 070: Filter 1 differential pressure (PS4 - PS3a) | `cdu070.pressure.filter1.diff` | bar | Input register 24. It rises when the filter gets dirty. |
| CoolChip CDU 070: Filter 2 differential pressure (PS4 - PS3b) | `cdu070.pressure.filter2.diff` | bar | Input register 25. It rises when the filter gets dirty. |
| CoolChip CDU 070: Fluid flow rate | `cdu070.flow` | l/min | Input register 26. The flow of the fluid through the IT equipment, in litres per minute. |
| CoolChip CDU 070: Cooling power | `cdu070.duty` | W | Input register 27. The heat that the unit takes out of the fluid ("secondary duty"). The unit reports it in steps of 1 kW. |
| CoolChip CDU 070: Pump 1 runtime | `cdu070.pump1.runtime` | s | Input register 28. The unit counts in hours. |
| CoolChip CDU 070: Pump 2 runtime | `cdu070.pump2.runtime` | s | Input register 29. The unit counts in hours. |
| CoolChip CDU 070: Controller uptime | `cdu070.uptime` | uptime | Input register 30. The unit counts in minutes, in a register of 16 bits. That is enough for 45 days, and the guide does not say what comes after. So there is no trigger for a restart. |
| CoolChip CDU 070: Group: Average differential pressure | `cdu070.group.pressure.diff` | bar | Input register 31. Only useful if the unit belongs to a group. |
| CoolChip CDU 070: Group: Total fluid flow rate | `cdu070.group.flow` | l/min | Input register 32. Only useful if the unit belongs to a group. |
| CoolChip CDU 070: Controller software version | `cdu070.version` |  | Input register 33. The format is x.yy. |
| CoolChip CDU 070: Setpoint: Fluid supply temperature | `cdu070.setpoint.temp` | °C | Holding register 1, setting P301 of the unit. |
| CoolChip CDU 070: Setpoint: Differential pressure | `cdu070.setpoint.pressure.diff` | bar | Holding register 2, setting P203 of the unit. |
| CoolChip CDU 070: Setpoint: Fluid flow rate | `cdu070.setpoint.flow` | l/min | Holding register 3, setting P202 of the unit. |
| CoolChip CDU 070: Alarm: Common alarm | `cdu070.alarm.common` |  | Discrete input 1. The unit sets it when any of its alarms is active. |
| CoolChip CDU 070: Alarms: Number of active alarms | `cdu070.alarm.count` |  | How many of the alarms A01 to A52 are active. |
| CoolChip CDU 070: Alarm: Alarm without a code | `cdu070.alarm.unlisted` |  | 1 if the common alarm is set and none of the alarms A01 to A52 is. This can happen if the software of the unit is newer than this template and knows more alarms. |

The keys of the first three items are the questions to the unit. All others take their value out of an answer.

And one item for each alarm, with the key `cdu070.alarm[<code>]`, for example `cdu070.alarm[a16]`. The discrete input is the number of the alarm plus 1, so A16 is input 17.

## Triggers

### State of the unit

| Name | Severity | Expression | Description |
|---|---|---|---|
| CoolChip CDU 070: Unit has shut down because of a fault | High | `last(/.../cdu070.mode)=8 and last(/.../cdu070.mode,#2)=8` | The unit does not cool any more, and it does not say why: no alarm that shuts it down is active, perhaps it was reset already. Look at the touch screen of the unit. The trigger waits for the second reading, so that an alarm that explains it comes first. Depends on: Unit has shut down: no fluid flow (A18), Fluid leak detected in the drip tray (A21), Unit has shut down: fluid pressure is too high (A23), Not enough fluid in the unit (A25), Illegal condition of the fluid sensor (A27), Fluid leak detected by the rope (A45). |
| CoolChip CDU 070: Unit does not run | Average | `last(/.../cdu070.mode)=0 or last(/.../cdu070.mode)=1 or last(/.../cdu070.mode)=2 or last(/.../cdu070.mode)=4` | The unit is in standby, was shut down from remote, or is not configured. The IT equipment behind it is not cooled by this unit. Standby within a group (mode 9) is not reported. If the unit is a spare that stands still on purpose, disable this trigger on the host. |
| CoolChip CDU 070: Unit is under full manual control | Warning | `last(/.../cdu070.mode)=3` | Somebody has taken over the control of the unit at its touch screen. It does not regulate itself now. |
| CoolChip CDU 070: Alarm that this template does not know | Average | `last(/.../cdu070.alarm.unlisted)=1` | The unit reports a common alarm, but none of the alarms A01 to A52. Look at its touch screen. |
| CoolChip CDU 070: No fluid flow although the unit is online | High | `min(/.../cdu070.mode,5m)=5 and max(/.../cdu070.mode,5m)=5 and max(/.../cdu070.flow,5m)=0` | For 5 minutes the unit has reported that it runs, and a flow of 0. Either the IT equipment is not cooled, or the flow sensor does not work. This is a check of its own, it does not need any alarm of the unit. Depends on: Flow sensor fault (A12), Unit has shut down: no fluid flow (A18). |
| CoolChip CDU 070: Unit does not answer | High | `nodata(/.../modbus.get[{$CDU070.MODBUS.ENDPOINT},{$CDU070.MODBUS.SLAVE_ID},4,{$CDU070.MODBUS.BASE_ADDRESS},33,uint16],{$CDU070.NODATA.TIMEOUT})=1 or nodata(/.../modbus.get[{$CDU070.MODBUS.ENDPOINT},{$CDU070.MODBUS.SLAVE_ID},2,{$CDU070.MODBUS.BASE_ADDRESS},53,bit],{$CDU070.NODATA.TIMEOUT})=1` | No registers or no alarm bits have been read for {$CDU070.NODATA.TIMEOUT}. All other values of this host are old, and its other triggers cannot see anything now. Check the power of the unit, the Modbus line or gateway, and Zabbix agent 2. |

### Alarms of the unit

Every trigger has the expression `last(/.../cdu070.alarm[<code>])=1`. The severity follows the classes in table 4.36 of the operation guide [2]: class 1 ("shutdown IT immediately") or an alarm that stops the unit = High, class 2 (urgent) = Average, class 3 (non-urgent) = Warning, class 4 (information) = Info. The guide calls its classes a suggestion, so change them if yours are different.

| Code | Discrete input | Name | Severity |
|---|---|---|---|
| A01 | 2 | Temperature sensor T1 (air outlet) fault | Info |
| A02 | 3 | Temperature sensor T2 (air inlet) fault | Info |
| A03 | 4 | Temperature sensor T3a (fluid supply) fault | Warning |
| A04 | 5 | Temperature sensor T3b (fluid supply) fault | Warning |
| A05 | 6 | Temperature sensor T3c (fluid supply) fault | Warning |
| A06 | 7 | Temperature sensor T4 (fluid return) fault | Warning |
| A07 | 8 | Pressure sensor PS1a (fluid return) fault | Warning |
| A08 | 9 | Pressure sensor PS1b (fluid return) fault | Average |
| A09 | 10 | Pressure sensor PS2a (fluid supply) fault | Average |
| A10 | 11 | Pressure sensor PS3a (filter 1 outlet) fault | Warning |
| A11 | 12 | Pressure sensor PS3b (filter 2 outlet) fault | Warning |
| A12 | 13 | Flow sensor fault | Info |
| A13 | 14 | microSD card fault | Warning |
| A14 | 15 | Reservoir tank needs fluid | Average |
| A15 | 16 | Reservoir tank is empty | Average |
| A16 | 17 | Pump 1 fault | Average |
| A17 | 18 | Pump 2 fault | Average |
| A18 | 19 | Unit has shut down: no fluid flow | High |
| A19 | 20 | Fluid temperature is too low | Average |
| A20 | 21 | Fluid temperature is too high | Average |
| A21 | 22 | Fluid leak detected in the drip tray | High |
| A22 | 23 | Fluid pressure is too high | Average |
| A23 | 24 | Unit has shut down: fluid pressure is too high | High |
| A24 | 25 | System pressure is too low | Average |
| A25 | 26 | Not enough fluid in the unit | High |
| A26 | 27 | Level sensor detects no fluid | Average |
| A27 | 28 | Illegal condition of the fluid sensor | High |
| A28 | 29 | Supply temperature sensor T3a differs | Average |
| A29 | 30 | Supply temperature sensor T3b differs | Average |
| A30 | 31 | Supply temperature sensor T3c differs | Average |
| A31 | 32 | No communication with the drive of pump 1 | Average |
| A32 | 33 | No communication with the drive of pump 2 | Average |
| A33 | 34 | Pump 1 low flow | Average |
| A34 | 35 | Pump 2 low flow | Average |
| A35 | 36 | Fan 1 fault | Average |
| A36 | 37 | Fan 2 fault | Average |
| A37 | 38 | Fan 3 fault | Average |
| A38 | 39 | Fan 4 fault | Average |
| A39 | 40 | Fan 5 fault | Average |
| A40 | 41 | Fan 6 fault | Average |
| A41 | 42 | Fan 7 fault | Average |
| A42 | 43 | Group control: network fault | Average |
| A43 | 44 | Group control: not enough units available | Average |
| A44 | 45 | Return pressure sensors PS1a and PS1b differ | Warning |
| A45 | 46 | Fluid leak detected by the rope | High |
| A46 | 47 | Filter 1 is dirty | Warning |
| A47 | 48 | Filter 2 is dirty | Warning |
| A48 | 49 | Power supply A: AC fault | Warning |
| A49 | 50 | Power supply B: AC fault | Warning |
| A50 | 51 | Pressure sensor PS2b (fluid supply) fault | Warning |
| A51 | 52 | Supply pressure sensors PS2a and PS2b differ | Warning |
| A52 | 53 | Pressure sensor PS4 (pump inlet) fault | Warning |

Some alarms stay active after the repair until somebody resets them at the unit (table 4.36, column "Latching"). The trigger stays open that long too.

## Good to know

- There is no trigger with a temperature limit of its own. The unit itself compares the supply temperature with its setpoint (alarms A19 and A20, by default 2 °C away), and limits that fit every site cannot be taken from the guides.
- Pumps, flow and cooling power have no limits either. How much is normal depends on the site and on the setpoints. Only a flow of exactly 0 while the unit is online is reported.
- One pump that stands still is normal: the pumps take turns, the other one is the spare.
- Old values stay visible in Zabbix when the unit is silent. The trigger "Unit does not answer" tells you that.
- If the unit answers "illegal data address", its software may have a shorter register table than the guide.

## Dashboard

"CoolChip CDU 070: Overview" shows mode, number of alarms, speed of pumps and fans, cooling demand, temperatures, flow, pressures and cooling power.

## References

1. Vertiv CoolChip CDU070 (Liquid to Air) Application and Planning Guide, SL-80015, appendix B "Modbus Register Tables": <https://www.vertiv.com/49002d/globalassets/shared/vertiv-coolchip-cdu-70-application-and-planning-guide-sl-80015.pdf>
2. Vertiv CoolChip CDU070 (Liquid to Air) Operation and Maintenance Guide, SL-80016, table 4.13 "Modbus RS485" and table 4.36 "Code Severity Classifications": <https://www.vertiv.com/49024b/globalassets/shared/vertiv-coolchip-cdu-70-operation-and-maintenance-guide-sl-80016.pdf>
3. Vertiv CoolChip CDU 70 data sheet, SL-71252: <https://www.vertiv.com/49fcf5/globalassets/shared/vertiv-coolchip-cdu-70-data-sheet-sl-71252.pdf>
4. MODBUS Application Protocol Specification V1.1b3, section 4.4: a register with the number X has the address X-1: <https://www.modbus.org/file/secure/modbusprotocolspecification.pdf>
5. Parameters of the key `modbus.get`: <https://www.zabbix.com/documentation/8.0/en/manual/appendix/items/modbus>
