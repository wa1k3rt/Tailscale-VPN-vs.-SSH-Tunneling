# Tailscale VPN vs. SSH Tunneling — Testbed and Data

Artifacts for "Tailscale VPN vs. SSH Tunneling: Evaluating Remote Access Performance
and Security in Private Environments" (CAP5150, UCF, Fall 2026).

## Testbed
- Host: Proxmox VE 9.2.9 on bare metal (Dell OptiPlex 5090 SFF, Intel i7-10700, 16 GB RAM, 256 GB SSD)
- Server: VM 100, Ubuntu 26.04.1, kernel 7.0.0-44, 4 vCPU (x86-64-v2-AES), 4 GB RAM
- Client: LXC 102, Tailscale VPN, Debian 12, 4 cores, 512 MB RAM
- Client and server share one Linux bridge (vmbr0) on the same host

## Arms (same client and server)
| Arm | Client target | Server bind |
|---|---|---|
| Direct TCP | 192.168.1.3 | 192.168.1.3 |
| SSH Tunneling (`ssh -L`) | 127.0.0.1 via tunnel | 127.0.0.1 |
| Tailscale VPN | 100.79.30.88 | 100.79.30.88 |

## Repository layout
| Location | Contents |
|---|---|
| **Scripts (top level)** | |
| `server.sh` | On the server: starts iperf3 and a socat echo server bound to one address |
| `run_arms.sh` | On the client: N rounds x 3 arms, rotated order, 30 s iperf3, 1000 idle RTT probes, server CPU via mpstat, path and listener evidence |
| `rtt.py` | Idle request/reply RTT over one persistent TCP connection |
| `analyze.py` | Produces `summary.csv`, `table.tex`, `results.pdf/png` from one results folder |
| **Experiment 1: clean path (`clean/`)** | 10 rounds per arm, no impairment |
| `clean/summary.csv`, `table.tex`, `results.png/pdf` | Per-run metrics, LaTeX table, figure |
| `clean/session.txt`, `ssh_cipher.txt` | Versions, routes, Tailscale path type, negotiated SSH cipher |
| `clean/listeners_*.txt` | Server listening sockets with no test servers and for each arm |
| `clean/baseline_mpstat.txt` | Idle server CPU baseline |
| `clean/full_run.log` | Run progress log showing all 10 rounds and the rotated order |
| `clean/testbed-public.tar.gz` | All raw per-run files (iperf3 JSON, mpstat, RTT JSON) |
| **Experiment 2: degraded path (`degraded/`)** | 5 rounds per arm, +10 ms delay and 0.5% loss on each virtual link |
| `degraded/summary.csv`, `table.tex`, `results.png/pdf`, `session.txt` | Same outputs as Experiment 1 |
| `degraded/degraded-public.tar.gz` | All raw per-run files |
| **Experiment 3: packet capture (`capture/`)** | 300 packets per arm captured on the server's virtual port |
| `capture/capture.sh` | On the Proxmox host: captures 300 packets per arm on the server's virtual port with tcpdump |
| `capture/capture_summary.txt` | What an on-path observer can read for each arm |

## Results

### Experiment 1: clean path (median of 10 runs)
| Arm | Throughput (Gbit/s) | Idle RTT (µs) | Server CPU (s/GB) |
|---|---|---|---|
| Direct TCP | 46.29 | 165 | 0.170 |
| SSH Tunneling | 4.89 | 266 | 1.811 |
| Tailscale VPN | 6.61 | 284 | 3.532 |

![Results](clean/results.png)

Figure labels were updated to match the paper's terminology; the data is unchanged.

### Experiment 2: degraded path (+20 ms RTT, ~1% loss; median of 5 runs)
| Arm | Throughput (Gbit/s) | Idle RTT (ms) | Server CPU (s/GB) |
|---|---|---|---|
| Direct TCP | 0.04 | 20.25 | 0.61 |
| SSH Tunneling | 0.02 | 20.45 | 3.57 |
| Tailscale VPN | 0.03 | 20.51 | 8.69 |

Impairment applied on the Proxmox host to both guests' virtual links:
```
tc qdisc replace dev tap100i0  root netem delay 10ms loss 0.5% limit 100000
tc qdisc replace dev veth102i0 root netem delay 10ms loss 0.5% limit 100000
```

### Experiment 3: what an on-path observer sees
| Arm | Readable on the wire |
|---|---|
| Direct TCP | iperf3 control message in plaintext (test parameters) |
| SSH Tunneling | Only the version banners (`SSH-2.0-OpenSSH_10.2p1` / `_9.2p1`), then encrypted TCP/22 |
| Tailscale VPN | Only UDP/41641 datagrams; no inner addresses, ports, or payload |

## Reproduce

### 1. Install Proxmox VE on bare metal
1. Download the Proxmox VE 9.x ISO from https://www.proxmox.com/en/downloads
2. Write it to a USB drive (Rufus on Windows in DD mode, or balenaEtcher).
3. In BIOS/UEFI, enable **Intel VT-x** and **VT-d**, then boot from the USB.
4. Choose **Install Proxmox VE (Graphical)**, select the target disk, set country/time zone,
   root password, and a static management IP (e.g. `192.168.1.51/24`, gateway `192.168.1.1`).
