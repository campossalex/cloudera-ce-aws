ç<!-- Copyright 2026 Cloudera, Inc.

     Licensed under the Apache License, Version 2.0 (the "License");
     you may not use this file except in compliance with the License.
     You may obtain a copy of the License at

         https://www.apache.org/licenses/LICENSE-2.0

     Unless required by applicable law or agreed to in writing, software
     distributed under the License is distributed on an "AS IS" BASIS,
     WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
     See the License for the specific language governing permissions and
     limitations under the License. -->

# Cloudera On Premise Community Edition

[![FOSSA Status](https://app.fossa.com/api/projects/custom%2B449%2Fgit%40github.com%3Acloudera-labs%2Fcloudera-ce-aws.git.svg?type=small)](https://app.fossa.com/projects/custom%2B449%2Fgit%40github.com%3Acloudera-labs%2Fcloudera-ce-aws.git?ref=badge_small)

Ansible + Terraform automation for deploying Cloudera Private Cloud on AWS. Constructs a ring-fenced, 10-node cluster accessible via SSH and reverse HTTPS proxies.

- Self-contained DNS, Kerberos, database, and TLS services
- ACME-managed TLS termination on the reverse proxy
- Cloudera Manager with Kerberos and Auto-TLS
- Multiple cluster topologies (Ozone, Kafka, Flink, NiFi, CSA, ECS)
- Fully idempotent — run repeatedly with no unintended state changes

## Quick Start

You need only **Docker** and the **AWS CLI** on your machine. Ansible, Terraform, and the collections run inside the project's container image, through `start.sh`:

```bash
./start.sh check                     # Checks Docker, AWS credentials, config.yml, and the license; creates config.yml if missing
./start.sh run playbooks/infrastructure.yml playbooks/services.yml playbooks/cms.yml playbooks/ozone-cluster.yml
```

Run `./start.sh help` for all commands. If you already use `ansible-navigator`, the equivalent is:

```bash
ansible-navigator run playbooks/infrastructure.yml playbooks/services.yml playbooks/cms.yml playbooks/ozone-cluster.yml -e @config.yml
```

### Recipe Test Clusters (onenode, small)

For quick, **non-secured** testing, pick a **recipe**: `onenode` (the default) deploys everything on one EC2 instance, and `small` deploys 4 instances, with Cloudera Manager and every master role on one and the worker roles (DataNode, NodeManager, RegionServer, Kafka broker, Impala daemon, Fluss Tablet Server) spread over the other three. Choose it with `./start.sh deploy --recipe small` or `recipe: small` in `config.yml`. Either way you get Cloudera Manager plus HDFS, YARN, Hive (Metastore and HiveServer2), HBase (with the REST server), Impala, Hue (Data Explorer), Kafka, Schema Registry, Streams Messaging Manager, and Flink, plus optional Apache Fluss (as a Cloudera parcel and CSD). Kerberos, TLS, FreeIPA, and Ranger are not set up, and all UIs use plain HTTP, so use it only for test data.

**1. Prerequisites**

- **Docker**, running (Docker Desktop, OrbStack, or Colima on macOS): `brew install --cask docker`
- **AWS CLI v2**, logged in to the target account (`aws configure`, or `aws sso login`; set `AWS_PROFILE` for a named profile): `brew install awscli`
- A **Cloudera license file** (the `.txt`, not the `.zip`). Keep it in the project folder (`cloudera_license*.txt` is git-ignored) or anywhere else, and point to it in step 2.

No Python, Ansible, or Terraform install is needed. To check everything at once:

```bash
./start.sh check
```

**2. Configure**

```bash
cp config-template.yml config.yml    # or just run ./start.sh check, which creates it
```

Set the mandatory values in `config.yml` (`name_prefix`, `infra_region`, `common_password`, `owner_email`) and, unless you exported `CDP_LICENSE_FILE`, the license path in `cloudera_license_file`. The Cloudera paywall login for `archive.cloudera.com/p/` comes from the license; to use other credentials, set `cloudera_paywall_username` and `cloudera_paywall_password` in `config.yml` (never in `group_vars/all.yml`). Optionally, uncomment the `single_node_*` settings to change the instance size or turn services off. For example:

```yaml
name_prefix: "acsnode"
infra_region: "eu-central-1"
common_password: "<at least 8 chars, 1 digit>"
owner_email: "you@example.com"
cloudera_license_file: "{{ playbook_dir | dirname }}/cloudera_license.txt"  # license kept in the project folder
# single_node_instance_type: "r5a.4xlarge"
# single_node_enable_impala: false
```

**3. Deploy** (about 45 minutes, mostly the parcel download)

```bash
./start.sh deploy                  # onenode (or the recipe set in config.yml)
./start.sh deploy --recipe small   # 1 Cloudera Manager/master node + 3 workers
```

`start.sh` checks the prerequisites first, then runs the infrastructure and cluster playbooks in the container. Output is also saved to `logs/`. The run ends by printing the endpoints. Cloudera Manager is at `http://<public-ip>:7180` (user `admin`, password `common_password`), and the services are started and ready to use. The playbook is safe to rerun if a step fails. To rerun only part of it, pass Ansible options, for example `./start.sh cluster --tags flink_libs`.

**4. Connect**

```bash
./start.sh ssh           # the Cloudera Manager node (same as: ssh -F <name_prefix>-ssh.config master)
./start.sh ssh worker1   # small: worker1, worker2, worker3
```

Each deployment creates its own SSH key (`<name_prefix>-ssh-key.pem`). To launch with an EC2 key pair you already have, set `ssh_key_pair: "<name>"` in `config.yml` and copy its private key to `key_pair/<name>.pem` (see [key_pair/README.md](key_pair/README.md)).

**5. Tear down** when you are done, to stop AWS charges:

```bash
./start.sh teardown   # asks you to type the name_prefix to confirm
```

With `ansible-navigator` instead, add `-i inventory-single-node.yml -e @recipes/<recipe>.yml -e @config.yml` to `ansible-navigator run` with the same playbooks (`single-node-infrastructure.yml` and `single-node-cluster.yml` to deploy, `single-node-teardown.yml` to tear down).

See [Recipe Clusters](docs/deployment/single-node.md) for the role layout of each recipe, the endpoint list, the Flink libraries (Kafka, Hive Metastore, Iceberg, SQL client), and all configuration options.

## Documentation

> **[View the full documentation site](https://cloudera-labs.github.io/cloudera-ce-aws/)**

Setup instructions, configuration reference, and operational guides are also available in the **[docs/](docs/)** directory.

| Section | Description |
|---------|-------------|
| [Getting Started](docs/getting-started/) | Prerequisites, credentials, configuration |
| [Deployment](docs/deployment/) | Infrastructure, services, Cloudera Manager, clusters, optional [Ranger policies](docs/deployment/ranger-policies.md) |
| [Operations](docs/operations/) | Accessing endpoints, SSH, tear down |
| [Reference](docs/reference/) | Architecture, execution environment |
