# gitops/dev

ArgoCD Applications for the **dev** cluster. The root Application
`platform-dev` (created by Terraform in `dev/platform/argocd-apps`) watches
this folder on `main`: every `*.yaml` here becomes an Application that ArgoCD
installs and keeps in sync.

| File | What | Namespace | Synced |
|---|---|---|---|
| `prometheus.yaml` | Prometheus (metrics), kube-state-metrics, node-exporter | `monitoring` | automatically |
| `loki.yaml` | Loki (logs), single binary, logs kept in temporary storage | `monitoring` | automatically |
| `alloy.yaml` | Grafana Alloy: reads every pod's logs and sends them to Loki | `monitoring` | automatically |
| `grafana.yaml` | Grafana, with Prometheus and Loki already set up as data sources | `monitoring` | automatically |
| `python-demo-app.yaml` | The app, **view only** (CD deploys it) | `default` | never (don't press Sync) |

Each platform app is an official **Helm chart** plus **our own values file**:

```
gitops/dev/loki.yaml          ArgoCD Application: which chart, which version
gitops/dev/values/loki.yaml   our settings (overrides the chart's default values.yaml)
```

The Application has two `sources`: the chart's Helm repository, and this repo
(`ref: values`), so `valueFiles: [$values/gitops/dev/values/loki.yaml]` can
point at our file. The root app does not read `values/` as manifests: it
doesn't look inside subfolders.

Every chart version is pinned. To change a setting, edit `values/<app>.yaml`;
to upgrade a chart, change `targetRevision` in `<app>.yaml`. Open a PR, merge:
ArgoCD applies it within about 3 minutes.

**Why python-demo-app is view only:** its manifests contain a placeholder
image; CD sets the real image by digest. If ArgoCD synced it, it would put
the placeholder back. So the Application has no automatic sync, ignores the
image field, and has no finalizer (deleting it never deletes the app).