5. After reboot, open `https://<HOST_IP>:8006` and log in as `root` (realm: Linux PAM).
6. Optional: under **Updates > Repositories**, add the `no-subscription` repository and disable
   the `enterprise` ones, then run `apt update && apt full-upgrade` in the host shell.

### 2. Create the server VM and client container
Download the installation media onto the host:
- **Ubuntu 26.04 Desktop ISO**: `local` storage > **ISO Images** > **Download from URL**
- **Debian 12 container template**: `local` storage > **CT Templates** > **Templates** > `debian-12-standard`

Then create both guests in the web UI (**Create VM** / **Create CT**) or from the host shell:

```
# Server VM (ID 100): Ubuntu Desktop, 4 vCPU, 4 GB RAM, 35 GB disk, bridge vmbr0
qm create 100 --name ubuntu --memory 4096 --cores 4 --cpu x86-64-v2-AES \
  --net0 virtio,bridge=vmbr0 --scsihw virtio-scsi-single \
  --scsi0 local-lvm:35 --ide2 local:iso/<UBUNTU_ISO>,media=cdrom \
  --boot order='scsi0;ide2' --agent 1
qm start 100        # finish the Ubuntu installer in the VM console

# Client container (ID 102): Debian 12, 4 cores, 512 MB RAM, bridge vmbr0, TUN for Tailscale
pct create 102 local:vztmpl/<DEBIAN12_TEMPLATE> --hostname tailscale \
  --cores 4 --memory 512 --rootfs local-lvm:8 \
  --net0 name=eth0,bridge=vmbr0,ip=192.168.1.22/24,gw=192.168.1.1 \
  --unprivileged 1 --features nesting=1
echo 'lxc.cgroup2.devices.allow: c 10:200 rwm' >> /etc/pve/lxc/102.conf
echo 'lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file' >> /etc/pve/lxc/102.conf
pct start 102
```

The two `lxc.` lines give the container `/dev/net/tun`, which Tailscale needs to create `tailscale0`.
Give the VM a LAN address on the same subnet (DHCP or static).

### 3. Server (VM) setup

```
sudo apt install -y iperf3 socat sysstat openssh-server
sudo systemctl disable --now iperf3            # harness starts its own servers
sudo systemctl disable --now apt-daily.timer apt-daily-upgrade.timer
sudo ufw default deny incoming
sudo ufw allow from <LAN_SUBNET> to any port 22,5201,7000 proto tcp
sudo ufw allow from <LAN_SUBNET> to any port 41641 proto udp
sudo ufw allow in on tailscale0 to any port 5201,7000 proto tcp
sudo ufw enable
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up                               # no extra flags
mkdir -p ~/testbed                              # copy server.sh here
```

### 4. Client (LXC) setup

```
apt install -y iperf3 python3-matplotlib tmux    # answer "No" to the iperf3 daemon prompt
curl -fsSL https://tailscale.com/install.sh | sh && tailscale up
ssh-keygen -t ed25519 -f ~/.ssh/testbed_ed25519 -N ""
ssh-copy-id -i ~/.ssh/testbed_ed25519.pub <USER>@<SERVER_LAN_IP>
```

### 5. Verify the paths

```
tailscale ping -c 3 <SERVER_TAILSCALE_IP>       # must say "via <ip>:41641", not DERP
ip route get <SERVER_LAN_IP>                    # must use the LAN interface
ip route get <SERVER_TAILSCALE_IP>              # must use tailscale0
```

### 6. Run and analyze (on the client)
Edit `VM_LAN` and `VM_TS` at the top of `run_arms.sh` to match your server
(and replace the server username `walker` if yours differs), then:

```
tmux new -s run
DUR=30 REPS=10 bash run_arms.sh 2>&1 | tee full_run.log
python3 analyze.py results/RUN_FOLDER 4
```

For Experiment 2, apply the `tc` commands above on the Proxmox host, run with `REPS=5`,
then remove the impairment:
```
tc qdisc del dev tap100i0 root
tc qdisc del dev veth102i0 root
```

For Experiment 3, run `bash capture/capture.sh` on the Proxmox host (as root).

## Versions
Proxmox VE 9.2.9; iperf3 3.12 (client) / 3.20 (server); OpenSSH 9.2p1 (client) / 10.2p1 (server);
Tailscale 1.104.7 (both); SSH cipher `chacha20-poly1305@openssh.com`.

## Limitations
- Client and server run on one host, so results reflect protocol overhead, not physical network speed.
- Server CPU only; client-side cost (ssh, tailscaled) was not measured.
- Tailscale used a direct peer path (UDP 41641), not a DERP relay.
- netem drops whole kernel packets; tunnel packet sizes differ, so degraded results are indicative only.
- Raw `.pcap` files are not published because they contain the public IPv6 address.

## Privacy
The public IPv6 prefix was replaced with `2001:db8:0:1` (documentation range).
SHA256 of `testbed-public.tar.gz`:
`8c25e6b4a70dba4ec0a50fbb8f52b68dd3bb732003e3bdcc32f2c99ce82d53d3`
