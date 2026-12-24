# Nano node by HTTP

## Overview

Monitors a [Nano (XNO)](https://nano.org) node through its JSON RPC, without an agent or external scripts: ledger size and growth, unchecked and uncemented blocks, peers and the node version.

Only the read-only RPC actions `block_count`, `version` and `peers` are called.

## Requirements

Zabbix version: 7.0 and higher.

A [Nano node](https://github.com/nanocurrency/nano-node) with RPC enabled (`rpc.enable = true` in `config-node.toml`; the RPC listens on port 7076).

## Tested versions

Tested on Zabbix 7.0.33 (official Docker images) against Nano node V28.2 on the live network, through the public RPC `https://node.somenano.com/proxy`.

## Setup

1. Import `template_nano_node_by_http.yaml`.
2. Link `Nano node by HTTP` to a host. No agent interface is required.
3. Set `{$NANO.RPC.URL}` on the host if the RPC is not at `http://localhost:7076` as seen from the Zabbix server or proxy.

Keep the node's RPC port reachable only from the Zabbix server or proxy: the RPC also has actions that are not read-only.

## Macros used

|Name|Description|Default|
|----|-----------|-------|
|{$NANO.BACKLOG.PERIOD}|How long a backlog must last before the unchecked or uncemented trigger fires.|`30m`|
|{$NANO.HTTP.PROXY}|HTTP proxy for RPC requests, if needed.||
|{$NANO.INTERVAL}|How often block count and peers are read.|`1m`|
|{$NANO.LEDGER.STALL.PERIOD}|The ledger must grow at least once within this period.|`30m`|
|{$NANO.NODATA.TIMEOUT}|No block count for this long raises a problem.|`10m`|
|{$NANO.PEERS.MIN}|Minimum number of peers.|`10`|
|{$NANO.PEERS.PERIOD}|How long the peer count must stay low before the trigger fires.|`15m`|
|{$NANO.RPC.URL}|RPC address of the node.|`http://localhost:7076`|
|{$NANO.UNCEMENTED.MAX}|Highest normal number of uncemented blocks.|`10000`|
|{$NANO.UNCHECKED.MAX}|Highest normal number of unchecked blocks.|`10000`|

## Items

|Name|Description|Type|Key|
|----|-----------|----|---|
|Nano: Get block count|Raw answer of the `block_count` RPC action.|HTTP agent|nano.block_count.get|
|Nano: Blocks in ledger|Number of blocks in the local ledger.|Dependent|nano.blocks.count|
|Nano: Blocks per second|Rate at which the ledger grows.|Dependent|nano.blocks.rate|
|Nano: Cemented blocks|Number of confirmed (cemented) blocks.|Dependent|nano.blocks.cemented|
|Nano: Uncemented blocks|Blocks not confirmed yet (count minus cemented).|Dependent|nano.blocks.uncemented|
|Nano: Unchecked blocks|Blocks received whose dependencies are not in the ledger yet.|Dependent|nano.blocks.unchecked|
|Nano: Get version|Raw answer of the `version` RPC action.|HTTP agent|nano.version.get|
|Nano: Node version|Node vendor and version, for example `Nano V28.2`.|Dependent|nano.version|
|Nano: Protocol version|Network protocol version spoken by the node.|Dependent|nano.protocol_version|
|Nano: Network|Network the node is on: live, beta or test.|Dependent|nano.network|
|Nano: Get peers|Raw answer of the `peers` RPC action.|HTTP agent|nano.peers.get|
|Nano: Peers|Number of peers the node is connected to.|Dependent|nano.peers.count|

## Triggers

|Name|Description|Expression|Priority|
|----|-----------|----------|--------|
|Nano: Node RPC does not answer|No block count for `{$NANO.NODATA.TIMEOUT}`: the node is down, RPC is disabled, or the URL is wrong.|`nodata(/Nano node by HTTP/nano.blocks.count,{$NANO.NODATA.TIMEOUT})=1`|High|
|Nano: Ledger has not grown for {$NANO.LEDGER.STALL.PERIOD}|The block count did not move: the node is not receiving blocks. Depends on the trigger above.|`(max(/Nano node by HTTP/nano.blocks.count,{$NANO.LEDGER.STALL.PERIOD})-min(/Nano node by HTTP/nano.blocks.count,{$NANO.LEDGER.STALL.PERIOD}))=0`|Warning|
|Nano: Confirmation backlog above {$NANO.UNCEMENTED.MAX} for {$NANO.BACKLOG.PERIOD}|The node is behind in confirming blocks. Expected while it bootstraps.|`min(/Nano node by HTTP/nano.blocks.uncemented,{$NANO.BACKLOG.PERIOD})>{$NANO.UNCEMENTED.MAX}`|Warning|
|Nano: Unchecked blocks above {$NANO.UNCHECKED.MAX} for {$NANO.BACKLOG.PERIOD}|Many blocks are waiting for their dependencies. Expected while the node bootstraps.|`min(/Nano node by HTTP/nano.blocks.unchecked,{$NANO.BACKLOG.PERIOD})>{$NANO.UNCHECKED.MAX}`|Warning|
|Nano: Node version has changed|The node was upgraded or downgraded.|`last(/Nano node by HTTP/nano.version,#1)<>last(/Nano node by HTTP/nano.version,#2) and length(last(/Nano node by HTTP/nano.version))>0`|Info|
|Nano: Fewer than {$NANO.PEERS.MIN} peers for {$NANO.PEERS.PERIOD}|The node has few connections. Check that port 7075/TCP is reachable from outside.|`max(/Nano node by HTTP/nano.peers.count,{$NANO.PEERS.PERIOD})<{$NANO.PEERS.MIN}`|Average|

## Feedback

Please report any issues with the template in this repository.
