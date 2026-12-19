# Architecture: every resource, why it exists, how it connects (Section 7)

One environment = one resource group with a network, a container registry,
a Kubernetes cluster and the identities and permissions that tie them
together. **dev** and **prod** are the same code with different values
(`dev/env.hcl`, `prod/env.hcl`). Names follow `<type>-lopez-<env>-eus2`.

| | dev | prod |
|---|---|---|
| VNet | `10.10.0.0/16` | `10.20.0.0/16` |
| AKS nodes | 1 x Standard_D2als_v7 | 2 x Standard_D2als_v7 |
| Deployed | yes, including ACR and the app identity; AKS only for test windows (cost) | code only |

Both are defined in code; only one runs at a time, and the expensive parts
(AKS) only on presentation day, to keep costs down.

## The picture

```mermaid
flowchart TB
  subgraph RG["Resource group rg-lopez-dev-eus2"]
    subgraph VNET["VNet vnet-lopez-dev-eus2 10.10.0.0/16"]
      SAKS["Subnet snet-aks 10.10.1.0/24<br/>AKS nodes"]
      SEP["Subnet snet-endpoints 10.10.2.0/24<br/>private connections (later)"]
    end
    NSGA["NSG nsg-...-aks<br/>allow 80/443 from Internet"]
    NSGE["NSG nsg-...-endpoints<br/>allow 443 from VNet, deny rest"]
    RT["Route table rt-lopez-dev-eus2<br/>0.0.0.0/0 to Internet<br/>10.20.0.0/16 dropped"]
    ID["Managed identity id-lopez-dev-eus2-aks<br/>(AKS control plane)"]
    AKS["AKS aks-lopez-dev-eus2"]
    ACR["ACR acrlopezdeveus2"]
  end
  subgraph MC["Node resource group MC_... (created and managed by AKS)"]
    VMSS["Node VMs (scale set)"]
    LB["Load balancer + public IP"]
    KID["Kubelet identity<br/>(nodes)"]
  end
  NSGA -. attached to .-> SAKS
  NSGE -. attached to .-> SEP
  RT -. attached to .-> SAKS
  RT -. attached to .-> SEP
  ID -- "Network Contributor<br/>on subnet + route table" --> SAKS
  AKS -- runs as --> ID
  AKS -- nodes placed in --> SAKS
  AKS --> MC
  KID -- "AcrPull<br/>(only this registry)" --> ACR
  VMSS -- pull images --> ACR
  USERS(("Users")) -- "HTTP/HTTPS" --> LB --> VMSS
```

## Build order (dependencies)

Terragrunt reads the `dependency` / `dependencies` blocks and builds in this
order; destroy runs it backwards. If a step fails, everything after it that
depends on it is skipped.

```mermaid
flowchart LR
  RG[resource-group] --> VNET[network/vnet] --> SUB[network/subnets/*]
  RG --> NSG[network/nsgs/*] --> RULE[network/nsg-rules/*]
  RG --> RT[network/route-table] --> ROUTE[network/routes/*]
  SUB --> NA[nsg-associations/*]
  NSG --> NA
  SUB --> RTA[route-table-associations/*]
  RT --> RTA
  RG --> IDN[identities/aks]
  IDN --> RA1[role-assignments/aks-network-contributor-*]
  SUB --> RA1
  RT --> RA1
  RG --> ACR[acr]
  NA --> AKS[aks]
  RTA --> AKS
  RA1 --> AKS
  IDN --> AKS
  AKS --> RA2[role-assignments/aks-kubelet-acr-pull]
  AKS --> POOL[aks-node-pools/apppool]
  SUB --> POOL
  ACR --> RA2
```

## Each resource

### Resource group `rg-lopez-<env>-eus2`
- **What:** a folder for Azure resources. Free.
- **Why:** everything for one environment lives together, shares tags
  (`environment`, `managed_by`, `project`, `repo`) and could be deleted together.
- **Depends on:** nothing. Everything else depends on it.

