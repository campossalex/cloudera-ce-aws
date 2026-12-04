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

# Prerequisites

All code dependencies are packaged in an Ansible Execution Environment (container image), so setup is minimal.

## Requirements

1. **This project** — the source code
2. **Container runtime** — Docker (Docker Desktop, OrbStack, or Colima on macOS), or Podman with ansible-navigator
3. **AWS CLI v2** with credentials for the target account (access keys or AWS SSO)
4. **Cloudera Private Cloud license** — the text file (not the zip)

## Source Code

Clone the project to your workspace:

```bash
git clone https://github.com/cloudera-labs/cloudera-ce-aws.git
cd cloudera-ce-aws
```

## Execution Environment

### Run with start.sh (recommended)

`start.sh` runs the playbooks in the execution-environment image with plain `docker run`, so nothing else needs to be installed. It first checks that Docker is running, that the AWS CLI is logged in, and that `config.yml` and the license are in place. It prints the exact fix for anything missing.

```bash
brew install --cask docker   # macOS; start Docker Desktop afterwards
brew install awscli
./start.sh check
```

Commands: `check`, `deploy`, `infra`, `cluster`, `teardown`, and `ssh` for the single-node cluster, and `run <playbook>` for any other playbook (default inventory `inventory.yml`). Extra arguments go to `ansible-playbook`, and every run is logged to `logs/`. AWS credentials, including SSO and named profiles (`AWS_PROFILE`), are resolved on your machine and passed to the container for that run only.

### Run with ansible-navigator

Alternatively, install `ansible-navigator` in a Python virtual environment:

```bash
python -m venv ~/cdp-navigator
source ~/cdp-navigator/bin/activate
pip install ansible-core ansible-navigator
```

!!! note
    You will need either **Docker** or **Podman** installed and running.

!!! tip
    If you need to troubleshoot this setup, check the [Navigator documentation](https://github.com/cloudera-labs/cldr-runner/blob/main/NAVIGATOR.md).

## AWS Credentials

!!! warning
    It is assumed you are using AWS SSO.

Log into AWS to get fresh credentials:

```bash
aws sso login --profile YOUR_AWS_PROFILE
```

Populate your environment with the AWS credentials:

```bash
eval $(aws configure export-credentials --format env --profile YOUR_AWS_PROFILE)
```

!!! warning
    AWS SSO credentials expire after 8 hours. If playbooks fail with credential errors, refresh your session with the commands above.

## CDP License

Point the deployment at your license file in one of two ways.

Set it in `config.yml`:

```yaml
cloudera_license_file: "/absolute/path/to/cloudera_license.txt"
# or, for a license kept in the project folder (cloudera_license*.txt is git-ignored):
cloudera_license_file: "{{ playbook_dir | dirname }}/cloudera_license.txt"
```

Or export it in your environment (used when `cloudera_license_file` is not set):

```bash
export CDP_LICENSE_FILE=LOCAL_FILE_PATH_TO_YOUR_LICENSE
```

!!! note
    `ansible-navigator.yml` mounts `CDP_LICENSE_FILE` into the execution environment. A license outside the project folder is only visible to the playbooks through that mount, so keep exporting `CDP_LICENSE_FILE` in that case. A license inside the project folder is always visible.

!!! tip
    Use the **text file** of the license, not the `.zip` file.
