<!-- Copyright 2026 Cloudera, Inc.

     Licensed under the Apache License, Version 2.0 (the "License");
     you may not use this file except in compliance with the License.
     You may obtain a copy of the License at

         https://www.apache.org/licenses/LICENSE-2.0

     Unless required by applicable law or agreed to in writing, software
     distributed under the License is distributed on an "AS IS" BASIS,
     WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
     See the License for the specific language governing permissions and
     limitations under the License. -->

# Single-Node Cluster (Non-Secured)

A lightweight alternative to the 10-node deployment: **one EC2 instance** runs PostgreSQL, Cloudera Manager, the Cloudera Management Service, and every cluster role.

!!! warning "Testing only"
    This topology skips all security setup. There is no FreeIPA, Kerberos, LDAP, TLS/AutoTLS, reverse proxy, Ranger, or Knox. Cloudera Manager and the service UIs are served over plain HTTP. Access is limited only by the AWS security group, which allows the CIDRs in `ingress_cidr` (by default, your current public IP). Do not load real data into it.

## What It Creates

- A dedicated VPC with a single public subnet (no NAT gateway)
- A security group allowing all traffic from `ingress_cidr`
- One RHEL 9 instance (default `r5a.2xlarge`, 500 GB root volume) with an Elastic IP
- A cluster named `single-node-cluster` with:
    - ZooKeeper, HDFS (replication factor 1), YARN, Tez
    - Hive Metastore and HiveServer2 (Hive on Tez)
    - Kafka (KRaft, internal topics at replication factor 1), Schema Registry, and Streams Messaging Manager (SMM)
    - HBase (Master, RegionServer, and REST server)
    - Impala, Hue (Data Explorer), and Flink (Cloudera Streaming Analytics, without SQL Stream Builder), with the Apache Fluss connector
    - Optionally, an Apache Fluss server (coordinator and tablet server), off by default

Every service that needs a database (Cloudera Manager, Hive Metastore, Hue, Schema Registry, SMM) uses the same local PostgreSQL instance, without TLS. Hue's PostgreSQL driver (`psycopg2`) is built from source for Hue's Python 3.11, as Cloudera's documentation requires.

Ozone, Solr, Atlas, Ranger, Knox, and SQL Stream Builder are not included.

It uses its own Terraform project (`tf_single_node_aws/`) and inventory (`inventory-single-node.yml`), so it does not interfere with a multi-node deployment from the same checkout. Both use `name_prefix`, so give each deployment a different prefix.

## Deploy

Prerequisites are the same as the main deployment (AWS credentials, the license path in `cloudera_license_file` or `CDP_LICENSE_FILE`, and a `config.yml` with the mandatory values). See [Getting Started](../getting-started/README.md).

```bash
./start.sh check    # Docker, AWS credentials, config.yml, license
./start.sh deploy
```

With `ansible-navigator` instead:

```bash
ansible-navigator run playbooks/single-node-infrastructure.yml playbooks/single-node-cluster.yml -i inventory-single-node.yml -e @config.yml
```

The `-i inventory-single-node.yml` flag (added by `start.sh` automatically) points Ansible at the single-node Terraform state instead of the default `tf_cluster_aws`.

At the end, the playbook prints the endpoints:

| Endpoint | URL |
|----------|-----|
| Cloudera Manager | `http://<public-ip>:7180` (user `admin`, password `common_password`) |
| HDFS NameNode | `http://<public-ip>:9870` |
| YARN ResourceManager | `http://<public-ip>:8088` |
| Hue | `http://<public-ip>:8888` (create the first user on first login) |
| Impala daemon | `http://<public-ip>:25000` (clients: port 21050) |
| Streams Messaging Manager | `http://<public-ip>:9991` |
| Schema Registry | `http://<public-ip>:7788` |
| Flink History Server | `http://<public-ip>:18211` |
| HBase Master | `http://<public-ip>:16010` |
| HBase REST server | `http://<public-ip>:20550` (info UI: port 8085) |
| Kafka bootstrap | `<fqdn>:9092` |
| Fluss bootstrap (when the server is enabled) | `<fqdn>:9123` |

Links inside the UIs use the node's internal FQDN (`<name_prefix>-node-01.cldr.arpa`). To follow them, add `<public-ip> <fqdn>` to your local `/etc/hosts`.

## Flink