### Virtual network `vnet-lopez-<env>-eus2`
- **What:** a private network in Azure: `10.10.0.0/16` (dev), `10.20.0.0/16` (prod). Free.
- **Why:** the cluster's nodes need private IP addresses and a boundary we control.
- **Why these ranges:** they don't overlap each other or AKS's internal
  ranges, so the two environments could be connected later without
  renumbering.
- **Depends on:** resource group.

### Subnets `snet-aks`, `snet-endpoints`
- **What:** slices of the VNet. Free.
- `snet-aks` (`x.x.1.0/24`): the AKS **nodes** get their IPs here. With Azure
  CNI **Overlay**, pods get IPs from a separate private range
  (AKS default `10.244.0.0/16`), so a /24 (251 usable addresses) is plenty.
- `snet-endpoints` (`x.x.2.0/24`): reserved for private connections to Azure
  services; has a **Storage service endpoint**, so a storage account can be
  locked to this subnet.
- **Why two:** different jobs get different security rules.
- **Depends on:** VNet.

### Network security groups (NSGs) and their rules
- **What:** firewalls attached to subnets. Free. Rules are checked by
  **priority** (lower number first); the first match wins. Azure adds
  default rules at 65000+ (allow inside the VNet, allow outbound, deny
  other inbound).
- `nsg-...-aks`: **allow-web-inbound** (100): TCP 80/443 from the Internet,
  so users can reach the app through the AKS load balancer.
- `nsg-...-endpoints`: **allow-https-from-vnet** (100) lets resources in the
  VNet reach private endpoints on 443; **deny-other-vnet-inbound** (4000)
  blocks everything else from the VNet. Inbound from the Internet is
  already denied by Azure's defaults.
- **Depends on:** resource group (NSG); NSG (rules).

### Route table `rt-lopez-<env>-eus2` and its routes
- **What:** tells the subnets where to send traffic. Free.
- **default-to-internet** `0.0.0.0/0 -> Internet`: outbound traffic
  (pulling images, OS updates) leaves through Azure's internet edge.
- **block-other-environment** `10.20.0.0/16 -> None` (in dev; the opposite
  in prod): traffic to the other environment is **dropped**, so dev can never
  reach prod even if the networks were ever connected.
- **Depends on:** resource group (table); table (routes).

### Subnet associations (4)
- **What:** the links that attach an NSG or route table to a subnet. Free.
  Without them the NSGs and routes exist but protect nothing.
- `nsg-associations/aks`, `nsg-associations/endpoints`,
  `route-table-associations/aks`, `route-table-associations/endpoints`.
- **Separate units** so one can change without recreating the subnet.
- **Depends on:** the subnet and the NSG / route table.

### Managed identity `id-lopez-<env>-eus2-aks`
- **What:** an Azure identity with no password; Azure hands out short-lived
  tokens to whatever runs as it. Free.
- **Why:** the AKS **control plane** runs as it, to manage the load
  balancer, node network cards and routes in **our** subnet.
- **Why user-assigned:** it exists *before* the cluster, so its permissions
  can be granted first. (A system-assigned identity is born with the
  cluster, too late.)
- **Depends on:** resource group.

### Role assignments (Azure RBAC)
A role assignment = **who** (identity) + **what** (role) + **where** (scope).
Every scope is as small as possible.

| Assignment | Who | Role | Where | Why |
|---|---|---|---|---|
| `aks-network-contributor-subnet` | AKS identity | Network Contributor | `snet-aks` only | AKS joins nodes and the load balancer to our subnet |
| `aks-network-contributor-route-table` | AKS identity | Network Contributor | the route table only | We bring our own route table; AKS must be allowed to use it |
| `aks-kubelet-acr-pull` | **kubelet** identity (nodes) | **AcrPull** | the registry only | Nodes download images; can't push or delete |

The pipeline itself may only hand out the roles this repo assigns: its
"RBAC Administrator" permission has a condition limiting it to Network
Contributor, AcrPull, AcrPush, AKS Cluster User Role, AKS RBAC Writer and
AKS RBAC Reader (`bootstrap/oidc-setup.sh`). It can never assign Owner, or give itself more.

