#!/usr/bin/env bash
# Offline test of fortigate.sh policy and check_cpus: cli and sleep are stubbed, nothing
# leaves the machine. Run: bash modules/hub/test_fortigate.sh
set -u
export FGT_STATE_DIR=$(mktemp -d)
trap 'rm -rf "$FGT_STATE_DIR"' EXIT
. "$(dirname "$0")/fortigate.sh"
set +e

calls=$FGT_STATE_DIR/calls
sleep() { :; }
cli() { # $1 host; answers from MODE_<last octet>, records what was sent
  local in mode
  in=$(cat)
  echo "$1 $(head -1 <<<"$in")" >>"$calls"
  mode=$(eval echo "\${MODE_${1##*.}:-}")
  case "$in" in
  'get system status') echo "Current HA mode: $mode" ;;
  'show firewall policy') printf '    edit %s\n' 1 2 3 4 5 ;;
  esac
}

fails=0
check() { # name, expected, got
  if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=1; fi
}

export FGT_HOSTS="10.0.6.11=bastion@192.0.2.1:61000 10.0.6.12=bastion@192.0.2.2:61000"
export FGT_CONFIG=$(echo 'config firewall policy' | base64) FGT_POLICY_IDS="1 2 3"

check "jump of fw2" bastion@192.0.2.2:61000 "$(jump 10.0.6.12)"

MODE_11="a-p, secondary" MODE_12="a-p, primary"
: >"$calls"; policy 2>/dev/null
check "push on the primary" 0 $?
check "push before deleting stale ids" "10.0.6.12 config firewall policy|10.0.6.12 show firewall policy|10.0.6.12 config firewall policy" \
  "$(grep -v 'get system status\|diagnose' "$calls" | paste -sd '|' -)"

MODE_11="standalone" MODE_12=""
: >"$calls"; policy 2>/dev/null
check "lone standalone node refused" 1 $?

MODE_11="a-p, primary" MODE_12="a-p, primary"
: >"$calls"; policy 2>/dev/null
check "two primaries refused" 1 $?
check "nothing pushed to a split pair" 0 "$(grep -vc 'get system status' "$calls")"

# vCPUs: CPUS holds the active count of each successive boot.
status() { echo 'License Status: Valid'; }
reboot_node() { echo reboot >>"$calls"; }
cli() { cat >/dev/null; printf 'hub-fw1 # Active CPU number: %s\nTotal CPU number: %s\n' "$([ -s "$calls" ] && echo "$AFTER" || echo "$BEFORE")" "$VM"; }
cpu_case() { : >"$calls"; BEFORE=$1 AFTER=$2 VM=${3:-2} FGT_VCPUS=${4:-}; check_cpus 10.0.6.11 2>/dev/null; echo "$? $(wc -l <"$calls" | tr -d ' ')"; }
check "all vCPUs in use: no reboot" "0 0" "$(cpu_case 2 2)"
check "one vCPU idle: one reboot" "0 1" "$(cpu_case 1 2)"
check "still idle after the reboot: refused" "1 1" "$(cpu_case 1 1)"
check "16 vCPUs, licence of 4 not declared: refused" "1 1" "$(cpu_case 4 4 16)"
check "16 vCPUs, licence of 4 declared: no reboot" "0 0" "$(cpu_case 4 4 16 4)"
check "16 vCPUs, licence of 4, duplicate licence: refused" "1 1" "$(cpu_case 1 1 16 4)"
check "declared licence above the VM: VM total" "0 0" "$(cpu_case 2 2 2 8)"
check "unreadable count: refused" "1 1" "$(cpu_case '' '' '')"

exit $fails
