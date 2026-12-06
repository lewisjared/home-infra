#!/bin/sh
# Installs Hermes' CLI tools into /opt/data/bin on its PVC. Idempotent: rerun after a version bump or a fresh PVC.
#   kubectl -n hermes exec -i deploy/hermes -c main -- su -s /bin/sh hermes -c 'sh -s' < install-tools.sh
set -eu

BIN=/opt/data/bin
# Match the cluster: Kubernetes v1.36.2, Talos v1.13.8, Flux v2.10.1.
KUBECTL=v1.36.2
TALOSCTL=v1.13.8
FLUX=2.10.1
HELM=v4.3.2
KUSTOMIZE=v5.8.3
YQ=v4.54.3
JQ=1.8.2
GH=2.106.1
BWS=2.1.0
UV=0.13.13

mkdir -p "$BIN"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

fetch() { curl -fsSL --retry 3 -o "$2" "$1"; }

fetch "https://dl.k8s.io/release/$KUBECTL/bin/linux/amd64/kubectl" kubectl
fetch "https://dl.k8s.io/release/$KUBECTL/bin/linux/amd64/kubectl.sha256" kubectl.sha256
echo "$(cat kubectl.sha256)  kubectl" | sha256sum -c -
install -m 755 kubectl "$BIN/kubectl"

fetch "https://github.com/siderolabs/talos/releases/download/$TALOSCTL/talosctl-linux-amd64" "$BIN/talosctl"

fetch "https://github.com/fluxcd/flux2/releases/download/v$FLUX/flux_${FLUX}_linux_amd64.tar.gz" flux.tgz
tar -xzf flux.tgz flux && install -m 755 flux "$BIN/flux"

fetch "https://get.helm.sh/helm-$HELM-linux-amd64.tar.gz" helm.tgz
tar -xzf helm.tgz linux-amd64/helm && install -m 755 linux-amd64/helm "$BIN/helm"

fetch "https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2F$KUSTOMIZE/kustomize_${KUSTOMIZE}_linux_amd64.tar.gz" kustomize.tgz
tar -xzf kustomize.tgz kustomize && install -m 755 kustomize "$BIN/kustomize"

fetch "https://github.com/mikefarah/yq/releases/download/$YQ/yq_linux_amd64" "$BIN/yq"
fetch "https://github.com/jqlang/jq/releases/download/jq-$JQ/jq-linux-amd64" "$BIN/jq"

fetch "https://github.com/cli/cli/releases/download/v$GH/gh_${GH}_linux_amd64.tar.gz" gh.tgz
tar -xzf gh.tgz "gh_${GH}_linux_amd64/bin/gh" && install -m 755 "gh_${GH}_linux_amd64/bin/gh" "$BIN/gh-real"

fetch "https://github.com/bitwarden/sdk-sm/releases/download/bws-v$BWS/bws-x86_64-unknown-linux-gnu-$BWS.zip" bws.zip
python3 -c 'import zipfile; zipfile.ZipFile("bws.zip").extract("bws")' && install -m 755 bws "$BIN/bws"

fetch "https://github.com/astral-sh/uv/releases/download/$UV/uv-x86_64-unknown-linux-gnu.tar.gz" uv.tgz
tar -xzf uv.tgz && install -m 755 uv-x86_64-unknown-linux-gnu/uv uv-x86_64-unknown-linux-gnu/uvx "$BIN/"

# gh wrapper: Hermes strips GitHub tokens from terminal children, so load GITHUB_TOKEN per call.
cat > "$BIN/gh" <<'WRAPPER'
#!/bin/sh
# gh with GITHUB_TOKEN loaded from Hermes' secret sources (.env, Bitwarden) for this call only.
# Hermes strips GitHub tokens from terminal children, so plain env never carries one.
if [ -z "${GH_TOKEN:-}" ]; then
  GH_TOKEN=$(HERMES_HOME="${HERMES_HOME:-/opt/data}" /opt/hermes/.venv/bin/python - <<'PY' 2>/dev/null
import contextlib, io, os
from hermes_cli.env_loader import load_hermes_dotenv
with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
    load_hermes_dotenv()
print(os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN") or "")
PY
)
  export GH_TOKEN
fi
exec /opt/data/bin/gh-real "$@"
WRAPPER

chmod 755 "$BIN"/*
for t in "kubectl version --client" "talosctl version --client --short" "flux version --client" "helm version --short" \
  "kustomize version" "yq --version" "jq --version" "gh-real --version" "bws --version" "uv --version"; do
  printf '%-10s %s\n' "${t%% *}" "$($BIN/$t 2>&1 | grep -v '^Client:$' | head -1)"
done
