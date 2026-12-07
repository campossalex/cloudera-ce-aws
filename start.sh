#!/usr/bin/env bash
# Copyright 2026 Cloudera, Inc.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Run the project's playbooks inside the execution-environment image.
# The host only needs Docker and the AWS CLI: Ansible, Terraform, and the
# collections all come from the image. Run "./start.sh help" for usage.

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
IMAGE="${CE_IMAGE:-ghcr.io/cloudera-labs/cloudera-ce-aws:latest}"
CONFIG="$REPO/config.yml"
SINGLE_NODE_INVENTORY="inventory-single-node.yml"

if [ -t 1 ]; then
  RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; BOLD=$'\033[1m'; RESET=$'\033[0m'
else
  RED=""; GREEN=""; YELLOW=""; BOLD=""; RESET=""
fi

ok()   { printf '  %s✔%s %s\n' "$GREEN" "$RESET" "$*"; }
warn() { printf '  %s!%s %s\n' "$YELLOW" "$RESET" "$*"; }
fail() {
  printf '  %s✘ %s%s\n' "$RED" "$1" "$RESET" >&2
  shift
  local line
  for line in "$@"; do printf '      %s\n' "$line" >&2; done
  exit 1
}

usage() {
  cat <<EOF
Usage: ./start.sh <command> [ansible-playbook args]

Single-node cluster:
  check                 Verify Docker, AWS credentials, config.yml, and the license
  deploy   [args]       Provision the EC2 instance and deploy the cluster and services
  infra    [args]       Provision (or update) the infrastructure only
  cluster  [args]       Deploy or update the cluster only (e.g. --tags flink_libs)
  teardown [--yes]      Destroy all single-node AWS resources (asks first)
  ssh                   Open an SSH session to the node

Any playbook:
  run <playbook> [args] Run any playbook with -e @config.yml (default -i inventory.yml),
                        e.g. ./start.sh run playbooks/infrastructure.yml

Extra args go to ansible-playbook (for example --tags, --skip-tags, -v, -e).
Logs are written to logs/<command>-<timestamp>.log.

Environment:
  AWS_PROFILE           AWS CLI profile to use (default: the CLI default)
  CDP_LICENSE_FILE      License path, used when config.yml has no cloudera_license_file
  CE_IMAGE              Execution-environment image (default: $IMAGE)
EOF
}

# Read a top-level scalar from config.yml: strips quotes and trailing comments.
config_value() {
  sed -nE "s/^$1:[[:space:]]*//p" "$CONFIG" | head -n1 \
    | sed -E 's/[[:space:]]+#.*$//; s/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/'
}

check_docker() {
  command -v docker >/dev/null 2>&1 || fail "Docker is not installed." \
    "macOS: brew install --cask docker   (or install Docker Desktop / OrbStack / Colima)" \
    "Linux: https://docs.docker.com/engine/install/"
  docker info >/dev/null 2>&1 || fail "Docker is installed but the daemon is not running." \
    "Start Docker Desktop (or 'colima start'), then rerun."
  ok "Docker is running ($(docker version --format '{{.Server.Version}}' 2>/dev/null || echo unknown))"

  if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    warn "Pulling $IMAGE (first run only; a few minutes)..."
    docker pull "$IMAGE" >/dev/null || fail "Could not pull $IMAGE." \
      "Check your network connection, or set CE_IMAGE to an image you can access."
  fi
  ok "Execution environment image $IMAGE"
}

check_aws() {
  command -v aws >/dev/null 2>&1 || fail "The AWS CLI is not installed." \
    "macOS: brew install awscli" \
    "Linux: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html"

  case "$(aws --version 2>&1)" in
    aws-cli/1.*) fail "AWS CLI v1 found; v2 is required (for 'aws configure export-credentials')." \
      "macOS: brew install awscli" ;;
  esac

  local profile_hint="${AWS_PROFILE:+ --profile $AWS_PROFILE}" identity err
  if ! identity="$(aws sts get-caller-identity --query Arn --output text 2>&1)"; then
    err="$identity"
    if printf '%s' "$err" | grep -qiE 'sso|token.*expired|expired.*token'; then
      fail "Your AWS SSO session has expired." "Run: aws sso login${profile_hint}"
    fi
    # shellcheck disable=SC2016  # the quotes are literal text; $AWS_PROFILE does expand
    fail "AWS credentials are not configured or not valid${AWS_PROFILE:+ for profile '$AWS_PROFILE'}." \
      "Run 'aws configure${profile_hint}' (access keys) or 'aws configure sso${profile_hint}', then rerun." \
      "AWS said: $(printf '%s' "$err" | tail -n1)"
  fi
  ok "AWS identity: $identity"

  # Export the resolved credentials (keys, profile, SSO, or assumed role) for the container.
  AWS_ENV_FILE="$(mktemp "${TMPDIR:-/tmp}/ce-aws-env.XXXXXX")"
  chmod 600 "$AWS_ENV_FILE"
  aws configure export-credentials --format env-no-export > "$AWS_ENV_FILE" 2>/dev/null \
    || fail "Could not export AWS credentials for the container." \
         "Run: aws configure export-credentials${profile_hint} --format env  to see why."
  grep -q '^AWS_ACCESS_KEY_ID=' "$AWS_ENV_FILE" || fail "Exported AWS credentials are empty."
}

