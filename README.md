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
