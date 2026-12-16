<p align="center">
  <img src="docs/images/banner.png" alt="Hexonetes: one native macOS workspace for Kubernetes, VMs, containers, Helm, Terraform, Ansible and registries" width="100%">
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111827?logo=apple">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-arm64-111827">
  <img alt="Swift 6.2" src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white">
  <img alt="SwiftUI and AppKit" src="https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-0A84FF">
</p>

# Hexonetes

Hexonetes is a native macOS workspace for DevOps and MLOps engineers, built by **Hexopan Lab**. It is written in Swift and SwiftUI for Apple silicon, with no Electron and no web view.

One window covers the tools you would otherwise keep in a dozen terminals:

| Area | What you get |
| --- | --- |
| **Kubernetes** | Any number of clusters, live resource tables, YAML editing, logs, exec, port forwards, drain, 29 templates |
| **Observability** | Overview, monitoring, capacity and rightsizing, 22 insight checks, live alerts as notifications |
| **Virtual machines** | SSH hosts with a live dashboard, remote commands and tunnels |
| **Containers** | Docker, Apple containers and containerd, on this Mac or on a remote host |
| **Automation** | Helm, Terraform / OpenTofu and Ansible, with tested templates and streaming consoles |
| **Registries** | Image registries (OCI, Docker Hub, GHCR, ECR, GAR…) and model registries (S3, MLflow, Hugging Face, Kubeflow) |

## Screenshots

**Templates.** 29 parameterized blueprints with a live YAML preview, a server-side dry run and one-click apply.

![Templates page with a parameter form and a live YAML preview](docs/images/templates.png)

| Quick Open (⌘K) | Clusters |
| --- | --- |
| ![Quick Open palette](docs/images/quick-open.png) | ![Clusters page](docs/images/clusters.png) |

**Docker.** Containers, Compose stacks, images, volumes and networks for local engines and remote hosts.

![Docker page](docs/images/docker.png)

**App icons.** 30 icons drawn in code with CoreGraphics. Pick one in Settings and the Dock updates right away.

![The 30 app icons](docs/images/icons.png)

