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

# Cloudera On Premise Community Edition

[![FOSSA Status](https://app.fossa.com/api/projects/custom%2B449%2Fgit%40github.com%3Acloudera-labs%2Fcloudera-ce-aws.git.svg?type=small)](https://app.fossa.com/projects/custom%2B449%2Fgit%40github.com%3Acloudera-labs%2Fcloudera-ce-aws.git?ref=badge_small)

Ansible + Terraform automation for deploying Cloudera Private Cloud on AWS. Constructs a ring-fenced, 10-node cluster accessible via SSH and reverse HTTPS proxies.

- Self-contained DNS, Kerberos, database, and TLS services
- ACME-managed TLS termination on the reverse proxy
- Cloudera Manager with Kerberos and Auto-TLS
- Multiple cluster topologies (Ozone, Kafka, Flink, NiFi, CSA, ECS)
- Fully idempotent — run repeatedly with no unintended state changes

## Quick Start

```bash
cp config-template.yml config.yml    # Set name_prefix, infra_region, common_password, owner
ansible-navigator run playbooks/infrastructure.yml playbooks/services.yml playbooks/cms.yml playbooks/ozone-cluster.yml -e @config.yml
```

### Single-Node Test Cluster

For quick, **non-secured** testing, deploy everything on one EC2 instance: Cloudera Manager plus HDFS, YARN, Hive (Metastore and HiveServer2), Impala, Hue (Data Explorer), Kafka, Schema Registry, Streams Messaging Manager, and Flink. Kerberos, TLS, FreeIPA, and Ranger are not set up, and all UIs use plain HTTP, so use it only for test data.

**1. Prerequisites**

- AWS credentials for the target account (`aws sts get-caller-identity` should work)
- A Cloudera license file, exported as `CDP_LICENSE_FILE`:

  ```bash
  export CDP_LICENSE_FILE=/path/to/cloudera_license.txt
  ```

- Ansible Navigator and Docker, as for the main deployment (see [Getting Started](docs/getting-started/))

**2. Configure**

```bash
cp config-template.yml config.yml
```

Set the mandatory values in `config.yml` (`name_prefix`, `infra_region`, `common_password`, `owner_email`). Optionally, uncomment the `single_node_*` settings to change the instance size or turn services off. For example:

```yaml
name_prefix: "acsnode"
infra_region: "eu-central-1"
common_password: "<at least 8 chars, 1 digit>"
owner_email: "you@example.com"
# single_node_instance_type: "r5a.4xlarge"
# single_node_enable_impala: false
```

**3. Deploy** (about 45 minutes, mostly the parcel download)

```bash
ansible-navigator run playbooks/single-node-infrastructure.yml playbooks/single-node-cluster.yml -i inventory-single-node.yml -e @config.yml
```

The `-i inventory-single-node.yml` flag is required: it reads the single-node Terraform state instead of the multi-node one. The run ends by printing the endpoints. Cloudera Manager is at `http://<public-ip>:7180` (user `admin`, password `common_password`), and the services are started and ready to use. The playbook is safe to rerun if a step fails.

**4. Connect**

```bash
ssh -F <name_prefix>-ssh.config node
```

**5. Tear down** when you are done, to stop AWS charges:

```bash
ansible-navigator run playbooks/single-node-teardown.yml -i inventory-single-node.yml -e @config.yml
```

See [Single-Node Cluster](docs/deployment/single-node.md) for the endpoint list, the Flink libraries (Kafka, Hive Metastore, Iceberg, SQL client), and all configuration options.

## Documentation

> **[View the full documentation site](https://cloudera-labs.github.io/cloudera-ce-aws/)**

Setup instructions, configuration reference, and operational guides are also available in the **[docs/](docs/)** directory.

| Section | Description |
|---------|-------------|
| [Getting Started](docs/getting-started/) | Prerequisites, credentials, configuration |
| [Deployment](docs/deployment/) | Infrastructure, services, Cloudera Manager, clusters, optional [Ranger policies](docs/deployment/ranger-policies.md) |
| [Operations](docs/operations/) | Accessing endpoints, SSH, tear down |
| [Reference](docs/reference/) | Architecture, execution environment |
