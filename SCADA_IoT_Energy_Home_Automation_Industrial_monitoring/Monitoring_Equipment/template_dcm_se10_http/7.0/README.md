# DCM SE-10 by HTTP

Zabbix 7.0 template for the DCM SE-10 environment monitor.

It polls `http://<device-ip>/status.xml` with an HTTP agent master item and extracts each XML field with dependent items. It does not replace the existing DCM SE-10 SNMP templates.

Author: DCM / dpechman

## Setup

1. The SE-10 must answer `http://<device-ip>/status.xml` with a `<response>` root.
2. In **Data collection → Templates → Import**, import `template_dcm_se10_http.yaml`.
3. Create a host, set the agent interface IP to the device, and link **DCM SE-10 by HTTP**.
4. Confirm that **SE-10: Get XML data** (`se10.xml.get`) has data.

Override macros on the host if the path, scheme, timeout, proxy, or thresholds differ.

## How collection works

One HTTP GET runs every `{$SE10.INTERVAL}` (default 1 minute):

```
{$SE10.SCHEME}://{HOST.CONN}{$SE10.PATH}
```

Default: `http://<host interface IP>/status.xml`.

Dependent items parse the XML with `XMLPATH`. The device payload looks like:

```xml
<response>
  <temperature>22.78</temperature>
  <humidity>29.41</humidity>
  <sonde>----</sonde>
  <input1>0</input1>
  <input2>0</input2>
  <output1>0</output1>
  <output2>0</output2>
  <outputalarm>0</outputalarm>
  <dewpoint>3.98</dewpoint>
  <temperature_max>100.0</temperature_max>
  <temperature_min>0.0</temperature_min>
  <humidity_max>100.0</humidity_max>
  <humidity_min>0.0</humidity_min>
  <sonde_max>100.0</sonde_max>
  <sonde_min>0.0</sonde_min>
</response>
```

| XML field | Item key | Meaning |
|---|---|---|
| `temperature` | `se10.temperature` | Internal temperature, °C |
| `temperature_max` / `temperature_min` | `se10.temperature.max` / `se10.temperature.min` | Limits configured on the device |
| `humidity` | `se10.humidity` | Relative humidity, % |
| `humidity_max` / `humidity_min` | `se10.humidity.max` / `se10.humidity.min` | Limits configured on the device |
| `sonde` | `se10.sonde` | Optional external probe, °C |
| `sonde_max` / `sonde_min` | `se10.sonde.max` / `se10.sonde.min` | Probe limits configured on the device |
| `dewpoint` | `se10.dewpoint` | Dew point, °C |
| `input1` / `input2` | `se10.input1` / `se10.input2` | Digital inputs (`0` inactive, `1` active) |
| `output1` / `output2` | `se10.output1` / `se10.output2` | Digital outputs |
| `outputalarm` | `se10.outputalarm` | Device `outputalarm` field only |

When the optional probe is absent the device sends `----`. Preprocessing stores that as `-300`. Probe triggers require a reading above `-200`, so a missing probe does not raise a temperature alarm.

`outputalarm` is collected and triggered on its own. Temperature, humidity, probe, and digital-input triggers do not depend on it. Current firmware may use that field as a general alarm; later firmware can change that meaning without breaking the other triggers.

## Macros

Thresholds live in user macros, not in hardcoded numbers inside the trigger name. Change them on the template or on the host.

| Macro | Default | Used by |
|---|---|---|
| `{$SE10.SCHEME}` | `http` | HTTP URL |
| `{$SE10.PATH}` | `/status.xml` | HTTP URL |
| `{$SE10.INTERVAL}` | `1m` | Poll interval |
| `{$SE10.TIMEOUT}` | `10s` | HTTP timeout |
| `{$SE10.HTTP.PROXY}` | empty | Optional HTTP proxy |
| `{$SE10.TEMPERATURE.MAX.WARN}` | `25` | Local temperature high (Average) |
| `{$SE10.TEMPERATURE.MAX.CRIT}` | `30` | Local temperature critical (High) |
| `{$SE10.SONDE.MAX.WARN}` | `25` | External probe high (Average) |
| `{$SE10.SONDE.MAX.CRIT}` | `30` | External probe critical (High) |
| `{$SE10.HUMIDITY.MAX.WARN}` | `60` | Local humidity high (Average) |

## How triggers work

Example, local temperature critical:

```
min(/DCM SE-10 by HTTP/se10.temperature,5m)>{$SE10.TEMPERATURE.MAX.CRIT}
```

- `min(...,5m)` is the lowest sample in the last 5 minutes.
- The trigger fires only if **every** sample in those 5 minutes stayed above the macro.
- `{$SE10.TEMPERATURE.MAX.CRIT}` defaults to **30 °C**.
- The warning trigger uses `{$SE10.TEMPERATURE.MAX.WARN}` (**25 °C**).

A single spike above 30 °C does not open the problem. A value of exactly 25 or 30 does not fire, because the comparison is strictly greater than.

Device-limit triggers compare the reading with `temperature_max` / `temperature_min` (and the humidity/probe equivalents) reported by the SE-10 itself. Those also require the condition to hold for 5 minutes.

Digital inputs and `outputalarm` use `last(...)=1` and fire on the current sample.

| Trigger | Default condition | Severity |
|---|---|---|
| Failed to fetch XML status | no XML for 5 minutes | Warning |
| Temperature is high | > 25 °C for 5 minutes | Average |
| Temperature is critical | > 30 °C for 5 minutes | High |
| Temperature above/below device max/min | vs device-configured limits, 5 minutes | Warning |
| Humidity is high | > 60 % for 5 minutes | Average |
| Humidity above/below device max/min | vs device-configured limits, 5 minutes | Warning |
| External probe high / critical | > 25 / 30 °C for 5 minutes, probe present | Average / High |
| External probe above/below device max/min | vs device-configured limits, probe present | Warning |
| Digital input 1 / 2 is active | value `1` | Warning |
| Output alarm is active | `outputalarm=1` | Warning |

Host-level templates do not use Disaster severity.

## Where the reading appears in the alert

The trigger **name** is a fixed label, for example `SE-10: Temperature is critical`.

The measured value is in **Operational data**:

```
Value: {ITEM.LASTVALUE1}
```

That column is visible in **Monitoring → Problems**. The event name of the threshold triggers also includes the macro, for example `over {$SE10.TEMPERATURE.MAX.CRIT} °C for 5m`.

E-mail, script, or webhook notifications include the reading only if the media-type message contains `{EVENT.OPDATA}` or `{ITEM.LASTVALUE1}`. A message that uses only `{EVENT.NAME}` will not show the °C value.

## Graphs

Custom graphs are exported at the YAML root (`zabbix_export.graphs`), which is the Zabbix 7.0 layout:

- SE-10: Temperature
- SE-10: Humidity
- SE-10: External probe
- SE-10: Digital inputs

Numeric items also keep the built-in simple graph.

## Troubleshooting

- `se10.xml.get` unsupported or empty: check reachability from the Zabbix server/proxy, the host interface IP, `{$SE10.PATH}`, and that `/status.xml` returns HTTP 200 with a `<response>` root.
- Threshold triggers missing after an update: import with **Update existing** enabled.
- Trigger visible but no problem: the expression has not been true for 5 minutes, or the reading is not strictly above the macro.