### App pipeline identity `id-lopez-<env>-eus2-github-app` (Section 9)
- **What:** a managed identity with a **federated credential**: GitHub
  Actions jobs of `python-demo-app`, running in the GitHub environment of the
  same name (`dev` / `prod`), sign in as it with OIDC. No secret.
- **Exact trust:** subject
  `repo:Jlopezorg0114@366863709/python-demo-app@1489564400:environment:<env>`
  (immutable IDs; see `common.hcl`).
- **Roles (smallest scopes):**

| Assignment | Role | Where | Why |
|---|---|---|---|
| `github-app-acr-push` | AcrPush | this environment's registry | push the built, scanned image |
| `github-app-aks-user` | AKS Cluster User Role | the cluster | get its connection details |
| `github-app-aks-writer` | AKS RBAC Writer | namespace **`default`** only | create/update the app's Deployment, Service, ConfigMap |
| `user-aks-reader` (dev) | AKS RBAC Reader | the cluster | a **person** looks inside with `kubectl get` (read-only, no Secrets). Their object ID comes from the GitHub environment variable `AKS_READER_PRINCIPAL_ID`, never from this public repo |
| `github-app-acr-pull-dev` (prod only) | AcrPull | the **dev** registry | read the tested image to promote it to prod, by digest |

- **Why `default`:** no built-in AKS role below Cluster Admin may create
  namespaces, so the app uses the namespace every cluster has, and the
  pipeline gets write access to that namespace only.
- **Created by** this repo's pipeline like everything else; the AKS roles are
  gated with AKS (`deploy_aks`).

### Container registry (ACR) `acrlopez<env>eus2`
- **What:** a private Docker image store. Basic tier, about $5/month.
- **Why:** the app's images are built and scanned in GitHub Actions, pushed
  here, and pulled by AKS.
- **Security:** **admin user off** (no shared username/password) and
  **anonymous pull off**. Every push or pull needs an Entra ID identity:
  GitHub Actions pushes with OIDC; AKS pulls with its kubelet identity.
- **Public network access on:** GitHub's runners push over the internet.
  Locking it to private networks needs the Premium tier (~$50/month).
- **Name:** globally unique, letters and digits only (no dashes).
- **Depends on:** resource group.

### AKS cluster `aks-lopez-<env>-eus2`
- **What:** managed Kubernetes. The **control plane** (API server,
  scheduler) is run by Azure (Free tier: no charge). The **nodes** are VMs
  that run our containers (billed per hour).
- **In our network:** `vnet_subnet_id` puts the nodes in `snet-aks`, so our
  NSG, route table and routes apply to them.
- **Networking:** Azure CNI **Overlay** with **Cilium** (nodes get subnet IPs,
  pods a private overlay range; Cilium enforces Kubernetes NetworkPolicies).
  Services use AKS's default `10.0.0.0/16` (DNS `10.0.0.10`) inside the
  cluster only. Outbound traffic and incoming web traffic use a Standard
  **load balancer** with a public IP.
- **Sign-in:** Entra ID + Azure RBAC for Kubernetes; **local accounts
  disabled**, so no static admin kubeconfig exists.
- **Workload identity + OIDC issuer:** pods can sign in to Azure as a
  managed identity later, without secrets.
- **Upgrades:** patch versions and node OS images update automatically;
  minor versions (1.36 -> 1.37) only when we change the code.
- **Node resource group (`MC_...`):** AKS creates and owns a second resource
  group for the node VMs (scale set), their disks, the load balancer, the
  public IP and the **kubelet identity**. Don't edit it by hand; it's
  deleted with the cluster.
- **Depends on:** resource group, subnet, identity, **and** (order only)
  both subnet associations and both network role assignments, so the subnet
  is fully configured and AKS has permission **before** creation.
- **Cost guard:** excluded from apply/destroy unless the pipeline's
  **deploy_aks** box is ticked; applying it any other way fails with
  "BLOCKED".

