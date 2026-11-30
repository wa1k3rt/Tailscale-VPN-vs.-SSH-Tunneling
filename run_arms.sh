#!/usr/bin/env bash
# Runs on the client (LXC 102) against the server (VM 100).
# Pilot: DUR=5 REPS=1 bash run_arms.sh      Full run: bash run_arms.sh
set -u
VM_LAN=${VM_LAN:-192.168.1.3}
VM_TS=${VM_TS:-100.79.30.88}
VM_USER=walker
DUR=${DUR:-30}
REPS=${REPS:-10}
PROBES=${PROBES:-1000}
KEY=$HOME/.ssh/testbed_ed25519
SSHO=(-i "$KEY" -o BatchMode=yes -o ConnectTimeout=5)
OUT=$HOME/testbed/results/$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT"

vm() { ssh "${SSHO[@]}" "$VM_USER@$VM_LAN" "$@"; }
addr_for() {   # server bind address == client target address for each arm
  case $1 in
    direct) echo "$VM_LAN" ;;
    ssh) echo 127.0.0.1 ;;          # reached through the -L tunnel
    tailscale) echo "$VM_TS" ;;
  esac
}
start_tunnel() {
  ssh "${SSHO[@]}" -f -N -o ExitOnForwardFailure=yes \
      -L 5201:127.0.0.1:5201 -L 7000:127.0.0.1:7000 "$VM_USER@$VM_LAN"
}
stop_tunnel() { pkill -f -- "-L 5201:127.0.0.1:5201"; sleep 1; }
cleanup() { stop_tunnel 2>/dev/null; vm "bash ~/testbed/server.sh stop" >/dev/null 2>&1; }
trap cleanup EXIT

# 1. Session evidence: versions, routes, Tailscale path type, SSH cipher
{
  echo "date: $(date -Is)   DUR=$DUR REPS=$REPS PROBES=$PROBES"
  echo "client: $(hostname) | $(iperf3 -v | head -1) | $(ssh -V 2>&1) | tailscale $(tailscale version | head -1) | nproc $(nproc)"
  echo "server:"; vm 'uname -r; iperf3 -v | head -1; ssh -V 2>&1; tailscale version | head -1; nproc'
  echo "--- routes"; ip route get "$VM_LAN"; ip route get "$VM_TS"
  echo "--- tailscale path"; tailscale ping -c 3 "$VM_TS"
} > "$OUT/session.txt" 2>&1
ssh -v "${SSHO[@]}" "$VM_USER@$VM_LAN" exit 2>&1 | grep -iE "kex: (algorithm|server->client)" > "$OUT/ssh_cipher.txt"

# 2. Listener inventory (what each arm adds on the server)
vm "bash ~/testbed/server.sh stop >/dev/null; ss -tuln" > "$OUT/listeners_none.txt"
for arm in direct ssh tailscale; do
  vm "bash ~/testbed/server.sh start $(addr_for $arm) >/dev/null; ss -tuln" > "$OUT/listeners_$arm.txt"
done
vm "bash ~/testbed/server.sh stop" > /dev/null

# 3. Idle CPU baseline on the server
vm "LC_ALL=C mpstat 1 20" > "$OUT/baseline_mpstat.txt" 2>&1

# 4. Measured rounds
one_run() {   # one_run ROUND ARM
  local r=$1 arm=$2 a tag mp
  a=$(addr_for "$arm"); tag="$OUT/r${r}_${arm}"
  vm "bash ~/testbed/server.sh start $a" > "$tag.server.txt" 2>&1
  if [ "$arm" = ssh ]; then start_tunnel; fi
  vm "LC_ALL=C mpstat 1 $DUR" > "$tag.mpstat.txt" 2>&1 &
  mp=$!
  sleep 1
  iperf3 -c "$a" -p 5201 -t "$DUR" -J > "$tag.iperf.json" 2> "$tag.iperf.err"
  wait "$mp"
  sleep 2
  python3 "$HOME/testbed/rtt.py" "$a" 7000 "$PROBES" > "$tag.rtt.json" 2> "$tag.rtt.err"
  if [ "$arm" = ssh ]; then stop_tunnel; fi
  vm "bash ~/testbed/server.sh stop" > /dev/null 2>&1
}

for r in $(seq 1 "$REPS"); do
  case $((r % 3)) in
    1) order="direct ssh tailscale" ;;
    2) order="ssh tailscale direct" ;;
    *) order="tailscale direct ssh" ;;
  esac
  for arm in $order; do one_run "$r" "$arm"; done
  echo "round $r/$REPS done ($order)"
done
echo "Finished: $OUT"
