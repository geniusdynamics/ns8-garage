# ns8-garage

[Garage](https://garagehq.deuxfleurs.fr/) is an S3-compatible distributed object
store for self-hosted deployments. This module runs it on
[NethServer 8](https://github.com/NethServer/ns8-core), behind Traefik, with a
persistent metadata and data volume.

## Install

Instantiate the module with:

    add-module ghcr.io/geniusdynamics/garage:latest 1

The output of the command returns the instance name. Example:

    {"module_id": "garage1", "image_name": "garage", "image_url": "ghcr.io/geniusdynamics/garage:latest"}

## Configure

Let's assume the instance is named `garage1`.

    api-cli run configure-module --agent module/garage1 --data - <<EOF
    {
      "s3_host": "s3.garage.example.org",
      "web_enabled": true,
      "web_host": "garage.example.org",
      "http2https": true,
      "lets_encrypt": false
    }
    EOF

- `s3_host` (required): public host name of the S3 API.
- `web_enabled` / `web_host`: publish the Garage web admin UI (at `/ui/`) and
  the Admin API. Turn it off and the route is removed; the Admin API stays on
  the node's loopback for the CLI.
- `http2https`, `lets_encrypt`: as for every NS8 module; all routes share
  them.

### File hosting domains

`domains` is a list of `{domain, bucket}` pairs. Each domain serves its bucket
as a static website through Garage's web endpoint, with its own Traefik route:

    "domains": [{"domain": "files.example.org", "bucket": "tenant-a"}]

The bucket is created when it does not exist. Remove an entry and its route and
bucket alias are removed (the bucket and its data are kept). `index.html` is
served by default; set other documents, quotas or lifecycle rules, and create
S3 keys to upload files, in the Garage web admin at `https://<web_host>/ui/`.

On the first start the node is assigned to the cluster layout and the layout is
applied automatically (capacity = the data volume's size). Nothing else is
needed to get a working single node.

The Admin API token, needed to sign in to the web admin UI, is in
`state/secrets/admin_token`:

    runagent -m garage1 cat state/secrets/admin_token

The S3 endpoints are `https://<s3_host>` (path style) and
`https://<bucket>.<s3_host>` (virtual-host style, needs wildcard DNS and a
matching certificate).

## Metrics, tracing and the admin token

- **Prometheus metrics**: Garage's `/metrics` endpoint (Admin API port) is
  published as a target to the NS8 metrics module (`module/<id>/metrics_targets`,
  `metrics-target-changed` event), with the Admin API port also bound on the
  cluster VPN address so Prometheus can scrape it from any node. The metrics
  are cluster counters (no bucket or object data), so the endpoint does not
  require the token; the Admin API still does. The metrics module provisions
  the target, and Grafana can chart it.
- **Traces**: set `trace_sink` to your OpenTelemetry collector's OTLP gRPC
  address (e.g. `http://collector:4317`); Garage then exports its traces and
  Grafana can read them from the collector's backend (Tempo, Elasticsearch,
  ...). Empty disables tracing.
- **Admin token**: the web admin at `https://<web_host>/ui/` asks for the
  Admin API token. Show and copy it from the module's Status page, or read it
  with `runagent -m garage1 cat state/secrets/admin_token`.

## Storage

- `garage-meta`: metadata (LMDB), on the module's default storage.
- `garage-data`: object data. It is declared with
  `org.nethserver.volumes=garage-data`, so the NS8 UI offers to put it on an
  additional disk at install time.

## Get the configuration

    api-cli run get-configuration --agent module/garage1

## Uninstall

    remove-module --no-preserve garage1

## Update

    api-cli run update-module --data '{"module_url":"ghcr.io/geniusdynamics/garage:latest","instances":["garage1"],"force":true}'

## Backup and restore

Restic saves `state/garage.toml`, `state/secrets`, `volumes/garage-meta` and
`volumes/garage-data`. Before the backup, `module-dump-state` takes a metadata
snapshot (`garage meta snapshot --all`) inside the metadata volume, so a
consistent copy of the LMDB database is saved along with it. The data volume
can be very large: check the backup repository and schedule.

## Multi-node clustering over the WireGuard mesh (TODO)

Garage can replicate data across the NS8 nodes of a cluster, over the
WireGuard VPN mesh that already links them. This is **not implemented yet**:
the module runs one independent Garage node per instance. This section keeps
the design, so the work can be picked up.

### Done

- The design, validated against Garage v2.6.0 documentation and the real
  image:
  - Garage replication needs, on every node: the same `rpc_secret`, the same
    `replication_factor`, and a `[rpc_public_addr]`/`bootstrap_peers` entry
    pointing at the other nodes' VPN addresses.
  - Every node's VPN address is in Redis, `node/<NODE_ID>/vpn` field
    `ip_address` (10.5.4.0/24 by default).
  - `layout assign -z <zone> -c <capacity> <node-id>` and
    `layout apply --version <n>` work through `podman exec` on the
    shell-less image (that is what `bin/garage-layout` does on one node).
  - The RPC port (3901) can be published on the VPN address as well as
    loopback (verified with Podman).
  - `rpc_secret` is a hex string Garage accepts as a CLI argument
    (`--rpc-secret`), so it can be passed between instances without a shared
    file.

### Pending

1. **Shared cluster settings:** a `cluster/garage/config` Redis hash (RPC
   secret, replication factor), created once by the first instance, so every
   instance uses the same values. The RPC secret is then written to each
   instance's `state/secrets/rpc_secret`.
2. **Joining:** each instance registers `{node_id, vpn, zone, capacity}` in
   `cluster/garage/members/<id>`; `garage.toml` gets `bootstrap_peers` from the
   other members and `rpc_public_addr` set to its VPN address.
3. **Coordinated layout:** one instance at a time (a Redis lock) reads every
   member and assigns missing nodes before applying **one** layout version.
   The other instances must never apply a version themselves (see below).
4. **Replication factor setting** in the UI, propagated to the other
   instances through an event (`service-garage-cluster-changed`) that
   re-runs `configure-module` with their saved settings.
5. **Removing a node:** `destroy-module` unregisters the node, but its role
   stays in the layout until an administrator runs
   `garage layout remove <node-id> && garage layout apply`.
6. **Testing:** the QEMU CI is single-node. Multi-node needs a two-node
   cluster in the test (or a documented manual test) before this ships.

### Blockers and considerations

- **One layout writer only.** Garage warns that several `layout apply` calls
  for the same version make the cluster inconsistent: all layout changes must
  go to a single node, then one apply. Our current per-node
  `ExecStartPost` assignment must be replaced by the coordinator.
- **The RPC secret is shared by design.** It cannot be a per-instance file
  another instance's user cannot read. Putting it in a cluster-wide Redis key
  is the equivalent of the IdP `register-client` exchange; it is not a user
  password.
- **`replication_factor` must be equal on every node and ≤ the node count.**
  Changing it later is not supported by Garage without rebuilding the layout.
- **Zones matter:** each node in its own zone (`node-<id>`) is what lets
  Garage survive a node loss with replication factor 2 or 3.
- **Backups change:** each node holds a subset of the data. Save
  `garage-meta` from one healthy node (or all when `replication_factor` <
  node count); the same objects may otherwise be backed up once per replica.
- **Quorum:** with replication factor 3 a cluster needs a write quorum to
  accept writes; a 2-node cluster with replication factor 2 cannot lose a node
  for writes.
- **The single S3 host** (`s3_host`) points at one node. Any node can serve
  any request (the S3 gateway is stateless), so DNS round-robin or a load
  balancer across the nodes' S3 hosts is an operator choice.

## Debug

- Verify the environment variables:

      runagent -m garage1 env

- Become runagent for testing:

      runagent -m garage1

- Inspect the container and the CLI:

      podman ps
      podman exec garage-app /garage -c /etc/garage.toml status

## Testing

    ./test-module.sh <NODE_ADDR> ghcr.io/geniusdynamics/garage:latest

The tests are made using [Robot Framework](https://robotframework.org/).