check_config() {
  if [ ! -f "$CONFIG" ]; then
    cp "$REPO/config-template.yml" "$CONFIG"
    fail "config.yml did not exist, so it was created from config-template.yml." \
      "Fill in the mandatory values (name_prefix, infra_region, common_password, owner_email)" \
      "and the license path (cloudera_license_file), then rerun."
  fi

  local key value missing=()
  for key in name_prefix infra_region common_password owner_email; do
    value="$(config_value "$key")"
    if [ -z "$value" ] || printf '%s' "$value" | grep -q 'mandatory'; then
      missing+=("$key")
    fi
  done
  [ "${#missing[@]}" -eq 0 ] || fail "config.yml is missing mandatory values: ${missing[*]}" \
    "Edit $CONFIG and set them."

  NAME_PREFIX="$(config_value name_prefix)"
  AWS_REGION="$(config_value infra_region)"
  ok "config.yml: name_prefix=$NAME_PREFIX, infra_region=$AWS_REGION"
}

check_license() {
  local license source
  license="$(config_value cloudera_license_file)"
  if [ -n "$license" ]; then
    source="config.yml (cloudera_license_file)"
    license="${license//\{\{ playbook_dir | dirname \}\}/$REPO}"
  else
    license="${CDP_LICENSE_FILE:-}"
    source="CDP_LICENSE_FILE"
  fi

  [ -n "$license" ] || fail "No Cloudera license configured." \
    "Set cloudera_license_file in config.yml, for example:" \
    "  cloudera_license_file: \"{{ playbook_dir | dirname }}/cloudera_license.txt\"" \
    "or export CDP_LICENSE_FILE=/path/to/license.txt"

  case "$license" in
    *"{{"*) warn "License path uses a template ($license); skipping the local check."
            LICENSE_PATH=""
            return ;;
    /*) ;;
    *) fail "License path must be absolute: $license" \
         "Use \"{{ playbook_dir | dirname }}/<file>\" for a file in the project folder." ;;
  esac

  [ -f "$license" ] || fail "License file not found: $license (from $source)."
  case "$license" in
    *.zip) fail "License points to a .zip file; use the extracted .txt license." ;;
  esac
  LICENSE_PATH="$license"
  ok "License: $license"
}

check_key_pair() {
  local name key
  name="$(config_value ssh_key_pair)"
  [ -n "$name" ] || return 0
  key="$REPO/key_pair/$name.pem"
  if [ "${command:-}" != teardown ]; then
    [ -f "$key" ] || fail "ssh_key_pair is '$name', but key_pair/$name.pem is missing." \
      "Copy the private key of the EC2 key pair '$name' to $key."
    chmod 600 "$key"
    aws ec2 describe-key-pairs --region "$AWS_REGION" --key-names "$name" >/dev/null 2>&1 \
      || fail "EC2 key pair '$name' not found in $AWS_REGION." \
        "Create or import it in that region, or remove ssh_key_pair from config.yml."
  fi
  ok "SSH key pair: $name (key_pair/$name.pem)"
}

preflight() {
  printf '%sPreflight checks%s\n' "$BOLD" "$RESET"
  check_docker
  check_aws
  check_config
  check_key_pair
  check_license
}

cleanup() { if [ -n "${AWS_ENV_FILE:-}" ]; then rm -f "$AWS_ENV_FILE"; fi; }
trap cleanup EXIT

docker_args() {
  DOCKER_ARGS=(
    run --rm -i
    -v "$REPO:$REPO" -w "$REPO"
    --env-file "$AWS_ENV_FILE"
    -e "AWS_REGION=$AWS_REGION" -e "AWS_DEFAULT_REGION=$AWS_REGION"
    -e "ANSIBLE_SSH_CONTROL_PATH=/dev/shm/cp%%h-%%p-%%r"
    -e "ANSIBLE_CALLBACKS_ENABLED=ansible.posix.profile_tasks"
    -e "ANSIBLE_GATHERING=smart"
    -e "ANSIBLE_DEPRECATION_WARNINGS=false"
    -e "ANSIBLE_HOST_KEY_CHECKING=false"
    -e "ANSIBLE_SSH_RETRIES=10"
    -e "ANSIBLE_LOCALHOST_WARNING=false"
    -e "ANSIBLE_FORCE_COLOR=${ANSIBLE_FORCE_COLOR:-$([ -t 1 ] && echo 1 || echo 0)}"
  )
  if [ -n "${LICENSE_PATH:-}" ]; then
    DOCKER_ARGS+=(-e "CDP_LICENSE_FILE=$LICENSE_PATH")
    case "$LICENSE_PATH" in
      "$REPO"/*) ;;  # already visible through the project mount
      *) DOCKER_ARGS+=(-v "$LICENSE_PATH:$LICENSE_PATH:ro") ;;
    esac
  fi
  if [ "$(uname -s)" = "Linux" ]; then
    DOCKER_ARGS+=(--network host)
  fi
}

# Run ansible-playbook in the container, logging to logs/<name>-<timestamp>.log.
run_playbook() {
  local name="$1"; shift
  docker_args
  mkdir -p "$REPO/logs"
  local log
  log="$REPO/logs/${name}-$(date +%Y%m%d-%H%M%S).log"
  printf '\n%sRunning:%s ansible-playbook %s\n%sLog:%s     %s\n\n' "$BOLD" "$RESET" "$*" "$BOLD" "$RESET" "$log"
  set +e
  docker "${DOCKER_ARGS[@]}" "$IMAGE" ansible-playbook "$@" -e @config.yml 2>&1 | tee "$log"
  local rc="${PIPESTATUS[0]}"
  set -e
  if [ "$rc" -eq 0 ]; then
    printf '\n%s✔ %s finished.%s Log: %s\n' "$GREEN" "$name" "$RESET" "$log"
  else
    printf '\n%s✘ %s failed (exit %s).%s See %s\n' "$RED" "$name" "$rc" "$RESET" "$log" >&2
  fi
  return "$rc"
}

command="${1:-help}"
if [ $# -gt 0 ]; then shift; fi

case "$command" in
  help|-h|--help)
    usage
    ;;
  check)
    preflight
    docker_args
    printf '%sTooling in the image%s\n' "$BOLD" "$RESET"
    docker "${DOCKER_ARGS[@]}" "$IMAGE" sh -c \
      'ansible --version | head -n1; terraform version | head -n1
       ansible localhost -m amazon.aws.aws_caller_info 2>/dev/null | grep -m1 "\"arn\"" | sed "s/^ */AWS in container: /"' \
      | sed 's/^/  /' || fail "The image could not run Ansible/Terraform or reach AWS."
    printf '\n%s✔ All checks passed.%s Next: ./start.sh deploy\n' "$GREEN" "$RESET"
    ;;
  deploy)
    preflight
    run_playbook deploy -i "$SINGLE_NODE_INVENTORY" \
      playbooks/single-node-infrastructure.yml playbooks/single-node-cluster.yml "$@"
    ;;
  infra)
    preflight
    run_playbook infra -i "$SINGLE_NODE_INVENTORY" playbooks/single-node-infrastructure.yml "$@"
    ;;
  cluster)
    preflight
    run_playbook cluster -i "$SINGLE_NODE_INVENTORY" playbooks/single-node-cluster.yml "$@"
    ;;
  teardown)
    assume_yes=false
    args=()
    for arg in "$@"; do
      if [ "$arg" = "--yes" ] || [ "$arg" = "-y" ]; then assume_yes=true; else args+=("$arg"); fi
    done
    preflight
    if [ "$assume_yes" != true ]; then
      printf '\n%sThis destroys every single-node AWS resource for "%s" in %s (instance, disk, VPC, Elastic IP).%s\n' \
        "$YELLOW" "$NAME_PREFIX" "$AWS_REGION" "$RESET"
      read -r -p "Type the name_prefix ($NAME_PREFIX) to confirm: " answer
      [ "$answer" = "$NAME_PREFIX" ] || { echo "Aborted."; exit 1; }
    fi
    run_playbook teardown -i "$SINGLE_NODE_INVENTORY" playbooks/single-node-teardown.yml ${args[@]+"${args[@]}"}
    ;;
  ssh)
    check_config >/dev/null
    ssh_config="$REPO/${NAME_PREFIX}-ssh.config"
    [ -f "$ssh_config" ] || fail "No SSH config at $ssh_config." "Deploy first: ./start.sh deploy"
    exec ssh -F "$ssh_config" node "$@"
    ;;
  run)
    [ $# -ge 1 ] || fail "Usage: ./start.sh run <playbook> [ansible-playbook args]"
    preflight
    playbook="$1"
    case " $* " in
      *" -i "*|*" --inventory "*|*" --inventory="*) run_playbook "$(basename "$playbook" .yml)" "$@" ;;
      *) run_playbook "$(basename "$playbook" .yml)" -i inventory.yml "$@" ;;
    esac
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