Flink runs on YARN from the Cloudera Streaming Analytics (CSA) parcel, whose version is set by `single_node_csa_release`. The CSA parcel does not ship a usable SQL client or Kafka connector outside SQL Stream Builder. The playbook therefore adds the following to Flink's `lib/` (or `opt/`) under `/opt/cloudera/parcels/FLINK/lib/flink`:

| Library | Source |
|---------|--------|
| Iceberg Flink runtime | FLINK parcel (`opt/cloudera/iceberg`) |
| Hive connector (Hive catalog / HMS) | FLINK parcel (`opt/cloudera/connectors`) |
| `hive-exec`, `libfb303`, `antlr-runtime`, `hadoop-mapreduce-client-core` | CDH parcel |
| Kafka SQL connector `3.4-csa<release>` | Cloudera Maven repository |
| SQL client and SQL gateway `1.20.5-csa<release>` | Cloudera Maven repository |
| `sql-client.sh` | Apache Flink `release-1.20.5` |
| Fluss Flink connector, HDFS filesystem, and Iceberg lake jars (`lib/`), tiering service jar (`opt/`) | Maven Central (`org.apache.fluss`), when `single_node_enable_fluss` is true |

Downloads are checked against pinned checksums and kept in `/opt/cloudera/flink-extra-libs`. Parcel jars are found by glob from `single_node_flink_parcel_libs`. Everything that goes into `lib/` is **copied, not linked**: whenever a Flink role starts (the History Server, at cluster start), the Flink CSD's `set-dependencies.sh` deletes every symlink in `lib/`, so linked jars disappear right after the deployment. The SQL client and gateway in `opt/` stay linked; `opt/` is not cleaned. Rerun the libraries step alone with `--tags flink_libs`, for example on a cluster deployed before this change, or after a Flink parcel upgrade (the new parcel has a fresh `lib/`).

To check that Kafka, the Hive Metastore, and Iceberg work end to end, run the SQL client on the node as the `flink` user (`sudo -u flink flink-sql-client`):

```sql
CREATE CATALOG hive WITH ('type'='hive', 'hive-conf-dir'='/etc/hive/conf');
CREATE CATALOG ice WITH ('type'='iceberg', 'catalog-type'='hive',
  'uri'='thrift://<fqdn>:9083', 'hive-conf-dir'='/etc/hive/conf');
CREATE DATABASE IF NOT EXISTS ice.demo;
CREATE TABLE ice.demo.events (id INT, msg STRING);
CREATE TEMPORARY TABLE kafka_src (id INT, msg STRING) WITH (
  'connector'='kafka', 'topic'='events',
  'properties.bootstrap.servers'='<fqdn>:9092',
  'scan.startup.mode'='earliest-offset', 'format'='json');
INSERT INTO ice.demo.events SELECT * FROM kafka_src;
```

Iceberg tables written this way are registered in the Hive Metastore, so Impala and Hive can query them.

Flink Agents and Flink SQL model inference (`CREATE MODEL` / `ML_PREDICT`) are not included. Model inference in SQL needs Flink 2.1 or later, and CSA ships Flink 1.20.

## Fluss

