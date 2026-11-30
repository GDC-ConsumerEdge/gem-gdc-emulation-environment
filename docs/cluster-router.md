# GEM Cluster Router

Every GEM cluster ships with its own router VM (`<cluster>-router`) provisioned
by [`terraform/cluster`](../terraform/cluster/cluster-router.tf) and configured
during [`ansible/create-cluster.yaml`](../ansible/create-cluster.yaml). The
router attaches to both the GCP VPC underlay and that cluster's primary and
secondary VXLAN overlays, which lets your workstation reach MetalLB LoadBalancer
VIPs and secondary-network addresses that are invisible to GCP routing.

You reach services on a cluster with
[`scripts/gem-tunnel.sh`](../scripts/gem-tunnel.sh), which opens SSH local port
forwards through `<cluster>-router` over Identity-Aware Proxy. Any address on
the cluster's primary or secondary overlays is reachable, including KubeVirt VMs
attached to a secondary network. A workload that only has a pod-network address
is not.

## Why each cluster has its own router

On physical GDC Connected hardware, servers connect to a local top-of-rack
switch or store router, so MetalLB VIPs and secondary VLANs are directly
routable on that site's network.

GEM emulates those L2 segments with VXLAN tunnels over a flat GCP VPC. Overlay
addresses exist only inside the tunnels, so GCP's VPC has no route to them. Each
cluster's `<cluster>-router` VM solves this by sitting on both the VPC underlay
and that cluster's VXLAN overlays, allowing `sshd` on the router to open TCP
connections to any overlay address and forward them back to your laptop over
SSH.

Giving each cluster its own router isolates its routing table and lifecycle:

- Two clusters can reuse identical secondary VLAN CIDRs and gateway addresses
  without colliding on a shared host.
- Interface names on `<cluster>-router` match the cluster nodes (`vxlan0` and
  `gdcenet0.<vlan_id>`), avoiding 15-character name truncation and prefix
  collisions.
- Destroying a cluster destroys `<cluster>-router` with it, so no orphaned
  overlay interfaces or GCS sync state remain behind.

## Architecture

The diagram follows one request from your laptop through `<cluster>-router` to a
pod, naming each hop that makes an unroutable overlay address reachable:

```mermaid
flowchart LR
    DEV["Developer laptop (localhost:8080)"]
    IAP["IAP tunnel (35.235.240.0/20 to :22)"]
    RT["cluster-router (sshd relays the forward)"]
    OVL["VXLAN overlay (UDP 4789, MTU 1410)"]
    VIP["MetalLB VIP (10.200.X.50 to .70)"]
    SVC["Service and Pods"]

    DEV --> IAP --> RT --> OVL --> VIP --> SVC
```

The cluster router has one GCE network interface. Its overlay interfaces are
virtual `systemd-networkd` VXLAN devices layered on top of it:

| Interface            | Address                                                                 |
| :------------------- | :---------------------------------------------------------------------- |
| GCE NIC (underlay)   | Ephemeral internal IP in the subnet CIDR, `10.10.0.0/24` by default     |
| `vxlan0`             | `10.200.<cluster-hash>.254/24`, host octet `254`                        |
| `gdcenet0.<vlan_id>` | The secondary network's `gateway` address, for example `172.16.12.1/24` |

On a secondary network, the cluster router takes the network's `gateway` address
rather than a host offset, because it emulates the top-of-rack switch that acts
as the default gateway on physical hardware. Cluster nodes take
`<subnet>.<host_octet>` using host octets `2`, `3`, and `4`.

### MTU and MSS

GCP caps VPC MTU at 1460 bytes and VXLAN adds 50 bytes of encapsulation
overhead, so every overlay interface uses an MTU of 1410.

Setting the MTU alone is not enough. The `vxlan` role installs a per-cluster
systemd oneshot unit, `vxlan-tcpmss-<cluster_name>.service`, that clamps the TCP
Maximum Segment Size (MSS) on `vxlan0` and every `gdcenet0.<vlan_id>` interface.
Without MSS clamping, large TLS payloads drop silently and handshakes appear to
hang.

