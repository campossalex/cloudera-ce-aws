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

# Recipe Clusters: onenode and small (Non-Secured)

A lightweight alternative to the 10-node deployment. A **recipe** picks the cluster shape:

| Recipe | Nodes | Layout |
|--------|-------|--------|
| `onenode` (default) | 1 × `r5a.2xlarge` | One EC2 instance runs PostgreSQL, Cloudera Manager, the Cloudera Management Service, and every cluster role |
| `small` | 4 × `r5a.2xlarge` | `<prefix>-master-01` runs Cloudera Manager, PostgreSQL, the Management Service, and every master role; `<prefix>-worker-01` to `-03` run the worker roles only |

Choose it with `--recipe` (`./start.sh deploy --recipe small`) or with `recipe: small` in `config.yml`; the flag wins, and with neither the recipe is `onenode`. Each recipe is a file in `recipes/`, so a new shape is a new file there.

A deployment keeps the recipe it was created with: `start.sh` refuses to run a different recipe against it, because that would replace hosts Cloudera Manager already knows. Tear it down first. Deployments made before recipes existed are `onenode`, and rerunning them replaces no instance.

!!! warning "Testing only"
    This topology skips all security setup. There is no FreeIPA, Kerberos, LDAP, TLS/AutoTLS, reverse proxy, Ranger, or Knox. Cloudera Manager and the service UIs are served over plain HTTP. Access is limited only by the AWS security group, which allows the CIDRs in `ingress_cidr` (by default, your current public IP). Do not load real data into it.

## What It Creates