[Apache Fluss](https://fluss.apache.org/) 1.0 is streaming storage for real-time analytics, with log and primary-key tables that can tier into Iceberg. The recipe has two parts:

- **Libraries** (`single_node_enable_fluss`, on by default): the Fluss Flink connector, its HDFS filesystem, and the Iceberg lake jar go into Flink's `lib/`, and the tiering service jar goes into `opt/`. The CSA parcel's Iceberg runtime is 1.10.1, the version Fluss 1.0 is built against.
- **Server** (`single_node_enable_fluss_server`, off by default): a Fluss coordinator (port 9123) and tablet server (port 9124) run on the node as the `fluss-coordinator` and `fluss-tablet` systemd services. They use the cluster's ZooKeeper (under `/fluss`) and keep remote data in HDFS (`/fluss/remote`). With `single_node_fluss_datalake_enabled`, Iceberg tiering through the Hive Metastore is configured, and the tiering service runs on YARN as the `fluss-tiering-service` application.

To deploy the server, set it in `config.yml` and rerun the cluster playbook:

```yaml
single_node_enable_fluss_server: true
single_node_fluss_server_config:        # optional extra server.yaml keys
  log.segment.file-size: 512mb
```

```bash
./start.sh cluster --tags fluss         # or the whole cluster step: ./start.sh cluster
```

Each server's configuration is in `/etc/fluss/<coordinator|tablet>/server.yaml`, and logs are in `/var/log/fluss`. Leave the server off and use the connector to point Flink at a Fluss cluster elsewhere instead.

Example in the Flink SQL client (`sudo -u flink flink-sql-client`):

```sql
CREATE CATALOG fluss WITH ('type'='fluss', 'bootstrap.servers'='<fqdn>:9123');
USE CATALOG fluss;
CREATE TABLE orders (
  id BIGINT PRIMARY KEY NOT ENFORCED,
  item STRING,
  amount DOUBLE
) WITH ('table.datalake.enabled'='true', 'table.datalake.freshness'='30s');
INSERT INTO orders VALUES (1, 'book', 12.5), (2, 'pen', 1.2);
SET 'execution.runtime-mode'='batch';
SELECT * FROM orders;
```

Once the tiering service has caught up (within `table.datalake.freshness`), the table is in the Hive Metastore as `fluss.orders`, so Impala and Hive can query it. Run `INVALIDATE METADATA fluss.orders` in Impala first.

## Configuration

Override these in `config.yml`:

| Variable | Default | Purpose |
|----------|---------|---------|
| `single_node_instance_type` | `r5a.2xlarge` | 8 vCPU / 64 GB. Use `r5a.4xlarge` for heavier workloads |
| `single_node_root_volume_size` | `500` | Root volume size in GB |
| `single_node_enable_hbase` | `true` | Deploy HBase Master, RegionServer, and REST server |
| `single_node_enable_kafka` | `true` | Deploy a Kafka broker and KRaft controller |
| `single_node_enable_schema_registry` | `true` | Deploy Schema Registry (and its database) |
| `single_node_enable_smm` | `true` | Deploy Streams Messaging Manager (and its database); requires Kafka |
| `single_node_enable_hue` | `true` | Deploy Hue (and its database) |
| `single_node_enable_impala` | `true` | Deploy Impala StateStore, Catalog Server, and daemon |
| `single_node_enable_flink` | `true` | Deploy the CSA parcel, Flink History Server, and Flink gateway |
| `single_node_csa_release` | `1.18.2.0` | CSA release for the Flink parcel, CSD, connectors, and SQL client |
| `single_node_enable_fluss` | `true` | Add the Fluss connector and Iceberg tiering jars to Flink |
| `single_node_fluss_version` | `1.0.0` | Fluss release (the jar checksums in `group_vars/all.yml` must match) |
| `single_node_enable_fluss_server` | `false` | Run a Fluss coordinator and tablet server on the node |
| `single_node_fluss_coordinator_port` / `single_node_fluss_tablet_port` | `9123` / `9124` | Fluss server ports |
| `single_node_fluss_data_dir` | `/var/lib/fluss/data` | Tablet server local data |
| `single_node_fluss_remote_data_dir` | `/fluss/remote` | Remote (HDFS) data |
| `single_node_fluss_datalake_enabled` | `true` | Tier tables to Iceberg through the Hive Metastore |
| `single_node_fluss_iceberg_warehouse` | `/warehouse/tablespace/external/hive` | Iceberg warehouse in HDFS |
| `single_node_fluss_start_tiering` | `true` | Submit the tiering service job to YARN |
| `single_node_fluss_server_config` | `{}` | Extra `server.yaml` keys, applied last |

The Flink parcel and CSD come from the Cloudera paywall archive (`archive.cloudera.com/p/`), like the CDH parcel.

Disabling a service after it has been deployed does not remove it from the cluster; remove it in Cloudera Manager.

## Rerunning

The playbook can be rerun safely, in whole (`./start.sh deploy` or `./start.sh cluster`) or in part (for example `./start.sh cluster --tags flink_libs`). It repairs two states that an interrupted run can leave behind:

- A parcel stuck in `ACTIVATING` without being distributed is deactivated, so the normal distribute and activate path runs again.
- Services left stopped after a partial First Run are initialized and started one by one, in dependency order.

## SSH

```bash
./start.sh ssh      # or: ssh -F <name_prefix>-ssh.config node
```

## Tear Down

```bash
./start.sh teardown
# or: ansible-navigator run playbooks/single-node-teardown.yml -i inventory-single-node.yml -e @config.yml
```
