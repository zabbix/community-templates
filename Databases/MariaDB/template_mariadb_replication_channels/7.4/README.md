# MariaDB replication channels by Zabbix agent 2

Discover named and unnamed MariaDB replication channels with a single local query per minute. Each channel gets its own thread status, error numbers and delay measurements. A deliberately delayed replica alerts on **lag beyond its configured delay**.

This standalone template complements the MySQL plugin in Zabbix agent 2. It addresses the named-connection case in [ZBXNEXT-9978](https://support.zabbix.com/browse/ZBXNEXT-9978). The standard check queries the default connection. MariaDB returns the channel name when queried with [SHOW ALL REPLICAS STATUS](https://mariadb.com/docs/server/reference/sql-statements/administrative-sql-statements/show/show-replica-status).

## Requirements

- Zabbix 7.4 and Zabbix agent 2 with the built-in MySQL plugin. The template uses a passive agent item.
- A MariaDB replica with the fields returned by MariaDB 11.4, including `Connection_name`, `SQL_Delay`, `Slave_IO_Running` and `Slave_SQL_Running`. Use this template on replicas expected to have at least one channel. It does not monitor Galera WSREP membership.
- An existing local monitoring account with the [REPLICA MONITOR privilege](https://mariadb.com/docs/server/reference/sql-statements/account-management-sql-statements/grant). MariaDB also accepts the name `SLAVE MONITOR`. The template does not need replication administration privileges or access to application tables.

## Setup

1. Confirm that the monitoring account can run `SHOW ALL REPLICAS STATUS` over the intended database connection. A new connection may be needed after a global grant. Check the returned channel names locally. Keep the full output private.
2. Install [mariadb_replication_channels.sql](files/mariadb_replication_channels.sql) in the MySQL plugin's custom query directory. Keep the file and directory writable only by an administrator. The agent needs read access. Retain the configured directory if other named queries already use it.
3. Enable named queries in an included agent configuration file. Use the existing MySQL plugin settings if already configured. On Linux, an example for a new directory is

   ```ini
   Plugins.Mysql.CustomQueriesEnabled=true
   Plugins.Mysql.CustomQueriesPath=/etc/zabbix/mysql-queries.d
   ```

   Review all SQL files in the chosen directory before enabling them. Validate the configuration with `zabbix_agent2 -T`, then restart the agent to load the query.
4. Import [template_mariadb_replication_channels.yaml](template_mariadb_replication_channels.yaml). Set the connection macros on the host or reuse values inherited from an existing MySQL template. No template linkage is required.
5. Link **MariaDB replication channels by Zabbix agent 2** to the replica. Check the channel count in Latest data. Allow two polling cycles for the first prototype samples. Compare the discovered channels with the local query. There is no channel list to maintain.

Use [encrypted agent transport](https://www.zabbix.com/documentation/7.4/en/manual/encryption) and restrict the allowed pollers. The complete SQL result travels to the Zabbix server or proxy for preprocessing. It can contain database error text and connection metadata. The template keeps no master item history and extracts only channel names, numeric states, delays and error numbers. Avoid logging raw values during troubleshooting.

## Macros

| Macro | Purpose |
| --- | --- |
| `{$MYSQL.DSN}` | Local socket URI or configured MySQL plugin session name. |
| `{$MYSQL.USER}` | Monitoring user for a URI. Set to an empty value for a named session. |
| `{$MYSQL.PASSWORD}` | Use a secret text macro for a URI. Set to an empty value for a named session. |
| `{$MARIADB.REPL.EXCESS.MAX}` | Allowed additional lag in seconds. The default is 60. |

The template defines only the lag allowance. It leaves the three connection macros to the host or an existing template. A [named MySQL plugin session](https://github.com/zabbix/zabbix/blob/release/7.4/src/go/plugins/mysql/README.md) keeps the credentials on the agent.

## Interpreting the measurements

A successful query with no rows returns a channel count of zero. Failed queries and invalid replies produce no valid count. Discovery uses a stable identifier derived from the connection name, so two channels can share a source and a source change preserves history. Renaming a channel creates a new identity. The unnamed connection appears as `(default)`. Special characters in labels are escaped.

| Per-channel measurement | Meaning |
| --- | --- |
| State | Running, I/O stopped, SQL stopped, both unavailable, connecting, lag unavailable or missing. |
| I/O thread and SQL thread | Individual receiver and applier states. |
| Configured delay | Intentional delay from `SQL_Delay`, in seconds. |
| Reported lag | MariaDB's `Seconds_Behind_Master`. Unavailable readings are omitted. |
| Lag beyond configured delay | `max(0, reported lag - configured delay)` while both threads run and lag is known. |
| Last I/O and SQL error numbers | Diagnostic codes. They can persist after recovery. Error text is excluded. |

For example, a 600-second delay with a reported lag of 625 seconds yields 25 seconds of excess lag. A zero or unknown lag is not proof of fresh data. The template uses the status values reported by MariaDB and does not inject a heartbeat into the database.

Two graphs per channel show delay and excess lag, and the two thread states. Excess lag uses the right-hand scale.

## Alerts

- **Warning** when the instance produces no valid sample for five minutes.
- **High** after three consecutive recent polls with no configured channel.
- **High** when a channel remains unhealthy or disappears for three recent consecutive polls while at least one channel is still present. A newly failed connection is reported once per channel, even if both threads fail.
- **Warning** after five recent consecutive healthy polls above the extra lag allowance. Stopped threads and unknown lag do not count as zero lag.

Discovery refreshes when the inventory changes and at least once per hour. Lost resources are disabled after seven days and removed after thirty days. Review intentional removals and any overlapping alerts from other templates.

## Removal

Unlink the template according to the required history retention policy. Remove only its SQL file. Keep the custom query settings if any other check uses them. Validate the agent configuration before restarting the agent.