```bash
# Clamping rule installed per overlay interface by vxlan-tcpmss-<cluster>.service
iptables -t mangle -A POSTROUTING -p tcp --tcp-flags SYN,RST SYN \
  -o <iface> -j TCPMSS --clamp-mss-to-pmtu
```

### Lifecycle and configuration

You do not provision or configure `<cluster>-router` separately.
[`terraform/cluster/cluster-router.tf`](../terraform/cluster/cluster-router.tf)
creates `<cluster>-router` alongside the three cluster nodes, and
[`ansible/create-cluster.yaml`](../ansible/create-cluster.yaml) runs the
[`cluster_router`](../ansible/roles/cluster_router/tasks/main.yaml) and
[`vxlan`](../ansible/roles/vxlan/tasks/main.yaml) roles against it before
deploying the cluster.

By default, `<cluster>-router` is an `e2-small` instance on Ubuntu 24.04 with a
20 GB balanced boot disk, no external IP, an ephemeral internal IP, and
`can_ip_forward` enabled. Override the machine type with
`-var="router_machine_type=..."` when applying `terraform/cluster`.

Unlike `gem-admin-ws`, `<cluster>-router` does not sync overlay files through
GCS because it serves a single cluster and shares that cluster's lifecycle. If
you recreate `<cluster>-router`, re-run `ansible-playbook restore-vxlan.yaml`
with `CLUSTER_NAME` set to rebuild its VXLAN interfaces, forwarding database
entries, and TCP MSS clamping unit.

## Reaching a service

Run [`scripts/gem-tunnel.sh`](../scripts/gem-tunnel.sh) from your local machine
and pass `--cluster <cluster_name>` (or export `CLUSTER_NAME`). The script
resolves each target, builds a `gcloud compute ssh --tunnel-through-iap` command
against `<cluster>-router` with one `-L` forward per target, and runs it:

```bash
# Forward a MetalLB VIP listening on TCP 7523 to http://localhost:8080
./scripts/gem-tunnel.sh --cluster gem-cluster-1 --http 10.200.145.50:7523

# Resolve a Service by namespace/name using your local kubectl
./scripts/gem-tunnel.sh --cluster gem-cluster-1 --http default/my-web-service

# Forward RDP and VNC to two different VM IPs at once
./scripts/gem-tunnel.sh --cluster gem-cluster-1 --rdp 10.200.145.51 --vnc 10.200.145.52

# Choose the local port explicitly
./scripts/gem-tunnel.sh --cluster gem-cluster-1 --http 10.200.145.50:80=8888

# Print the gcloud command instead of running it
./scripts/gem-tunnel.sh --cluster gem-cluster-1 --http 10.200.145.50 --print
```

Every forwarding flag is repeatable and takes a spec of the form
`<ip|namespace/service>[:<remote_port>][=<local_port>]`. The flag sets the
default ports:

| Flag       | Default remote port | Local port base | Notes                        |
| :--------- | :------------------ | :-------------- | :--------------------------- |
| `--http`   | 80                  | 8080            |                              |
| `--rdp`    | 3389                | 13389           |                              |
| `--ssh`    | 22                  | 2222            |                              |
| `--vnc`    | 5900                | 15900           |                              |
| `--tunnel` | none                | 9000            | The remote port is mandatory |

Connection details default to your environment: the cluster from `$CLUSTER_NAME`
(which maps to `<cluster>-router`), the project from `$PROJECT_ID` or
`gcloud config`, the zone from `$GEM_GCP_ZONE`, `$CLOUDSDK_COMPUTE_ZONE`, or
`gcloud config`, and the SSH user `gem`. Use `--cluster`, `--router`,
`--project-id`, `--zone`, and `--user` to override those values. Run
`./scripts/gem-tunnel.sh --help` for the full usage.

> [!WARNING]
> Only Kubernetes Services of type `LoadBalancer` with an assigned MetalLB
> external IP work with `gem-tunnel.sh`. `ClusterIP` addresses live on a range
> that `<cluster>-router` has no route to.

## Troubleshooting

### `connect failed: No route to host`