- A dedicated VPC with a single public subnet (no NAT gateway)
- A security group allowing all traffic from `ingress_cidr`
- RHEL 9 instances, each with an Elastic IP: one for `onenode` (default `r5a.2xlarge`, 500 GB root volume), four for `small` (`r5a.2xlarge`; 300 GB on the master, 500 GB on each worker)
- Every node resolves the others through `/etc/hosts`, and the security group allows all traffic between them
- A cluster named `single-node-cluster` (`onenode`) or `small-cluster` (`small`) with:
    - ZooKeeper, HDFS (replication factor 1 for `onenode`, 3 for `small`), YARN, Tez
    - Hive Metastore and HiveServer2 (Hive on Tez)
    - Kafka (one KRaft controller; internal topics at the recipe's replication factor), Schema Registry, and Streams Messaging Manager (SMM)
    - HBase (Master, RegionServer, and REST server)
    - Impala, Hue (Data Explorer), and Flink (Cloudera Streaming Analytics, without SQL Stream Builder)
    - Optionally, Apache Fluss (Coordinator and Tablet Server) from a Cloudera parcel and CSD, off by default

Every service that needs a database (Cloudera Manager, Hive Metastore, Hue, Schema Registry, SMM) uses the same PostgreSQL instance on the Cloudera Manager node, without TLS. Hue's PostgreSQL driver (`psycopg2`) is built from source for Hue's Python 3.11, as Cloudera's documentation requires.

Ozone, Solr, Atlas, Ranger, Knox, and SQL Stream Builder are not included.

### Role layout

Roles are placed by tier (`recipe_role_placement` in `group_vars/all.yml`). In `onenode` the one node carries both tiers; in `small` the master carries `master` and the workers carry `worker`. Gateways go on every node.

| Service | Master tier (Cloudera Manager node) | Worker tier |
|---------|-------------------------------------|-------------|
| Cloudera Manager | Server, PostgreSQL, Management Service | Agent |
| ZooKeeper | Server (1) | |
| HDFS | NameNode, SecondaryNameNode, Balancer | DataNode |
| YARN | ResourceManager, JobHistory | NodeManager |
| Hive | Metastore, HiveServer2 | |
| HBase | Master, REST server | RegionServer |
| Kafka | KRaft controller (1) | Broker |
| Impala | StateStore, Catalog Server | Impala daemon |
| Hue, Schema Registry, SMM | All their roles | |
| Flink | History Server | |
| Fluss | Coordinator | Tablet Server |

With `small`, HDFS, Kafka (`min.insync.replicas` 2), SMM topics, and Fluss replicate 3 times, once per worker, and each Impala daemon gets a 16 GB memory limit (8 GB on `onenode`).

It uses its own Terraform project (`tf_single_node_aws/`) and inventory (`inventory-single-node.yml`), so it does not interfere with a multi-node deployment from the same checkout. Both use `name_prefix`, so give each deployment a different prefix.

## Deploy

Prerequisites are the same as the main deployment (AWS credentials, the license path in `cloudera_license_file` or `CDP_LICENSE_FILE`, and a `config.yml` with the mandatory values). See [Getting Started](../getting-started/README.md).

```bash
./start.sh check                    # Docker, AWS credentials, config.yml, license, recipe
./start.sh deploy                   # onenode, or the recipe in config.yml
./start.sh deploy --recipe small    # 4 nodes
```

With `ansible-navigator` instead, pass the recipe file before `config.yml`:

```bash
ansible-navigator run playbooks/single-node-infrastructure.yml playbooks/single-node-cluster.yml -i inventory-single-node.yml -e @recipes/small.yml -e @config.yml
```

The `-i inventory-single-node.yml` flag (added by `start.sh` automatically) points Ansible at the single-node Terraform state instead of the default `tf_cluster_aws`.

At the end, the playbook prints the endpoints. UIs run on the Cloudera Manager node, so `<public-ip>` is that node's address:

| Endpoint | URL |
|----------|-----|
| Cloudera Manager | `http://<public-ip>:7180` (user `admin`, password `common_password`) |
| HDFS NameNode | `http://<public-ip>:9870` |
| YARN ResourceManager | `http://<public-ip>:8088` |
| Hue | `http://<public-ip>:8888` (create the first user on first login) |
| Impala daemon | `http://<node>:25000` on each node with the worker tier (clients: port 21050) |
| Streams Messaging Manager | `http://<public-ip>:9991` |
| Schema Registry | `http://<public-ip>:7788` |
| Flink History Server | `http://<public-ip>:18211` |
| HBase Master | `http://<public-ip>:16010` |
| HBase REST server | `http://<public-ip>:20550` (info UI: port 8085) |
| Kafka bootstrap | `<worker-fqdn>:9092` for each worker |
| Fluss bootstrap (when Fluss is enabled) | `<cm-fqdn>:9123` |

Links inside the UIs use the nodes' internal FQDNs (`<name_prefix>-node-01.cldr.arpa`, or `<name_prefix>-master-01` and `-worker-01..03` for `small`). To follow them, add the `<public-ip> <fqdn>` lines the playbook prints to your local `/etc/hosts`.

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
| Fluss Flink connector, HDFS filesystem, and Iceberg lake jars (`lib/`), tiering service jar (`opt/`) | FLUSS parcel, when `single_node_enable_fluss` is true |

Downloads are checked against pinned checksums and kept in `/opt/cloudera/flink-extra-libs`. Parcel jars are found by glob from `single_node_flink_parcel_libs`. Everything that goes into `lib/` is **copied, not linked**: whenever a Flink role starts (the History Server, at cluster start), the Flink CSD's `set-dependencies.sh` deletes every symlink in `lib/`, so linked jars disappear right after the deployment. The SQL client and gateway in `opt/` stay linked; `opt/` is not cleaned. Rerun the libraries step alone with `--tags flink_libs`, for example on a cluster deployed before this change, or after a Flink parcel upgrade (the new parcel has a fresh `lib/`).

To check that Kafka, the Hive Metastore, and Iceberg work end to end, run the SQL client on the Cloudera Manager node as the `flink` user (`sudo -u flink flink-sql-client`):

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

[Apache Fluss](https://fluss.apache.org/) 1.0 is streaming storage for real-time analytics, with log and primary-key tables that can tier into Iceberg. It's off by default. One setting in `config.yml` turns all of it on:

```yaml
single_node_enable_fluss: true
```

Fluss comes as a Cloudera **parcel** and **CSD** (Custom Service Descriptor), built at [campossalex/fluss-parcel](https://github.com/campossalex/fluss-parcel) and hosted in a public S3 parcel repository (`https://fluss-parcel.s3.us-west-1.amazonaws.com/fluss/<version>/`), so no credentials are needed. With the setting on, the playbook does the following:

1. **CSD:** downloads it into `/opt/cloudera/csd` and restarts Cloudera Manager, which adds the **Fluss** service type.
2. **Parcel:** downloads it, checksum verified, into CM's local parcel repository (`/opt/cloudera/parcel-repo`). Then it refreshes the repositories and distributes and activates the parcel with the others. The local repository keeps the parcel download in Ansible, with its checksum pinned.
3. **Service:** adds a `fluss` service with a **Fluss Coordinator Server** (port 9123) on the Cloudera Manager node and a **Fluss Tablet Server** (port 9124) on every worker-tier node: one for `onenode`, three for `small`. It depends on ZooKeeper (under `/fluss`) and HDFS (remote data in `/fluss/remote`, which First Run creates), and runs with the recipe's replication factor (1 for `onenode`, 3 for `small`). Cloudera Manager gives each Tablet Server its own `tablet-server.id`. Lakehouse storage is set to Iceberg through the Hive Metastore.
4. **Flink jars:** copies the Fluss jars from the parcel into Flink's `lib/` (connector, Iceberg lake, HDFS). The tiering job jar is linked into `opt/`.
5. **Tiering service:** submits the Fluss tiering job to YARN as the `fluss-tiering-service` application, if it isn't already running.

On a running cluster, set the flag and run `./start.sh cluster` to add Fluss.

**Configuring Fluss in CM:** the settings are on the Fluss service in Cloudera Manager, under *Configuration*:
- ZooKeeper root
- remote data directory
- replication factor
- lakehouse storage and Iceberg catalog
- ports
- Tablet Server data directory
- heap sizes

For any other Fluss key, use the *fluss.properties* safety valve of each role, in `key=value` form. The playbook fills that safety valve from `single_node_fluss_server_config`:

```yaml
single_node_fluss_server_config:
  log.segment.file-size: 512mb
```

Each role's generated `server.yaml` is in its CM process directory, and its log is in `/var/log/fluss` (also shown in CM).

**Example** in the Flink SQL client (`sudo -u flink flink-sql-client`):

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

**Querying from Impala:** once the tiering service has caught up (within `table.datalake.freshness`), the table is in the Hive Metastore as `fluss.orders`, so Impala and Hive can query it. Run `INVALIDATE METADATA fluss.orders` in Impala first.

**Other Fluss versions:** to use another parcel build, build and publish it from `fluss-parcel`, then set `single_node_fluss_parcel_version`, `single_node_fluss_parcel_checksum` (the content of the parcel's `.sha` file) and `single_node_fluss_csd_checksum` (the CSD jar's sha1). `./build.sh publish` uploads it and prints both.

## Configuration

Override these in `config.yml`:

| Variable | Default | Purpose |
|----------|---------|---------|
| `ssh_key_pair` | (unset) | Existing EC2 key pair in `infra_region` to launch with; its private key goes in `key_pair/<name>.pem`. Unset: a key pair and `<name_prefix>-ssh-key.pem` are created per deployment |
| `recipe` | `onenode` | Cluster shape: `onenode` or `small` (or `--recipe` on the command line) |
| `single_node_instance_type` | `r5a.2xlarge` | `onenode`: 8 vCPU / 64 GB. Use `r5a.4xlarge` for heavier workloads |
| `single_node_root_volume_size` | `500` | `onenode`: root volume size in GB |
| `small_master_instance_type` / `small_worker_instance_type` | `r5a.2xlarge` | `small`: instance types of the master and of the 3 workers |
| `small_master_root_volume_size` / `small_worker_root_volume_size` | `300` / `500` | `small`: root volume sizes in GB |
| `single_node_enable_hbase` | `true` | Deploy HBase Master, RegionServer, and REST server |
| `single_node_enable_kafka` | `true` | Deploy Kafka brokers (one per worker-tier node) and a KRaft controller |
| `single_node_enable_schema_registry` | `true` | Deploy Schema Registry (and its database) |
| `single_node_enable_smm` | `true` | Deploy Streams Messaging Manager (and its database); requires Kafka |
| `single_node_enable_hue` | `true` | Deploy Hue (and its database) |
| `single_node_enable_impala` | `true` | Deploy Impala StateStore, Catalog Server, and daemon |
| `single_node_enable_flink` | `true` | Deploy the CSA parcel, Flink History Server, and Flink gateway |
| `single_node_csa_release` | `1.18.2.0` | CSA release for the Flink parcel, CSD, connectors, and SQL client |
| `single_node_enable_fluss` | `false` | Deploy Fluss: parcel, CSD, Fluss service, Flink jars, and tiering |
| `single_node_fluss_parcel_version` | `1.0.0.p2` | FLUSS parcel build from `campossalex/fluss-parcel` |
| `single_node_fluss_parcel_checksum` / `single_node_fluss_csd_checksum` | (pinned) | `sha1:` of that parcel (its `.sha` file) and of its CSD jar |
| `single_node_fluss_coordinator_port` / `single_node_fluss_tablet_port` | `9123` / `9124` | Fluss server ports |
| `single_node_fluss_data_dir` | `/var/lib/fluss/data` | Tablet server local data |
| `single_node_fluss_remote_data_dir` | `/fluss/remote` | Remote (HDFS) data |
| `single_node_fluss_datalake_enabled` | `true` | Tier tables to Iceberg through the Hive Metastore |
| `single_node_fluss_iceberg_warehouse` | `/warehouse/tablespace/external/hive` | Iceberg warehouse in HDFS |
| `single_node_fluss_start_tiering` | `true` | Submit the tiering service job to YARN |
| `single_node_fluss_server_config` | `{}` | Extra Fluss keys, written to both roles' *fluss.properties* safety valve |

The Flink parcel and CSD come from the Cloudera paywall archive (`archive.cloudera.com/p/`), like the CDH parcel. The playbooks log in with `cloudera_paywall_username` and `cloudera_paywall_password` from `config.yml`, or, when those are unset, with the credentials derived from the license file. Don't put credentials in `cloudera_parcel_repo_urls`: `group_vars/all.yml` adds them to every paywalled URL.

Disabling a service after it has been deployed does not remove it from the cluster; remove it in Cloudera Manager.

## Rerunning

The playbook can be rerun safely, in whole (`./start.sh deploy` or `./start.sh cluster`) or in part (for example `./start.sh cluster --tags flink_libs`). It repairs two states that an interrupted run can leave behind:

- A parcel stuck in `ACTIVATING` without being distributed is deactivated, so the normal distribute and activate path runs again.
- Services left stopped after a partial First Run are initialized and started one by one, in dependency order.

## SSH

```bash
./start.sh ssh            # the Cloudera Manager node; or: ssh -F <name_prefix>-ssh.config master
./start.sh ssh worker2    # small: worker1, worker2, worker3
```

## Tear Down

```bash
./start.sh teardown
# or: ansible-navigator run playbooks/single-node-teardown.yml -i inventory-single-node.yml -e @config.yml
```

Teardown destroys every node of the deployment, whatever its recipe.