### AKS node pools: `system` + `aks-node-pools/apppool`
- **What:** two groups of VMs, both `Standard_D2pls_v7` (Arm64, 2 vCPU /
  4 GiB), 30 GB Managed OS disk, no autoscaler, Regular (not Spot).
  - `system` (the cluster's default pool, 1 node) is **system-only**: the
    taint `CriticalAddonsOnly=true:NoSchedule` keeps app pods off it, so it
    only runs Kubernetes' own pods (DNS, metrics, network).
  - `apppool` (a **User** pool) runs the app: 1 node in dev, 2 in prod.
- **Why Arm64:** the low-cost spec. Images must be built for
  `linux/arm64` (the app pipeline builds on a native Arm runner), and the
  app's Deployment has `nodeSelector: kubernetes.io/arch: arm64`.
- **Why v7, not v5:** the spec named `Standard_D2pls_v5`, but that size is
  not offered to this subscription (quota 0). v7 is the same shape.
- **Why not Spot:** Spot is about 80% cheaper, but Azure can evict the node
  at any time, which could take the app down during the presentation.
  Regular costs about $1.70 a day more and is never evicted. (The
  `kubernetes-node-pool` module supports Spot; it's one setting in
  `env.hcl`.)
- **Depends on:** the cluster and the AKS subnet. Gated by **deploy_aks**
  like the cluster.

## How the pieces talk to each other

1. **A user opens the app:** Internet -> AKS load balancer public IP ->
   NSG `nsg-...-aks` allows TCP 80/443 -> a node in `snet-aks` -> the pod.
2. **A node pulls an image (no registry passwords):**
   1. kubelet on the node asks Azure for a token **as the kubelet identity**;
   2. it presents the token to ACR;
   3. ACR checks Azure RBAC: kubelet identity has **AcrPull** on this
      registry -> allowed;
   4. the image travels over the outbound route (`0.0.0.0/0 -> Internet`)
      through the load balancer.
3. **AKS manages its network:** the control plane, as
   `id-...-aks`, updates the load balancer and node network settings in
   `snet-aks` and uses the route table, allowed by its two **Network
   Contributor** assignments.
4. **dev can't reach prod:** a packet to `10.20.0.0/16` matches
   `block-other-environment` -> next hop **None** -> dropped.
5. **The pipeline builds it all:** GitHub Actions signs in with OIDC as the
   environment's own identity (`gh-terraform-azure-live-<env>`), with no
   secret, and Terraform state lives in `stlopeztfstate001/tfstate-<env>`.

## Running it (cost control)

| Goal | Workflow, choices |
|---|---|
| See what would change (free) | **Terragrunt plan**, dev, `.` |
| Deploy the free parts | **Terragrunt apply**, dev, `.` (AKS excluded) |
| Deploy the registry | **Terragrunt apply**, dev, `acr` |
| Test window / presentation: deploy AKS + its app pool + its 4 roles | **Terragrunt apply**, dev, `.`, tick **deploy_aks** |
| Afterwards: remove AKS | **Terragrunt destroy**, 6 runs (below) |

Removing only AKS (keep the network, identities and registry): run
**Terragrunt destroy** 6 times, in this order, ticking **deploy_aks** every
time. The 4 role assignments are granted *on* the cluster (or to its node
identity) and the app pool lives *inside* it, so they go first and the
cluster goes last:

1. directory `role-assignments/user-aks-reader`, confirm `destroy dev/role-assignments/user-aks-reader`
2. directory `role-assignments/github-app-aks-writer`, confirm `destroy dev/role-assignments/github-app-aks-writer`
3. directory `role-assignments/github-app-aks-user`, confirm `destroy dev/role-assignments/github-app-aks-user`
4. directory `aks-node-pools/apppool`, confirm `destroy dev/aks-node-pools/apppool`
5. directory `role-assignments/aks-kubelet-acr-pull`, confirm `destroy dev/role-assignments/aks-kubelet-acr-pull`
6. directory `aks`, confirm `destroy dev/aks`

Check afterwards: `az aks list -o table` shows no cluster, and
`az group list -o table` shows no `MC_...` node resource group.

Removing the whole environment: **Terragrunt destroy**, directory `.`,
confirm `destroy dev`, tick **deploy_aks** if AKS exists. The state storage
(`rg-tfstate`) is never touched by the pipeline.