The router cannot reach the overlay. The usual cause is a recreated
`<cluster>-router` VM that received a new internal IP. Because each `.netdev`
file encodes the host's underlay IP in `Local=` and every peer's `.network` file
carries static `BridgeFDB` entries, recreating the VM leaves stale underlay IPs
across the cluster.

Compare the VM's live internal IP with the `local` address bound to `vxlan0`:

```bash
# Check the router VM's current underlay IP
gcloud compute instances describe "${CLUSTER_NAME}-router" \
  --zone="${GEM_GCP_ZONE}" --project="${PROJECT_ID}" \
  --format="value(networkInterfaces[0].networkIP)"

# On <cluster>-router, inspect the local underlay IP bound to vxlan0
ip -d link show dev vxlan0
```

If the addresses do not match, regenerate the VXLAN mesh across the cluster from
your local machine:

```bash
# Re-template VXLAN configs and FDB peers across the cluster
cd ansible
CLUSTER_NAME=your-cluster-name ansible-playbook restore-vxlan.yaml
```

Then delete the stale links on `<cluster>-router` so `systemd-networkd`
recreates them with the updated `Local=` address:

```bash
# Delete stale VXLAN devices and reload systemd-networkd on <cluster>-router
sudo ip link delete vxlan0
sudo systemctl restart systemd-networkd
```

### Traffic flows one way, or stops after a rebuild

A recreated `<cluster>-router` generates a new virtual MAC address, while
cluster nodes still cache the previous neighbor entry. Flush the ARP table on
the cluster nodes:

```bash
# Inspect and flush stale neighbor entries on a cluster node
ip neigh show dev vxlan0
sudo ip neigh flush dev vxlan0
```

### TLS handshakes hang or large responses stall

MSS clamping is missing on `<cluster>-router`. Verify the systemd unit and
`iptables` mangle rules:

```bash
# Check the TCP MSS clamping service and active mangle rules
systemctl status "vxlan-tcpmss-${CLUSTER_NAME}"
sudo iptables -t mangle -S POSTROUTING
```

Re-run `CLUSTER_NAME=${CLUSTER_NAME} ansible-playbook restore-vxlan.yaml` from
`ansible/` to reinstall the unit.

### Ansible cannot find `cluster_router_host`

`ansible/inventory.sh` reads `cluster_router_name` and `cluster_router_ip` from
`clusters/${CLUSTER_NAME}/state` in GCS. It emits an empty `cluster_router`
group if the cluster Terraform state does not contain those outputs yet. Verify
what the dynamic inventory returns:

```bash
# Inspect the cluster_router inventory group and host variables
cd ansible
PROJECT_ID=${PROJECT_ID} CLUSTER_NAME=${CLUSTER_NAME} ./inventory.sh | jq '.cluster_router'
PROJECT_ID=${PROJECT_ID} CLUSTER_NAME=${CLUSTER_NAME} ./inventory.sh | jq '._meta.hostvars.cluster_router_host'
```

If the entire inventory returns `{}`, check that `admin-workstation/state`
exists in GCS, because `inventory.sh` exits early when it cannot find
`gem-admin-ws`.

## Files on disk

The table lists the networking files managed on `<cluster>-router`:

| Path                                                  | Purpose                              |
| :---------------------------------------------------- | :----------------------------------- |
| `/etc/systemd/network/10-vxlan0.{netdev,network}`     | Primary VXLAN overlay interface      |
| `/etc/systemd/network/10-gdcenet0.*.{netdev,network}` | Secondary network interface per VLAN |
| `/etc/systemd/system/vxlan-tcpmss-<cluster>.service`  | TCP MSS clamping for all overlays    |
| `/etc/modules-load.d/gem-router.conf`                 | Loads the `vxlan` kernel module      |

## Related documentation

- [GEM Networking](gem-networking.md) covers the VPC layout and VXLAN overlay
  addressing scheme.
- [Secondary Networks](secondary-networks.md) covers the per-VLAN segments that
  `<cluster>-router` gateways.
- [Admin Workstation](admin-workstation.md) covers the shared `gem-admin-ws`
  control host.
