# Wazuh by HTTP

Monitors Wazuh Manager, Indexer and Dashboard in Zabbix 8.0. The API templates support the Wazuh 4.14 and 5.0 API layouts. The optional local templates cover Linux deployments of each major version.

The 8.0 edition builds on Rémi Piazza's 7.0 edition. The existing template UUIDs, items, item prototypes, discovery rules, graphs and dashboards are retained. The API scripts automatically select the manager endpoints by major version.

## Setup

1. Import [template_wazuh_by_http.yaml](template_wazuh_by_http.yaml). For an existing installation, enable updating existing objects and review the import preview. Keep any host-level monitoring settings that are still relevant.
2. Link **Wazuh by HTTP** for an all-in-one deployment. For a distributed deployment, link the individual component templates to their corresponding Zabbix hosts. Link the optional local manager template only where Agent 2 can see the manager processes and read the appropriate manager log.
3. Set separate read-only accounts for the Wazuh manager and indexer. Use secret host macros for their passwords. Verify that the collector can reach the manager API, indexer and dashboard on their configured ports.
4. Install the issuing CAs in the system trust store of the Zabbix server or proxy that executes the checks. For a container, this means the trust store inside the collector's container. Use a DNS name or IP address present in each service certificate.

| Component | Host macros |
| --- | --- |
| Manager | `{$WAZUH.API.HOST}` optionally overrides the interface address, `{$WAZUH.API.PORT}` defaults to 55000, and `{$WAZUH.API.USER}` and `{$WAZUH.API.PASSWORD}` are the API account. `{$WAZUH.API.NODE}` optionally names a specific Wazuh 5 node. |
| Indexer | `{$WAZUH.INDEXER.HOST}` optionally overrides the interface address, `{$WAZUH.INDEXER.PORT}` defaults to 9200, and `{$WAZUH.INDEXER.USER}` and `{$WAZUH.INDEXER.PASSWORD}` are the OpenSearch account. |
| Dashboard | The address comes from `{HOST.CONN}`. `{$WAZUH.DASHBOARD.PORT}` defaults to 443. `{$WAZUH.DASHBOARD.PATH}` and `{$WAZUH.DASHBOARD.STATUS.PATH}` default to `/app/login` and `/api/status`. Set both paths if the deployment uses a base path. |

All remote checks use HTTPS with certificate-chain and hostname verification. The corresponding 7.0 scheme macros are obsolete for this edition. The manager and indexer use the collector's system trust store through the Zabbix JavaScript HTTP client. The dashboard HTTP Agent also supports the collector's `SSLCALocation` setting. An all-in-one installation with separate service certificates can use the dashboard DNS name on the host interface and the respective manager and indexer DNS names in their host macros. [Zabbix JavaScript HTTP client](https://www.zabbix.com/documentation/8.0/en/manual/config/items/preprocessing/javascript/javascript_objects#httprequest) · [Zabbix HTTP Agent](https://www.zabbix.com/documentation/8.0/en/manual/config/items/itemtypes/http)

### Monitoring accounts

- **Manager** — Start with a dedicated Wazuh read-only account. Check access to API version, agents, cluster status and nodes, manager readiness, validation and daemon stats. The 5.x agent listener TLS endpoint also needs read access. When listener metadata is outside this account's scope, set `{$WAZUH.API.REMOTED.TLS.MONITOR}` to `0`. This setting controls collection of listener metadata. The collector continues to verify the API connection. [Wazuh API use cases](https://documentation.wazuh.com/current/user-manual/api/use-cases.html) · [Wazuh 5.0 OpenAPI specification](https://github.com/wazuh/wazuh/blob/v5.0.0/api/api/spec/spec.yaml)
- **Indexer** — Use a dedicated account with the OpenSearch `cluster_monitor` action group. The queries are limited to cluster health and node statistics. [OpenSearch default action groups](https://docs.opensearch.org/latest/security/access-control/default-action-groups/) · [OpenSearch Nodes Stats API](https://docs.opensearch.org/latest/api-reference/nodes-apis/nodes-stats/)
- **Dashboard** — The login page and the optional service state require endpoints reachable from the collector. The service-state item expects a JSON response from `/api/status`. If that route requires authentication, its status item will report an error while the login check continues.

## Checks

| Template | Coverage |
| --- | --- |
| Wazuh Manager by HTTP | API availability and version, local daemon discovery, readiness on Wazuh 5, configuration validation, cluster state and node count, agent counts and per-agent status, version and last keepalive. |
| Wazuh Manager by HTTP, Wazuh 5 telemetry | Engine throughput, dropped events and queue pressure, legacy agent traffic and sessions, HTTPS agent requests rejected by backpressure or authentication, enrollment rate, stateful request latency, vulnerability detector state and last successful update, vulnerability scans blocked by indexer availability, agent listener certificate expiry and chain health. |
| Wazuh Indexer by HTTP | Cluster status and node counts, active and unassigned shards, pending tasks, maximum task wait and in-flight fetches. Per-node discovery covers heap, CPU, space, file descriptors, search and write queues and rejection rates, and parent circuit-breaker trips. |
| Wazuh Dashboard by HTTP | Login-page HTTP status and overall service state when the status API exposes it. |
| Wazuh Manager by Zabbix agent | Existing Wazuh 4.x process counts, Filebeat, alerts file freshness and log errors. |
| Wazuh 5 Manager by Zabbix agent | Active process checks for analysisd and remoted and error log monitoring using the Wazuh 5 manager path. Wazuh 5 forwards events using its indexer connector. Use engine flow and queue metrics to monitor processing. |

In Wazuh 5, the cluster API reports whether the cluster is running. Set `{$WAZUH.CLUSTER.ENABLED}` to `1` for clustered deployments that should alert when the cluster daemon stops and set `{$WAZUH.CLUSTER.NODES.MIN}` to the expected minimum node count. Use `0` for standalone. In `auto`, the template records an enabled state when the API reports the cluster running. The 4.x group configuration sync counter remains available for managers that expose it. [Wazuh 5.0 release notes](https://documentation.wazuh.com/current/release-notes/release-5-0-0.html)

For Wazuh 5, set `{$WAZUH.API.NODE}` on separate monitoring hosts to monitor particular workers through the main API. Configure component templates individually if more than one worker needs its own readiness and agent listener metrics.

## Validation

Fresh import and upgrade of an existing 7.0 template and linked host were tested on Zabbix 8.0.0. Script cases use fixtures from the Wazuh 5.0 OpenAPI specification and representative Wazuh 4.14 responses. Live data collection on a Wazuh deployment still needs validation.

## License

MIT
