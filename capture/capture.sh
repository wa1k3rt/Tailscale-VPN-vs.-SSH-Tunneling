#!/usr/bin/env bash
# Captures each arm on the VM's virtual port (run on the Proxmox host).
# Output: direct.pcap, ssh.pcap, tailscale.pcap (300 packets each).
set -u
IF=tap100i0; VM=192.168.1.3; TS=100.79.30.88
KEY='-i /root/.ssh/testbed_ed25519 -o BatchMode=yes'
C()   { pct exec 102 -- bash -c "$1"; }
srv() { C "ssh $KEY walker@$VM 'bash ~/testbed/server.sh $1' >/dev/null"; }
cap() { timeout 20 tcpdump -i $IF -s 256 -c 300 -w "$1.pcap" "$2" 2>/dev/null & sleep 1; }

# Direct TCP
srv "start $VM"; cap direct "tcp port 5201"
C "iperf3 -c $VM -t 2 >/dev/null"; wait; srv stop

# SSH local forwarding
srv "start 127.0.0.1"; cap ssh "tcp port 22 and host 192.168.1.22"
C "ssh $KEY -f -N -L 5201:127.0.0.1:5201 walker@$VM; sleep 1; iperf3 -c 127.0.0.1 -t 2 >/dev/null; pkill -f -- '-L 5201:127.0.0.1:5201'"
wait; srv stop

# Tailscale
srv "start $TS"; cap tailscale "udp port 41641"
C "iperf3 -c $TS -t 2 >/dev/null"; wait; srv stop
ls -l *.pcap

# Summarize what an on-path observer can read (public IPv6 prefix redacted):
# for f in direct ssh tailscale; do
#   echo "== $f: packets=$(tcpdump -r $f.pcap 2>/dev/null | wc -l)  readable iperf3 JSON=$(tcpdump -nn -A -r $f.pcap 2>/dev/null | grep -c '"tcp"')"
# done
# tcpdump -nn -A -r direct.pcap | grep -m1 -oE '\{"tcp".{0,100}'
# tcpdump -nn -A -r ssh.pcap | grep -oE 'SSH-2\.0-[A-Za-z0-9_.-]+' | sort -u
# tcpdump -nn -r tailscale.pcap | head -5
