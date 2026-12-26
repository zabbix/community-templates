# BISECTRYZ VMS by HTTP

Monitoring of a [BISECTRYZ VMS](https://bisectryz.com) video surveillance server over its HTTPS API. No agent and no scripts on the server are needed.

The server measures the state of its cameras, storages and access controllers itself and names the reason of every problem. The template takes this state, so an alarm says what is wrong: `Camera [Entrance]: The camera does not accept the login or password`.

## Requirements

- Zabbix 7.0 or newer. Checked on 7.0.33 and 8.0.1.
- BISECTRYZ VMS 1.0 for Windows or Linux.
- Access from the Zabbix server or proxy to the port of the VMS server, 3344 by default.

## Setup

1. In BISECTRYZ VMS add a user, for example `zabbix`, and give it one role: **Site Health Viewers** («Моніторинг» in the Ukrainian interface). Such a user sees the state only. It gets no video, no archive and no settings, and cannot change anything.
2. Import `template_bisectryz_vms_http.yaml` into Zabbix.
3. Create a host, link the template to it and set the macros:

| Macro | Value |
|---|---|
| `{$BST.URL}` | Address with the port and without a slash at the end: `https://192.0.2.10:3344` |
| `{$BST.USER}` | The user from step 1, `zabbix` by default |
| `{$BST.PASSWORD}` | Its password, stored as a secret |

The first data comes within five minutes. To see it at once, open the item **Get data** and press **Execute now**.

If servers are joined in one site, add a host for each of them: every host shows its own server only.

### Other macros

| Macro | Default | Meaning |
|---|---|---|
| `{$BST.INTERVAL}` | `5m` | How often the data is read. Each reading is one sign-in in the audit log of the VMS server |
| `{$BST.TIMEOUT}` | `30s` | How long one reading may take |
| `{$BST.NODATA}` | `30m` | Time without data after which a problem is raised |
| `{$BST.TLS.VERIFY}` | `none` | Check of the certificate of the server: `none`, `peer` (the authority) or `full` (the authority and the name) |
| `{$BST.CAMERAS.OFFLINE.MAX}` | `50` | Share of cameras offline, in percent, above which one common problem replaces the problems of single cameras |
| `{$BST.CAMERA.MATCHES}`, `{$BST.CAMERA.NOT_MATCHES}` | `.*`, `CHANGE_IF_NEEDED` | Which cameras to discover, by name. The same pairs exist for `STORAGE`, `CONTROLLER` and `BRIDGE` |

### Certificate

A new VMS server has a self-signed certificate, so `{$BST.TLS.VERIFY}` is `none`: the connection is encrypted, but Zabbix does not check whom it talks to. Outside a trusted network install your own certificate on the server and set the macro to `full`. This check needs Zabbix 7.0.28 or newer; older versions ignore the macro.

## What is monitored

| Where | What |
|---|---|
| Server | Availability, state and problems, version, computer name, operating system, uptime, processor and memory of the computer and of the server itself |
| License | State, number of cameras, date of expiry |
| All cameras | Total, online, offline, recording, not recording but should, with warnings, with errors |
| Video | Stream from cameras, stream to clients, live and archive streams, connected clients |
| Each camera | State, problems, recording, frame rate and bitrate of the main stream, breaks in the last hour |
| Each storage | State, problems, capacity, free space, recording speed, depth of the archive in days, disk temperature |
| Each access controller | State, problems, doors, open door alarms |
| Each controller bridge | State, problems |

Availability is checked every minute without signing in. All other items come from one request.

The template has a dashboard with the pages Overview, Storages and Cameras.

## Triggers

| Trigger | Severity | When |
|---|---|---|
| The server does not answer | High | Three checks in a row without an answer |
| Nothing is recorded: there is no license | High | Recording is planned, but the license does not allow it |
| Many cameras are offline at once | High | More than `{$BST.CAMERAS.OFFLINE.MAX}`% of the cameras do not answer |
| Storage: error | High | The storage is not accessible, its disk is failing, recordings cannot be read |
| There is no storage switched on for recording | Average | Cameras are set to record and there is no storage, or all storages are switched off or serve as backup |
| The server does not connect all cameras | High | The server is short of memory or open files, and some cameras are not connected or recorded |
| The search by description does not work | Warning | The search engine does not run or what it finds cannot be kept |
| There is too little memory for the search by description | Warning | Less than 1 GiB of memory is free |
| The search by description does not keep up with the cameras | Warning | A camera is looked at less often than every 15 seconds for 5 minutes |
| There is no room for the search by description | Average | Less than 2 GiB is free on the disk with the data of the server |
| The search by description holds only a part of the archive | Warning | The room for the search is enough for fewer days than the archive keeps |
| The graphics card does not work in the search | Warning | The server has a suitable card without a driver or support for it, or the card failed |
| The analytics do not work on all cameras | Warning | They are switched on for more cameras than the server takes at once |
| Camera: error | Average | The camera is offline, refuses the login, or is not recorded though it should be |
| Access controller, controller bridge: error | Average | No connection, or the bridge does not work |
| Camera, storage, access controller, controller bridge: warning | Warning | The stream breaks, the frame rate is low, little space, a slow disk, a door alarm |
| The license is about to expire | Warning | 14 days or less are left |
| The processor is overloaded | Warning | Above 90% for two minutes |
| The memory is almost full | Warning | Above 80% for two minutes |
| The data is not collected | Warning | Two readings in a row failed; the name of the event has the reason |
| No data for a long time | Warning | Nothing came for `{$BST.NODATA}` |
| The state of the server is not known | Warning | The server answers, but its own monitoring does not |
| The version has changed, The computer was restarted | Information | Closed by hand or by themselves |

The reason of a camera, storage or controller problem is in the name of the event. The thresholds of processor, memory, license and camera problems belong to the VMS server, the same as in its own health monitoring.

## Troubleshooting

The item **Data collection error** has the reason in words:

- `Cannot sign in as "zabbix": Wrong password`: check `{$BST.USER}` and `{$BST.PASSWORD}`.
- `The user "zabbix" may not see the state of the server`: give it the role Site Health Viewers.
- `Cannot connect: …`: check `{$BST.URL}` and the firewall; with `{$BST.TLS.VERIFY}` on, check the certificate too.

## Author

Bisectryz LLC, https://bisectryz.com