The screenshots are rendered by the app itself; see [Regenerating the images](#regenerating-the-images).

## Contents

- [Quick start](#quick-start)
- [Features](#features)
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Building](#building)
- [Testing](#testing)
- [Project layout](#project-layout)
- [Data, secrets and security](#data-secrets-and-security)
- [Troubleshooting](#troubleshooting)

## Quick start

```bash
git clone git@github.com:Hexopan-Lab/Hexonetes.git && cd Hexonetes
scripts/build-app.sh --install --dock   # build, copy to /Applications, pin to the Dock
open /Applications/Hexonetes.app
```

On first launch, Hexonetes picks up `~/.kube/config` automatically. To add more clusters, go to **Clusters → Add**.

## Features

Open a section for the full list.

<details>
<summary><b>Kubernetes</b></summary>

**Clusters & kubeconfigs**
- Import any number of kubeconfig files (by reference or as a managed copy), paste YAML, or add a cluster by hand.
- Auth methods:
  - bearer token and token file;
  - client certificates (kept in memory, never written to the Keychain);
  - basic auth;
  - exec plugins: EKS `aws`, GKE `gke-gcloud-auth-plugin`, AKS/OIDC `kubelogin`;
  - custom CAs, `insecure-skip-tls-verify` and `tls-server-name`.
- Per-context alias, environment tag (local/dev/staging/prod/ML), color, favorite and default namespace.
- Rename or remove contexts (a backup is kept), export a single context, and edit the raw YAML.
- Switch context from the sidebar, the ⌘K palette, the Dock menu or the menu-bar extra.

**Resources**
- Every built-in kind, plus CRDs found through API discovery.
- Live list+watch tables with sorting, filtering, label selectors and an all-namespaces view.
- Kind-aware columns and detail panes for pods, workloads, Services, Nodes, Secrets (reveal/copy), ConfigMaps, events and generic kinds.
- YAML editor: save with PUT, validate with a server-side dry run.
- Pod logs (follow, tail, timestamps, previous container, filter, save).
- Exec shell over WebSocket, or open the shell in Terminal.app.
- Actions:
  - scale, restart rollout, pause/resume;
  - CronJob trigger and suspend;
  - cordon/uncordon, drain (eviction API, PDB-aware) and `kubectl debug node`;
  - port-forward and delete.
- Apply YAML with multi-document server-side apply, in dependency order.

**Overview & monitoring**
- **Overview:** health score, ring gauges for CPU, memory, pod capacity and GPUs, namespace health, a warnings timeline and a node heat map.
- **Monitoring:** usage against allocatable over time, top pods, usage per namespace, and per-node and GPU usage. metrics-server can be installed in one click.
- **Live alerts** for CrashLoopBackOff, image-pull errors, OOMKilled, evictions and node changes, delivered as macOS notifications.

**Templates**
- 29 parameterized blueprints. Every variant is checked with a server-side dry run on a real cluster.
- **Workloads:** web app, PostgreSQL StatefulSet, Job/CronJob, DaemonSet.
- **Networking:** Ingress + TLS, LoadBalancer, default-deny NetworkPolicy.
- **Config:** ConfigMap, Secrets, image-pull secret, PVC, HPA.
- **Security:** RBAC, team namespace with quotas, PDB.
- **MLOps:** GPU training job, Kubeflow PyTorchJob, vLLM, Ollama, Jupyter, KServe, KubeRay, MLflow, Triton, batch inference.
- **Operations:** debug pod, GPU smoke test, PriorityClass.
- Parameter form, live preview, dry run, apply to any cluster, export, and save your own templates (`{{key:default}}` and `{{#if key}}…{{/if}}`).

**Helm**
- **Releases:** values, manifest, history, rollback, uninstall.
- **Charts:** manage repositories, then search them or Artifact Hub.
- **Install sheet:** pick the cluster, namespace and chart version, and edit values pre-filled with the chart defaults. A server-side dry run comes first, then the install, with live output.
- **Presets:** ingress-nginx, cert-manager, metrics-server, kube-prometheus-stack, Argo CD, KEDA, External Secrets, NVIDIA GPU Operator, KubeRay, SeaweedFS (S3), MLflow and JupyterHub.
- Works with Helm 3 and Helm 4.

</details>

<details>
<summary><b>Virtual machines (SSH)</b></summary>

- Add a VM with just **IP, username and password**, or with an SSH key/agent, or import hosts from `~/.ssh/config` (ProxyJump supported).
  - Passwords are stored in the encrypted local store and handed to the system `ssh` through `SSH_ASKPASS`, so no `sshpass` is needed and passwords never appear in command lines.
  - **Use SSH Key** installs your public key on the VM (generating `~/.ssh/id_ed25519` if needed) and switches it to key login. That's recommended for Ansible.
- **Explicit Connect / Disconnect:** nothing touches a VM until you connect. Connections persist while you navigate.
- **Live dashboard:**
  - gauges for CPU, memory, disk and swap;
  - charts for CPU, load, memory and network;
  - all filesystems, NVIDIA GPUs (utilization, VRAM, temperature) and top processes by CPU and memory;
  - Docker containers, failed systemd units and system info.
- Open an SSH session in Terminal, or run commands remotely with streaming output.
- **Port forward:** tunnel a port on your Mac to a service on the VM, or to anything the VM can reach (`ssh -L`), with one-click presets for Jupyter, TensorBoard, MLflow, Grafana, databases and more. Forwards are listed per host in the **Forwards** tab.
- Select VMs and run Ansible against them through an auto-generated inventory.

</details>

<details>
<summary><b>Containers</b></summary>

| | This Mac | Remote host (any VM) |
| --- | --- | --- |
| **Docker** | Auto-detects Docker Desktop, OrbStack, Colima, Rancher Desktop, Lima, Podman and custom sockets | SSH tunnel to the remote Docker socket, so every feature works remotely |
| **Apple containers** | Apple's `container` CLI | Another Mac, over SSH |
| **containerd** | nerdctl, Colima, Lima, Finch | nerdctl over SSH (optional `sudo -n`) |

- **Docker:**
  - containers (start/stop/restart/pause/kill/remove, logs, live stats, inspect, exec, shell);
  - Compose stacks (up, down, restart, pull, stop) and a live stats board;
  - images (pull, run with ports/env/GPUs, layers, tag & push, build from a folder);
  - volumes, networks, disk usage and prune.
- **Apple containers:**
  - start and stop the container system;
  - run containers (ports, env, volumes, CPU/memory, Rosetta);
  - logs, exec, inspect and live stats;
  - pull, build, delete and run images.
- **containerd:**
  - namespaces (`k8s.io` shows your Kubernetes images);
  - containers, images, run, exec, logs and inspect;
  - pull, build, push and prune.

</details>

<details>
<summary><b>Automation</b></summary>

**Terraform / OpenTofu**
- Nine templates, all passing `tofu validate`: Kubernetes namespace, Helm release, local Docker app, kind cluster, secure S3 bucket, EKS + VPC, AWS GPU VM, GKE and AKS.
- Search **Terraform Registry** modules, fill in their inputs, and a project is created for you.
- Workspaces, `.tfvars` selection, and init / validate / fmt / plan / apply / destroy with confirmation, streamed to a live console.
- Browse state resources and outputs (sensitive values masked), with an in-app file editor.

**Ansible**
- Nine playbook templates, all passing syntax check: Docker Engine, kubeadm node prep, NVIDIA driver + container toolkit, hardening, users & SSH keys, node_exporter, k3s, patch & reboot, fleet report.
- Search **Ansible Galaxy** and install roles or collections into a project.
- Run playbooks with check, diff, become, limit, tags, extra vars and verbosity.
- Browse the inventory, run ad-hoc modules, edit files in-app, and target your Hexonetes VMs.

</details>

<details>
<summary><b>Registries</b></summary>

**Image registries**
- Supported:
  - private or self-hosted registries (registry:2, Zot, Nexus, Artifactory, GitLab…), with plain HTTP and self-signed certificates;
  - Docker Hub, GHCR, Harbor and Quay;
  - Amazon ECR (via `aws`) and Google Artifact Registry (via `gcloud`);
  - any OCI Distribution registry.
- Browse repositories and tags, then each tag's digest, size and platforms.
- Copy the pull command, delete manifests, or deploy the image to the cluster in one click.
- Reuses `docker login` credentials from `~/.docker/config.json`.

**Model registries**
- **S3:** only a bucket name is needed. Supports AWS, MinIO, R2, Ceph and SeaweedFS (SigV4 signing; credentials from `~/.aws` or the app). Folders become models and sub-folders versions, with the model format detected.
- **MLflow Model Registry:** versions, stages, aliases, run IDs, artifact URIs.
- **Hugging Face Hub:** org listing, revisions, files, private models.
- **Kubeflow Model Registry.**
- One click serves a model through a pre-filled KServe or vLLM template.

</details>

<details>
<summary><b>Observability and analysis</b></summary>

- **Overview:** nodes, pods, deployments, CPU, memory and GPUs at a glance, with the pods that need attention and recent warnings.
- **Monitoring:** usage-vs-allocatable charts, top pods, usage by namespace and per-node meters (needs metrics-server).
- **Capacity:** requests and limits against allocatable per node, overcommit ratios, free GPUs, and per-workload rightsizing.
- **Insights:** 22 checks over the loaded cluster (crash loops, failing image pulls, missing requests, limits or probes, the latest tag, privileged containers, dangling references and more), each with why it matters and a copyable kubectl starting point.
- **Alerts:** live alerts from pods and nodes, also delivered as notifications.
- **Inspector extras:** YAML diff before apply, logs aggregated across a workload's pods, a Related tab (owners, children, selected pods, referenced ConfigMaps, Secrets and PVCs) and rollout history.

</details>

<details>
<summary><b>Navigation</b></summary>

- **Quick Open (⌘K):** jump to any page, cluster, namespace or loaded object.
- **Back and forward** with ⌘[ and ⌘], pages on ⌘0–9.
- Every table is a native table: sortable, resizable columns with remembered widths, multi-select with bulk actions, and context menus.

</details>

<details>
<summary><b>Appearance</b></summary>

- **System, light or dark** appearance and a choice of accent colour.
- **30 app icons** drawn in code. The default is the **Graphite Nut** icon.
- **Icon changes:** a picked icon updates the Dock tile right away and is saved on the app bundle, so Finder and the Dock keep it after you quit. Notifications carry it too.
- **Keep in Dock** pins the app.

</details>

<details>
<summary><b>Performance</b></summary>

- One shared, reference-counted list+watch per kind and namespace; pages that show the same data share it, and idle watches stop after 45 seconds.
- Watch events are applied in batches a few times a second, and filtering, sorting and summaries run off the main thread at a bounded rate.
- Tables are AppKit tables, so a list of several thousand pods scrolls and updates smoothly.

</details>

## Architecture

```mermaid
flowchart LR
    subgraph App["Hexonetes (SwiftUI + AppKit)"]
        Shell["Shell: sidebar, Quick Open"]
        Features["Features: one folder per area"]
        Core["Core: cluster session, shared resource feeds"]
        Design["Design: tokens, native table, components"]
    end
    subgraph Kit["HexoKit (no UI)"]
        Kube["Kubernetes REST client: list, watch, logs, exec, apply"]
        Runtimes["Docker socket, containerd, Apple container"]
        Auto["Helm, Terraform, Ansible runners"]
        Reg["OCI, S3, MLflow, Hugging Face, Kubeflow clients"]
        SSH["SSH: metrics, remote exec, tunnels"]
        Secrets["Encrypted secret store"]
    end
    Art["HexoArt: icon renderer"]
    Shell --> Features --> Core --> Kube
    Features --> Design
    Features --> Runtimes & Auto & Reg & SSH
    Reg --> Secrets
    SSH --> Secrets
    App --> Art
```

- **HexoKit** talks to the Kubernetes API directly over `URLSession`; `kubectl` is only needed for port forwards, Terminal shells and `kubectl debug`.
- **One shared, reference-counted list+watch** per kind and namespace feeds every page that shows the same data. Idle watches stop after 45 seconds.
- **Watch events are applied in batches** a few times a second, and filtering, sorting and summaries run off the main thread.
- **Tables are AppKit tables**, so a list of several thousand pods scrolls and updates smoothly.

## Requirements

- macOS 14 or later on Apple silicon. Some features need newer versions:
  - in-memory client certificates need macOS 15 or later;
  - Apple `container` needs macOS 26 or later.
- Swift 6.2 or later. The Command Line Tools are enough; full Xcode is optional.
- Optional CLIs, found automatically from your login shell's `PATH`:

| Tool | Used for |
| --- | --- |
| `kubectl` | port-forward, Terminal shells, `kubectl debug` |
| `helm` (v3 or v4) | releases, charts, installs |
| `tofu` or `terraform` | Terraform projects |
| `ansible`, `ansible-playbook`, `ansible-galaxy` | Ansible projects |
| `ssh` (built in) | VMs and remote runtimes |
| `container` (`brew install container`) | Apple containers |
| `nerdctl` / `colima` / `lima` / `finch` | containerd |
| `aws`, `gcloud`, `kubelogin` | cloud auth (EKS, ECR, GKE, GAR, AKS) |

## Building

```bash
scripts/build-app.sh                    # release build → build/Hexonetes.app (arm64, ad-hoc signed)
scripts/build-app.sh --install          # also copy to /Applications (quits a running copy first)
scripts/build-app.sh --install --dock   # …and pin it to the Dock
scripts/build-app.sh --icon saturn      # choose the bundle's default icon
scripts/build-app.sh --debug            # debug configuration
```

The script:
1. Builds with SwiftPM.
2. Renders the icon set with `IconGen` and creates `AppIcon.icns` with `iconutil`.
3. Assembles the bundle from `Support/Info.plist`.
4. Ad-hoc signs it and verifies the signature.

With Xcode installed you can also run `xcodegen` to generate `Hexonetes.xcodeproj` from `project.yml`.

## Testing

```bash
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

The extra flags are only needed with the Command Line Tools; under Xcode, plain `swift test` works.

Integration suites run only when their environment variables are set:

| Variable | Exercises |
| --- | --- |
| `HEXONETES_NETWORK_TESTS=1` | Docker Hub, GHCR, Quay and Hugging Face (live) |
| `HEXONETES_CLUSTER_CONTEXT=<context>` | server-side dry run of every template variant against a real cluster |
| `HEXONETES_VM_KEY=<private key>` | SSH monitoring, Ansible, remote Docker tunnel and remote exec against `root@127.0.0.1:2222` |
| `HEXONETES_S3_ENDPOINT=<url>` | S3 model registry with SigV4 (bucket `models`, user `hexonetes`) |
| `HEXONETES_PRIVATE_REGISTRY=<url>` | self-hosted registry browsing |

### Regenerating the images

A debug build can render every page to PNG files. Point it at an empty data folder so that none of your own clusters or hosts end up in the pictures:

```bash
swift build
HEXONETES_DATA_DIR=/tmp/hexonetes-demo \
HEXONETES_SNAPSHOT_DIR=/tmp/hexonetes-shots \
HEXONETES_SNAPSHOT_APPEARANCE=dark \
HEXONETES_SNAPSHOT_PALETTE=1 \
.build/debug/Hexonetes

.build/debug/IconGen /tmp/hexonetes-icons   # the 30 icons as 1024 px PNGs
```

`Sources/Hexonetes/App/SnapshotDriver.swift` lists the other switches (page selection, light appearance, selecting an object and tab).

## Project layout

| Path | Contents |
| --- | --- |
| `Sources/HexoKit` | UI-free core. See the breakdown below. |
| `Sources/HexoArt` | CoreGraphics renderer for the 30 app icons, shared by the app and the build |
| `Sources/IconGen` | Renders the icon PNGs and the `.iconset` |
| `Sources/Hexonetes` | The app: `App` (state, scenes), `Core` (cluster session, shared resource feeds), `Design` (tokens, native table, components), `Shell` (sidebar, Quick Open) and `Features` (one folder per area) |
| `Tests/HexoKitTests` | swift-testing suites (unit and opt-in integration) |
| `Support/Info.plist` | Bundle template filled in by the build script |
| `scripts/build-app.sh` | Build, sign, install and Dock pin |
| `project.yml` | XcodeGen spec |
| `docs/images` | The banner, screenshots and icon sheet used in this README |

`Sources/HexoKit` contains:
- the kubeconfig model and store, credential resolution, and the Kubernetes REST client (watch, logs, exec, apply), with discovery and templates;
- Docker (unix socket), containerd/nerdctl and Apple `container` clients;
- Helm, Terraform and Ansible runners, with their template libraries and registry/Galaxy search;
- the OCI/Docker Hub registry client and the MLflow, Hugging Face, Kubeflow and S3 model registry clients;
- SSH, VM metrics, remote execution and SSH socket tunnels;
- the SQLite secret store.

The macOS 27 SDK turns SwiftUI's `@State` into a compiler macro whose plugin ships only with Xcode. The app uses `@ViewState`, a typealias for the `State` property wrapper, so it builds with either toolchain.

## Data, secrets and security

Data lives in `~/Library/Application Support/Hexonetes`. Set `HEXONETES_DATA_DIR` to use a different folder.

| File | Contents |
| --- | --- |
| `index.json` | kubeconfig sources and per-context preferences |
| `workspace.json` | registries, VMs, Terraform and Ansible projects |
| `templates.json` | your custom Kubernetes templates |
| `kubeconfigs/` | managed copies of imported kubeconfigs (`0600`) |
| `hexonetes.db` | SQLite store for secrets: registry tokens, S3 keys, VM passwords. Each value is AES-GCM encrypted (`0600`) |
| `secret.key` | per-install 256-bit encryption key (`0600`) |
| `vm-inventory.ini` | Ansible inventory generated from your VMs |

- **Keychain:** the app never uses it, so there are no password prompts after rebuilds. Secret protection is file-permission based, the same model as `~/.kube/config`, `~/.docker/config.json` and `~/.aws/credentials`.
- **Client certificates** are imported into memory only (macOS 15+).
- **Sandbox:** the app isn't sandboxed. It needs `~/.kube`, container-runtime sockets, SSH and local CLIs. For distribution, sign with a Developer ID and notarize.
- **Plain HTTP** to MLflow, private registries and in-cluster services is allowed (`NSAllowsArbitraryLoads`).

## Troubleshooting

- **Keychain prompts from older builds:** delete the `com.hexopan-lab.hexonetes` entries in Keychain Access, then re-enter registry secrets in the app.
- **"Not connected" for a remote Docker host:**
  - the SSH user needs access to the remote socket (the `docker` group, or root);
  - sshd must allow stream-local forwarding (the default);
  - for rootless Docker, set the socket path to something like `/run/user/1000/docker.sock`.
- **containerd over SSH with `sudo`:** needs passwordless sudo for `nerdctl` on that host.
- **Helm dry run fails with "ensure CRDs are installed first":** the chart ships its own CRDs (for example the GPU Operator). A real install works.
- **Bundle signature invalid after picking an icon:** custom bundle icons add Finder metadata to the `.app`. Re-run `scripts/build-app.sh`, or pick the default icon to remove it.

## Sponsor

If Hexonetes is useful to you, you can [sponsor its development on GitHub](https://github.com/sponsors/abedinia).

---

© 2026 Hexopan Lab
