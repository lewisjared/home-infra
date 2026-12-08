#!/usr/bin/env bash
#
# A wizard walks a human through a manual procedure, step by step.
# Hermes split: owner-only setup steps.
#
# Everything above the "STAGES" marker is the wizard library: do not hand-edit
# it. Author the per-step stages below the marker.

set -euo pipefail

# ──────────────────────────────────────────────────────────────────────────
# Wizard library: delightful, consistent UX, identical across every wizard.
# ──────────────────────────────────────────────────────────────────────────

if [[ -t 1 ]] && command -v tput >/dev/null 2>&1 && [[ "$(tput colors 2>/dev/null || echo 0)" -ge 8 ]]; then
  BOLD=$(tput bold); DIM=$(tput dim); RESET=$(tput sgr0)
  BLUE=$(tput setaf 4); GREEN=$(tput setaf 2); YELLOW=$(tput setaf 3); RED=$(tput setaf 1)
else
  BOLD=""; DIM=""; RESET=""; BLUE=""; GREEN=""; YELLOW=""; RED=""
fi

# Author sets this at the top of the stages section.
TOTAL_STAGES=0

_STAGE_INDEX=0
ENV_FILE="${ENV_FILE:-.env}"
WRITTEN_ENV=()    # KEYs written to ENV_FILE this run
WRITTEN_SECRET=() # secret NAMEs set this run
SKIPPED=()        # things we couldn't do (e.g. gh missing)

# _clear wipes the terminal so only the current step is on screen. No-op when
# output isn't a terminal, so piped logs stay readable.
_clear() {
  [[ -t 1 ]] || return 0
  if command -v tput >/dev/null 2>&1; then tput clear; else printf '\033[2J\033[3J\033[H'; fi
}

# banner "Title" shows the opening frame: what this wizard does.
banner() {
  _clear
  printf '\n%s%s  %s%s\n' "$BOLD" "$BLUE" "$1" "$RESET"
  printf '%s  %s stages%s\n\n' "$DIM" "$TOTAL_STAGES" "$RESET"
  printf '%s  You drive the browser; this wizard tells you exactly what to do and\n' "$DIM"
  printf '  captures the values you copy back. Stop any time with Ctrl-C and re-run\n'
  printf '  later, since it remembers values already saved.%s\n' "$RESET"
  pause "Ready to start?"
}

# stage "Name" clears the screen, then announces a stage and shows progress.
# Clearing keeps only the current step on screen.
stage() {
  _clear
  _STAGE_INDEX=$((_STAGE_INDEX + 1))
  printf '\n%s%s▸ Stage %s/%s · %s%s\n' \
    "$BOLD" "$BLUE" "$_STAGE_INDEX" "$TOTAL_STAGES" "$1" "$RESET"
}

# say "..." prints a plain instruction line.
say()  { printf '  %s\n' "$1"; }
# step "..." is a numbered-feeling action the human takes in the browser.
step() { printf '  %s•%s %s\n' "$BLUE" "$RESET" "$1"; }
note() { printf '  %s%s%s\n' "$DIM" "$1" "$RESET"; }
warn() { printf '  %s⚠ %s%s\n' "$YELLOW" "$1" "$RESET"; }

# open_url URL opens it in the human's browser, cross-platform incl. WSL.
open_url() {
  local url="$1"
  printf '  %s↗ opening%s %s\n' "$GREEN" "$RESET" "$url"
  { if   command -v wslview     >/dev/null 2>&1; then wslview "$url"
    elif command -v explorer.exe >/dev/null 2>&1; then explorer.exe "$url"
    elif command -v xdg-open    >/dev/null 2>&1; then xdg-open "$url"
    elif command -v open        >/dev/null 2>&1; then open "$url"
    else warn "couldn't open a browser; visit it manually: $url"; fi
  } >/dev/null 2>&1 || warn "couldn't open a browser, so visit it manually: $url"
}

# pause "msg" waits for the human to confirm they've done the manual part.
pause() {
  printf '  %s%s%s ' "$DIM" "${1:-Press Enter to continue}" "$RESET"
  read -r _ || true
}

# confirm "question" is a y/N gate; returns success on yes.
confirm() {
  local reply=""
  printf '  %s? %s [y/N] ' "$YELLOW" "$1"
  read -r reply || true
  [[ "$reply" =~ ^[Yy] ]]
}

# _existing KEY: current value of KEY in ENV_FILE, if any.
_existing() {
  [[ -f "$ENV_FILE" ]] || return 1
  local line; line=$(grep -E "^${1}=" "$ENV_FILE" | tail -n1) || return 1
  printf '%s' "${line#*=}"
}

# ask KEY "Prompt" reads a value into $KEY. Offers the existing .env value as
# a default on re-runs (Enter keeps it). Visible input (non-secret).
ask() {
  local key="$1" prompt="$2" current input
  current=$(_existing "$key" || true)
  if [[ -n "$current" ]]; then
    printf '  %s%s%s %s[Enter keeps current]%s ' "$BOLD" "$prompt" "$RESET" "$DIM" "$RESET"
  else
    printf '  %s%s%s ' "$BOLD" "$prompt" "$RESET"
  fi
  read -r input || true
  [[ -z "$input" && -n "$current" ]] && input="$current"
  printf -v "$key" '%s' "$input"
}

# ask_secret KEY "Prompt" is like ask, but input is hidden.
ask_secret() {
  local key="$1" prompt="$2" current input
  current=$(_existing "$key" || true)
  if [[ -n "$current" ]]; then
    printf '  %s%s%s %s[Enter keeps current]%s ' "$BOLD" "$prompt" "$RESET" "$DIM" "$RESET"
  else
    printf '  %s%s%s ' "$BOLD" "$prompt" "$RESET"
  fi
  read -rs input || true
  printf '\n'
  [[ -z "$input" && -n "$current" ]] && input="$current"
  printf -v "$key" '%s' "$input"
}

# write_env KEY VALUE upserts KEY=VALUE into ENV_FILE (creates it; replaces
# any existing line). Idempotent.
write_env() {
  local key="$1" value="$2" tmp
  touch "$ENV_FILE"
  tmp=$(mktemp)
  grep -vE "^${key}=" "$ENV_FILE" > "$tmp" || true
  printf '%s=%s\n' "$key" "$value" >> "$tmp"
  mv "$tmp" "$ENV_FILE"
  WRITTEN_ENV+=("$key")
  printf '  %s✓ wrote%s %s → %s\n' "$GREEN" "$RESET" "$key" "$ENV_FILE"
}

# set_secret NAME VALUE sets a GitHub Actions repo secret via gh. Falls back
# to a warning (and records it) if gh is unavailable or unauthenticated.
set_secret() {
  local name="$1" value="$2"
  if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    if printf '%s' "$value" | gh secret set "$name" >/dev/null 2>&1; then
      WRITTEN_SECRET+=("$name")
      printf '  %s✓ set%s GitHub secret %s\n' "$GREEN" "$RESET" "$name"
      return
    fi
  fi
  SKIPPED+=("GitHub secret $name (set it manually: gh secret set $name)")
  warn "skipped GitHub secret $name: gh not ready; set it later"
}

# set_var NAME VALUE sets a GitHub Actions repo variable (non-secret).
set_var() {
  local name="$1" value="$2"
  if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    if gh variable set "$name" --body "$value" >/dev/null 2>&1; then
      printf '  %s✓ set%s GitHub variable %s\n' "$GREEN" "$RESET" "$name"
      return
    fi
  fi
  SKIPPED+=("GitHub variable $name")
  warn "skipped GitHub variable $name, gh not ready; set it later"
}

# finish clears, then shows a closing summary of everything configured.
finish() {
  _clear
  printf '\n%s%s  ✓ Setup complete%s\n' "$BOLD" "$GREEN" "$RESET"
  (( ${#WRITTEN_ENV[@]} ))    && note "wrote ${#WRITTEN_ENV[@]} value(s) to $ENV_FILE: ${WRITTEN_ENV[*]}"
  (( ${#WRITTEN_SECRET[@]} )) && note "set ${#WRITTEN_SECRET[@]} GitHub secret(s): ${WRITTEN_SECRET[*]}"
  if (( ${#SKIPPED[@]} )); then
    printf '\n'; warn "still to do by hand:"
    for s in "${SKIPPED[@]}"; do note "  - $s"; done
  fi
  printf '\n'
}

# ──────────────────────────────────────────────────────────────────────────
# STAGES
# Values are held in shell variables, never printed.
# Secrets reach Bitwarden through bws argv, so they are briefly visible to local processes.
# ──────────────────────────────────────────────────────────────────────────
# shellcheck disable=SC2154 # ask and ask_secret assign through printf -v

TOTAL_STAGES=13

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/hermes-split-wizard"
ENV_FILE="${HERMES_WIZARD_ENV:-$STATE_DIR/ids.env}" # non-secret IDs and paths only
DONE_FILE="$STATE_DIR/done"
mkdir -p "$STATE_DIR" "$(dirname "$ENV_FILE")"
chmod 700 "$STATE_DIR"
touch "$DONE_FILE"

REPO="lewisjared/home-infra"
BW_URL="${BW_URL:-https://vault.bitwarden.com}"
# The plan allows three projects: hermes-ops (Miso), cluster and hermes-build.
OPS_PROJECT_DEFAULT="1b86225f-e147-4c16-9383-b47500348d9b"
CLUSTER_PROJECT_DEFAULT="7e1a05cb-6ece-4b37-ab82-b518000168ff"
BUILD_PROJECT_DEFAULT="9e28e9f2-eaa7-4faa-9bd9-b51a00454d98"
# ClusterSecretStores and their bootstrap Secrets from PR #456, key `token`.
MISO_AUTH_SECRET="${MISO_AUTH_SECRET:-hermes-ops-auth}"
BUILD_AUTH_SECRET="${BUILD_AUTH_SECRET:-hermes-build-auth}"
CLUSTER_AUTH_SECRET="${CLUSTER_AUTH_SECRET:-cluster-auth}"
KUBE_CONTEXT="${KUBE_CONTEXT:-home-prod}"
PVE_HOSTS="churro:10.10.10.10 mole-proxmox:10.10.10.11 taco:10.10.10.12 nacho:10.10.10.13 tamale:10.10.10.14"
TRUENAS_SSH_USER="${TRUENAS_SSH_USER:-miso}"
TECHNITIUM_HOSTS="technitium-1:10.10.20.71 technitium-2:10.10.20.72"
SHARED_RE='^(HINDSIGHT_.*|EXA_.*|(OPENAI|ANTHROPIC|OPENROUTER|GEMINI|GOOGLE|MISTRAL|XAI|GROQ|DEEPSEEK|ZAI|KIMI|MINIMAX)_.*(KEY|TOKEN))$'

cd "$ROOT"

# ── helpers ───────────────────────────────────────────────────────────────

# gate ID: skip or resume a stage. Returns success when the stage should run.
gate() {
  local reply=""
  if grep -qx "$1" "$DONE_FILE"; then
    confirm "Already done. Run it again?"
    return
  fi
  printf '  %sEnter to run this stage, s to skip it:%s ' "$DIM" "$RESET"
  read -r reply || { printf '\n'; warn "input closed, stopping"; exit 1; }
  if [[ "$reply" =~ ^[Ss] ]]; then
    SKIPPED+=("stage $1 skipped")
    return 1
  fi
}

# unmark ID: a rerun that fails part way must not stay recorded as done.
unmark() {
  local tmp
  tmp=$(mktemp)
  grep -vx "$1" "$DONE_FILE" > "$tmp" || true
  mv "$tmp" "$DONE_FILE"
}

# run "Name" ID FUNCTION: one stage with skip and resume.
run() {
  stage "$1"
  if gate "$2"; then
    unmark "$2"
    if "$3"; then
      grep -qx "$2" "$DONE_FILE" || echo "$2" >> "$DONE_FILE"
      printf '  %s✓ stage done%s\n' "$GREEN" "$RESET"
    else
      SKIPPED+=("stage $2 did not finish, re-run the wizard to resume it")
      printf '  %s✗ stage did not finish%s\n' "$RED" "$RESET"
    fi
  fi
  pause "Enter for the next stage"
}

# need CMD...: fail the stage when a tool is missing.
need() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || { warn "missing tool: $c"; return 1; }
  done
}

load_ids() {
  local k v
  for k in PROJECT_OPS PROJECT_BUILD PROJECT_CLUSTER EXTRA_SHARED; do
    v=$(_existing "$k" || true)
    printf -v "$k" '%s' "$v"
  done
  [[ -n "$PROJECT_OPS" ]] || PROJECT_OPS="$OPS_PROJECT_DEFAULT"
  [[ -n "$PROJECT_CLUSTER" ]] || PROJECT_CLUSTER="$CLUSTER_PROJECT_DEFAULT"
  [[ -n "$PROJECT_BUILD" ]] || PROJECT_BUILD="$BUILD_PROJECT_DEFAULT"
}

bwsa() { BWS_ACCESS_TOKEN="$PROVISIONER_TOKEN" bws "$@"; }

# The provisioner is the owner's laptop machine account, read and write on all three projects.
need_admin() {
  [[ -n "${PROVISIONER_TOKEN:-}" ]] && return 0
  if [[ -n "${BWS_ACCESS_TOKEN:-}" ]] && confirm "Use BWS_ACCESS_TOKEN from this shell as the provisioner?"; then
    PROVISIONER_TOKEN="$BWS_ACCESS_TOKEN"
    return 0
  fi
  ask_secret PROVISIONER_TOKEN "Paste your laptop machine account's access token:"
  [[ -n "$PROVISIONER_TOKEN" ]] || { warn "no token given"; return 1; }
}

# bws_put KEY VALUE PROJECT_ID: create the secret, or update it when it already exists.
bws_put() {
  local id
  id=$(bwsa secret list "$3" | jq -r --arg k "$1" '.[] | select(.key == $k) | .id' | head -n1) || return 1
  if [[ -n "$id" ]]; then
    bwsa secret edit "$id" --value="$2" >/dev/null
  else
    bwsa secret create -- "$1" "$2" "$3" >/dev/null
  fi
}

# store KEY VALUE PROJECT_ID reports the outcome without echoing the value.
store() {
  if bws_put "$1" "$2" "$3"; then
    printf '  %s✓ stored%s %s in Bitwarden\n' "$GREEN" "$RESET" "$1"
  else
    warn "could not store $1 in Bitwarden"
    return 1
  fi
}

# store_both KEY VALUE: keys both gateways read are copied into both hermes projects.
store_both() { store "$1" "$2" "$PROJECT_OPS" && store "$1" "$2" "$PROJECT_BUILD"; }

# bws_get KEY PROJECT_ID prints the value of an existing secret, or nothing.
bws_get() {
  bwsa secret list "$2" | jq -r --arg k "$1" '.[] | select(.key == $k) | .value' | head -n1
}

# can_read TOKEN PROJECT_ID
# bws secret list succeeds with an empty list for a project the token cannot see, so check the project list.
can_read() { BWS_ACCESS_TOKEN="$1" bws project list | jq -e --arg p "$2" 'any(.[]; .id == $p)' >/dev/null 2>&1; }

# curl_cfg URL HEADER [insecure]: a curl config, so the secret stays off the process list.
curl_cfg() {
  printf 'url = "%s"\n' "$1"
  [[ -z "${2:-}" ]] || printf 'header = "%s"\n' "$2"
  [[ -z "${3:-}" ]] || printf 'insecure\n'
}

# http_get URL HEADER [insecure] prints the status code.
http_get() { curl_cfg "$@" | curl -sS --max-time 10 -o /dev/null -w '%{http_code}' -K -; }

# http_body URL HEADER [insecure] prints the body and fails on an HTTP error.
http_body() { curl_cfg "$@" | curl -sS --fail --max-time 10 -K -; }

owner_ssh() { ssh -o StrictHostKeyChecking=accept-new "$@"; }

valid_token() { [[ "$1" =~ ^[A-Za-z0-9._:=+/-]+$ ]]; }

# ── stage 1: Bitwarden machine accounts ───────────────────────

s_projects() {
  need bws jq || return 1
  say "The plan allows three projects: hermes-ops (Miso), cluster and hermes-build, each served by the ClusterSecretStore of the same name."
  open_url "$BW_URL/#/sm"
  say "The plan allows three machine accounts: your laptop (the provisioner), Miso and Build."
  step "Laptop account: its Projects tab lists hermes-ops, cluster and hermes-build as 'Can read, write'."
  step "Miso: reuse the account Miso runs on now. Projects: hermes-ops and cluster, both 'Can read, write'."
  step "Build: Machine accounts → New, named hermes-build. Projects: hermes-build, 'Can read, write'."
  note "Miso's account also backs the cluster and hermes-ops stores. Its tokens come in stage 3."
  pause "Accounts and grants set?"
  need_admin || return 1
  local projects id
  projects=$(bwsa project list) || { warn "provisioner token rejected"; return 1; }
  id=$(jq -r '.[] | select(.name == "hermes-build") | .id' <<< "$projects" | head -n1)
  [[ -n "$id" ]] || { warn "project hermes-build not visible to the provisioner"; return 1; }
  write_env PROJECT_BUILD "$id"
  say "hermes-build is $id."
  load_ids
  can_read "$PROVISIONER_TOKEN" "$PROJECT_OPS" || { warn "provisioner cannot read the hermes-ops project"; return 1; }
  can_read "$PROVISIONER_TOKEN" "$PROJECT_CLUSTER" || { warn "provisioner cannot read the cluster project"; return 1; }
  say "All three projects are readable by the provisioner."
}

# ── stage 2: seed hermes-build ────────────────────────────────────────────

is_shared() { [[ "$1" =~ $SHARED_RE ]] || [[ " $EXTRA_SHARED " == *" $1 "* ]]; }

# kube_value NS SECRET KEY prints a decoded Secret value without echoing it to the terminal.
kube_value() {
  kubectl --context "$KUBE_CONTEXT" -n "$1" get secret "$2" -o json | jq -r --arg k "$3" '.data[$k] // empty | @base64d'
}

s_copy() {
  need bws jq kubectl || return 1
  need_admin || return 1
  load_ids
  [[ -n "$PROJECT_BUILD" ]] || { warn "hermes-build is unknown, run stage 1 first"; return 1; }
  local secrets n i key existing value failed=0
  secrets=$(bwsa secret list "$PROJECT_OPS") || return 1
  n=$(jq length <<< "$secrets")
  say "Hindsight, Exa and model keys are copied from hermes-ops into hermes-build. hermes-ops keeps its copy."
  ask EXTRA_SHARED "Extra names to copy, space separated (- for none):"
  [[ "$EXTRA_SHARED" != - ]] || EXTRA_SHARED=""
  write_env EXTRA_SHARED "$EXTRA_SHARED"
  for ((i = 0; i < n; i++)); do
    key=$(jq -r ".[$i].key" <<< "$secrets")
    is_shared "$key" && printf '    %s\n' "$key"
  done
  say "Also KOPIA_REPOSITORY and KOPIA_PASSWORD, read from hermes/volsync-secret, for Build's backups."
  confirm "Copy these secrets?" || return 1
  for ((i = 0; i < n; i++)); do
    key=$(jq -r ".[$i].key" <<< "$secrets")
    is_shared "$key" || continue
    existing=$(bws_get "$key" "$PROJECT_BUILD") || { warn "cannot list hermes-build, $key not copied"; failed=1; continue; }
    if [[ -n "$existing" ]]; then
      printf '  %s•%s %s is already in hermes-build\n' "$BLUE" "$RESET" "$key"
    elif bwsa secret create --note "$(jq -r ".[$i].note // \"\"" <<< "$secrets")" -- \
      "$key" "$(jq -r ".[$i].value" <<< "$secrets")" "$PROJECT_BUILD" >/dev/null; then
      printf '  %s✓ copied%s %s\n' "$GREEN" "$RESET" "$key"
    else
      warn "failed to copy $key"
      failed=1
    fi
  done
  for key in KOPIA_REPOSITORY KOPIA_PASSWORD; do
    value=$(kube_value hermes volsync-secret "$key") || { warn "cannot read hermes/volsync-secret"; return 1; }
    [[ -n "$value" ]] || { warn "$key is empty in hermes/volsync-secret"; failed=1; continue; }
    store "$key" "$value" "$PROJECT_BUILD" || failed=1
  done
  note "The kopia password is the shared repository key: rotating it means updating this copy too."
  return "$failed"
}

# ── stage 3: gateway tokens and ESO bootstrap Secrets ─────────────────────

# bootstrap_secret NAME TOKEN: create or replace the store's auth Secret without echoing the token.
bootstrap_secret() {
  printf '%s' "$2" |
    kubectl --context "$KUBE_CONTEXT" -n external-secrets create secret generic "$1" \
      --from-file=token=/dev/stdin --dry-run=client -o yaml |
    kubectl --context "$KUBE_CONTEXT" -n external-secrets apply -f - >/dev/null
}

s_tokens() {
  need bws jq kubectl || return 1
  local names
  names=$(printf '%s\n' "$MISO_AUTH_SECRET" "$BUILD_AUTH_SECRET" "$CLUSTER_AUTH_SECRET" | sort -u | wc -l)
  (( names == 3 )) || { warn "the three bootstrap Secret names must differ"; return 1; }
  kubectl --context "$KUBE_CONTEXT" get namespace external-secrets >/dev/null 2>&1 ||
    { warn "namespace external-secrets not found in $KUBE_CONTEXT: merge the ESO PR first"; return 1; }
  need_admin || return 1
  load_ids
  [[ -n "$PROJECT_BUILD" ]] || { warn "hermes-build is unknown, run stage 1 first"; return 1; }
  local t
  step "Each account gets two new access tokens: one for the gateway, one for the External Secrets stores."
  step "Miso's account: tokens named miso-gateway and eso-stores. Build's account: build-gateway and eso-store."
  note "Separate tokens let either be revoked alone. Keep Miso's current token until stage 13."
  ask_secret MISO_TOKEN "Paste Miso's gateway token:"
  ask_secret MISO_STORE_TOKEN "Paste Miso's store token:"
  ask_secret BUILD_TOKEN "Paste Build's gateway token:"
  ask_secret BUILD_STORE_TOKEN "Paste Build's store token:"
  for t in "$MISO_TOKEN" "$MISO_STORE_TOKEN" "$BUILD_TOKEN" "$BUILD_STORE_TOKEN"; do
    valid_token "$t" || { warn "a token is empty or has unexpected characters"; return 1; }
  done
  [[ "$MISO_TOKEN" != "$MISO_STORE_TOKEN" && "$BUILD_TOKEN" != "$BUILD_STORE_TOKEN" ]] ||
    { warn "the gateway and store tokens must be different tokens"; return 1; }
  for t in "$MISO_TOKEN" "$MISO_STORE_TOKEN"; do
    { can_read "$t" "$PROJECT_OPS" && can_read "$t" "$PROJECT_CLUSTER"; } || { warn "a Miso token cannot read hermes-ops and cluster"; return 1; }
    ! can_read "$t" "$PROJECT_BUILD" || { warn "Miso's account can read hermes-build, so tighten its grants"; return 1; }
  done
  for t in "$BUILD_TOKEN" "$BUILD_STORE_TOKEN"; do
    can_read "$t" "$PROJECT_BUILD" || { warn "a Build token cannot read hermes-build"; return 1; }
    ! can_read "$t" "$PROJECT_OPS" || { warn "Build's account can read hermes-ops, so tighten its grants"; return 1; }
    ! can_read "$t" "$PROJECT_CLUSTER" || { warn "Build's account can read cluster, so tighten its grants"; return 1; }
  done
  say "Each token reaches exactly its projects."

  say "Bootstrap Secrets go into the external-secrets namespace of context $KUBE_CONTEXT, out of band and never into git:"
  say "  $MISO_AUTH_SECRET     for the ClusterSecretStore hermes-ops"
  say "  $BUILD_AUTH_SECRET   for the ClusterSecretStore hermes-build"
  say "  $CLUSTER_AUTH_SECRET        for the ClusterSecretStore cluster, with Miso's store token"
  say "Each gateway token is also stored as BWS_ACCESS_TOKEN in its own project."
  confirm "Store both gateway tokens and create or replace all three Secrets in $KUBE_CONTEXT?" || return 1
  store BWS_ACCESS_TOKEN "$MISO_TOKEN" "$PROJECT_OPS" || return 1
  store BWS_ACCESS_TOKEN "$BUILD_TOKEN" "$PROJECT_BUILD" || return 1
  bootstrap_secret "$MISO_AUTH_SECRET" "$MISO_STORE_TOKEN" || return 1
  bootstrap_secret "$BUILD_AUTH_SECRET" "$BUILD_STORE_TOKEN" || return 1
  bootstrap_secret "$CLUSTER_AUTH_SECRET" "$MISO_STORE_TOKEN" || return 1
  say "Created. Recovery copies of the tokens belong in your Bitwarden Password Manager."
}

# ── stage 4: GitHub App ───────────────────────────────────────────────────

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

app_jwt() {
  local now hdr pay sig
  now=$(date +%s)
  hdr=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
  pay=$(printf '{"iat":%s,"exp":%s,"iss":"%s"}' $((now - 60)) $((now + 300)) "$1" | b64url)
  sig=$(printf '%s.%s' "$hdr" "$pay" | openssl dgst -sha256 -sign "$2" | b64url)
  printf '%s.%s.%s' "$hdr" "$pay" "$sig"
}

s_github_app() {
  need bws jq curl openssl || return 1
  need_admin || return 1
  load_ids
  local name="${GH_APP_NAME:-lewisjared-hermes-agents}" jwt install itoken
  say "The agents push and merge as a GitHub App, not as you. Miso and Build each get a copy in their own project."
  open_url "https://github.com/settings/apps/new?name=$name&url=https://github.com/$REPO&public=false&webhook_active=false&metadata=read&contents=write&pull_requests=write&actions=write&issues=write"
  step "The form is prefilled: contents, pull requests, actions and issues read/write, no webhook."
  step "Check the name is free (set GH_APP_NAME to change it), then Create GitHub App."
  step "On the app page, copy the App ID, then Generate a private key (a .pem downloads)."
  step "Install App → your account → Only select repositories → the home repos → Install."
  step "The installation URL ends in /installations/<number>: that number is the installation ID."
  ask GITHUB_APP_ID "App ID:"
  ask GITHUB_APP_INSTALLATION_ID "Installation ID:"
  ask GITHUB_APP_PEM "Path to the downloaded .pem:"
  GITHUB_APP_PEM="${GITHUB_APP_PEM/#\~/$HOME}"
  [[ -f "$GITHUB_APP_PEM" ]] || { warn "no file at that path"; return 1; }
  jwt=$(app_jwt "$GITHUB_APP_ID" "$GITHUB_APP_PEM") || { warn "the key does not parse"; return 1; }
  install=$(http_body "https://api.github.com/app/installations/$GITHUB_APP_INSTALLATION_ID" "Authorization: Bearer $jwt") ||
    { warn "GitHub refused: App ID, key or installation ID is wrong"; return 1; }
  if [[ "$(jq -r '.repository_selection' <<< "$install")" != all ]]; then
    itoken=$(printf 'url = "https://api.github.com/app/installations/%s/access_tokens"\nheader = "Authorization: Bearer %s"\nrequest = "POST"\n' \
      "$GITHUB_APP_INSTALLATION_ID" "$jwt" | curl -sS --fail --max-time 10 -K - | jq -r '.token // empty') ||
      { warn "could not mint an installation token"; return 1; }
    http_body "https://api.github.com/installation/repositories?per_page=100" "Authorization: Bearer $itoken" |
      jq -e --arg r "$REPO" '.repositories[] | select(.full_name == $r)' >/dev/null ||
      { warn "the installation does not include $REPO"; return 1; }
  fi
  say "GitHub accepts the key, and the installation covers $REPO."
  write_env GITHUB_APP_ID "$GITHUB_APP_ID"
  write_env GITHUB_APP_INSTALLATION_ID "$GITHUB_APP_INSTALLATION_ID"
  [[ -n "$PROJECT_BUILD" ]] || { warn "hermes-build is unknown, run stage 1 first"; return 1; }
  store_both GITHUB_APP_ID "$GITHUB_APP_ID" || return 1
  store_both GITHUB_APP_INSTALLATION_ID "$GITHUB_APP_INSTALLATION_ID" || return 1
  store_both GITHUB_APP_PRIVATE_KEY "$(cat "$GITHUB_APP_PEM")" || return 1
  if confirm "Delete the local .pem now that Bitwarden holds it?"; then rm -f "$GITHUB_APP_PEM"; fi
}

# ── stage 5: rotate Miso's GitHub token ───────────────────────────────────

# Part of Miso's GITHUB_TOKEN leaked into a transcript. Skipping leaves the stage pending.
s_github_token() {
  need bws jq curl || return 1
  need_admin || return 1
  load_ids
  local code
  open_url "https://github.com/settings/tokens"
  step "Create a new token with the same scopes as the one Miso uses. Keep the old one for now."
  ask_secret GITHUB_NEW_TOKEN "Paste the new token (Enter to leave this pending):"
  [[ -n "$GITHUB_NEW_TOKEN" ]] || return 1
  code=$(http_get "https://api.github.com/user" "Authorization: Bearer $GITHUB_NEW_TOKEN") || true
  [[ "$code" == 200 ]] || { warn "GitHub answered $code for the new token"; return 1; }
  store GITHUB_TOKEN "$GITHUB_NEW_TOKEN" "$PROJECT_OPS" || return 1
  step "Restart Miso (kubectl -n hermes rollout restart deploy/hermes) and check it reaches GitHub."
  step "Then delete the old token on GitHub."
  confirm "Old token deleted?" || { SKIPPED+=("delete Miso's old GitHub token"); return 1; }
}

# ── stage 6: branch ruleset ───────────────────────────────────────────────

s_ruleset() {
  need gh jq || return 1
  local body existing
  gh auth status >/dev/null 2>&1 || { warn "gh is not logged in (gh auth login)"; return 1; }
  gh api "repos/$REPO/contents/.github/CODEOWNERS" >/dev/null 2>&1 ||
    warn "No .github/CODEOWNERS on the default branch yet. Merge the CODEOWNERS PR first, or the code-owner rule bites nothing."
  body=$(jq -n '{
    name: "main-code-owner-review",
    target: "branch",
    enforcement: "active",
    conditions: {ref_name: {include: ["~DEFAULT_BRANCH"], exclude: []}},
    bypass_actors: [{actor_id: 5, actor_type: "RepositoryRole", bypass_mode: "pull_request"}],
    rules: [
      {type: "pull_request", parameters: {
        required_approving_review_count: 0, require_code_owner_review: true,
        dismiss_stale_reviews_on_push: false, require_last_push_approval: false,
        required_review_thread_resolution: false}},
      {type: "required_status_checks", parameters: {
        strict_required_status_checks_policy: false,
        required_status_checks: [{context: "validate"}, {context: "YAML Lint"}, {context: "Markdown Lint"}, {context: "Ansible Lint"}]}},
      {type: "deletion"},
      {type: "non_fast_forward"}
    ]}')
  existing=$(gh api "repos/$REPO/rulesets" --jq '.[] | select(.name == "main-code-owner-review") | .id' | head -n1) || return 1
  say "Ruleset to apply to $REPO (repo admins may bypass through a PR, so your own PRs can merge):"
  jq -C . <<< "$body" | sed 's/^/    /'
  if [[ -n "$existing" ]]; then
    say "It already exists as ruleset $existing: this command updates it."
    confirm "Run: gh api -X PUT repos/$REPO/rulesets/$existing --input -" || return 1
    gh api -X PUT "repos/$REPO/rulesets/$existing" --input - <<< "$body" >/dev/null || return 1
  else
    confirm "Run: gh api -X POST repos/$REPO/rulesets --input -" || return 1
    gh api -X POST "repos/$REPO/rulesets" --input - <<< "$body" >/dev/null || return 1
  fi
  gh api "repos/$REPO/rulesets" --jq '.[] | select(.name == "main-code-owner-review") | "  ✓ active: \(.name) (\(.enforcement))"'
}

# ── stage 7: Build's Telegram bot ─────────────────────────────────────────

s_telegram() {
  need bws jq curl || return 1
  need_admin || return 1
  load_ids
  local reply
  open_url "https://t.me/BotFather"
  step "Send /newbot, give it a name and a username ending in bot (for example hermes_build_bot)."
  step "Copy the HTTP API token BotFather replies with."
  ask_secret TELEGRAM_BUILD_TOKEN "Paste the bot token:"
  reply=$({ printf 'url = "https://api.telegram.org/bot%s/getMe"\n' "$TELEGRAM_BUILD_TOKEN"; } | curl -sS --max-time 10 -K -) || true
  jq -e '.ok == true' <<< "$reply" >/dev/null 2>&1 || { warn "Telegram rejected the token"; return 1; }
  say "Token is valid for @$(jq -r '.result.username' <<< "$reply")."
  store TELEGRAM_BOT_TOKEN "$TELEGRAM_BUILD_TOKEN" "$PROJECT_BUILD" || return 1
  step "Your numeric Telegram user ID is shown by @userinfobot. The gateway allowlist needs it."
  ask TELEGRAM_BUILD_USER "Your Telegram user ID (Enter to skip):"
  if [[ -n "$TELEGRAM_BUILD_USER" ]]; then
    store TELEGRAM_ALLOWED_USERS "$TELEGRAM_BUILD_USER" "$PROJECT_BUILD" || return 1
    note "TELEGRAM_BOT_TOKEN and TELEGRAM_ALLOWED_USERS are the names the running gateway reads."
  fi
}

# ── stage 8: Miso's SSH key ───────────────────────────────────────────────

# ssh_probe KEY HOST [USER]
ssh_probe() {
  ssh -i "$1" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=5 \
    -o StrictHostKeyChecking=accept-new -o LogLevel=ERROR "${3:-root}@$2" true 2>/dev/null
}

s_ssh() {
  need bws jq ssh ssh-keygen || return 1
  need_admin || return 1
  load_ids
  local dir key pub entry name ip existing pending=()
  dir=$(mktemp -d)
  key="$dir/miso_ed25519"
  pub="$key.pub"
  existing=$(bws_get MISO_SSH_PRIVATE_KEY "$PROJECT_OPS") || { rm -rf "$dir"; return 1; }
  if [[ -n "$existing" ]]; then
    say "Miso's key already lives in hermes-ops, so this reuses it."
    printf '%s\n' "$existing" > "$key"
    chmod 600 "$key"
    ssh-keygen -y -f "$key" > "$pub" || { rm -rf "$dir"; return 1; }
  else
    ssh-keygen -q -t ed25519 -N "" -C "hermes-miso" -f "$key" || { rm -rf "$dir"; return 1; }
    store MISO_SSH_PRIVATE_KEY "$(cat "$key")" "$PROJECT_OPS" || { rm -rf "$dir"; return 1; }
  fi
  say "Public half:"
  say "  $(cat "$pub")"
  command -v pbcopy >/dev/null 2>&1 && { pbcopy < "$pub"; note "copied to the clipboard"; }

  say "Proxmox nodes (including mole-proxmox, the Proxmox side of mole) and the Technitium LXCs: ssh-copy-id through your own key."
  note "Proxmox shares /root/.ssh/authorized_keys across the cluster, so one node may be enough."
  warn "Technitium keys: tf/technitium.tf technitium_ssh_public_keys is the durable path."
  warn "A key added with ssh-copy-id is dropped on the next tofu apply, until the follow-up PR adds it there."
  for entry in $PVE_HOSTS $TECHNITIUM_HOSTS; do
    name="${entry%%:*}"
    ip="${entry#*:}"
    if ssh_probe "$key" "$ip"; then
      printf '  %s✓%s %s (%s) already accepts the key\n' "$GREEN" "$RESET" "$name" "$ip"
      continue
    fi
    if confirm "Run: ssh-copy-id -i <miso.pub> root@$ip ($name)?" &&
      ssh-copy-id -o StrictHostKeyChecking=accept-new -i "$pub" "root@$ip" && ssh_probe "$key" "$ip"; then
      printf '  %s✓%s %s accepts the key\n' "$GREEN" "$RESET" "$name"
    else
      warn "$name does not accept the key yet"
      pending+=("$name")
    fi
  done

  say "TrueNAS on mole (10.10.20.20) is manual because the UI replaces the whole key list."
  open_url "https://10.10.20.20/ui/credentials/users"
  step "Local Users → $TRUENAS_SSH_USER → Edit → Authorized Keys: append the public key above. Allow passwordless sudo."
  step "System → Services: SSH must be running, with root login by key allowed."
  pause "Key saved on mole?"
  if ssh_probe "$key" 10.10.20.20 "$TRUENAS_SSH_USER"; then
    say "mole accepts the key."
  else
    warn "TrueNAS on mole refuses the key for $TRUENAS_SSH_USER"
    pending+=(mole)
  fi
  rm -rf "$dir"
  (( ${#pending[@]} == 0 )) || { warn "still pending: ${pending[*]}"; return 1; }
}

# ── stage 9: TrueNAS API key ──────────────────────────────────────────────

s_truenas() {
  need bws jq curl || return 1
  need_admin || return 1
  load_ids
  local code
  ask TRUENAS_HOST "TrueNAS on mole, address [10.10.20.20]:"
  [[ -n "$TRUENAS_HOST" ]] || TRUENAS_HOST=10.10.20.20
  write_env TRUENAS_HOST "$TRUENAS_HOST"
  open_url "https://$TRUENAS_HOST/ui/apikeys"
  step "Add → name hermes-miso → Save. Copy the key now, it is shown once."
  note "On recent TrueNAS the key follows the user it is created for, so create it as the user Miso should act as."
  ask_secret TRUENAS_KEY "Paste the API key:"
  [[ -n "$TRUENAS_KEY" ]] || return 1
  code=$(http_get "https://$TRUENAS_HOST/api/v2.0/system/version" "Authorization: Bearer $TRUENAS_KEY" insecure) || true
  [[ "$code" == 200 ]] || { warn "TrueNAS answered $code, so the stored key is unchanged"; return 1; }
  say "TrueNAS accepts the key."
  store TRUENAS_API_KEY "$TRUENAS_KEY" "$PROJECT_OPS"
}

# ── stage 10: Proxmox miso@pve token ───────────────────────────────────────

s_proxmox() {
  need bws jq curl ssh || return 1
  need_admin || return 1
  load_ids
  local node=10.10.10.10 tokens out secret code old id
  id="hermes-$(date +%Y%m%d%H%M)"
  say "Endpoint is https://$node:8006 (tf/variables.tf). The commands below run as root on $node:"
  say "  pveum user add miso@pve --comment 'Hermes Miso'"
  say "  pveum aclmod / -user miso@pve -role PVEVMAdmin"
  say "  pveum user token add miso@pve $id --privsep 0 --output-format json"
  note "Older hermes tokens are removed only after the new one is stored."
  confirm "Run them over ssh?" || return 1
  if ! owner_ssh "root@$node" "pveum user list --output-format json" | jq -e '.[] | select(.userid == "miso@pve")' >/dev/null; then
    owner_ssh "root@$node" "pveum user add miso@pve --comment 'Hermes Miso'" || return 1
  fi
  owner_ssh "root@$node" "pveum aclmod / -user miso@pve -role PVEVMAdmin" || return 1
  tokens=$(owner_ssh "root@$node" "pveum user token list miso@pve --output-format json") || return 1
  out=$(owner_ssh "root@$node" "pveum user token add miso@pve $id --privsep 0 --output-format json") || return 1
  secret=$(jq -r '.value' <<< "$out")
  [[ -n "$secret" && "$secret" != null ]] || { warn "no token value returned"; return 1; }
  code=$(http_get "https://$node:8006/api2/json/version" "Authorization: PVEAPIToken=miso@pve!$id=$secret" insecure) || true
  [[ "$code" == 200 ]] || { warn "Proxmox answered $code for the new token"; return 1; }
  say "Proxmox accepts the token."
  store PROXMOX_API_TOKEN "miso@pve!$id=$secret" "$PROJECT_OPS" || return 1
  for old in $(jq -r '.[].tokenid | select(startswith("hermes"))' <<< "$tokens"); do
    step "Restart Miso (kubectl -n hermes rollout restart deploy/hermes) before removing the old token."
    confirm "Remove the old token miso@pve!$old?" || { SKIPPED+=("remove Proxmox token miso@pve!$old"); continue; }
    owner_ssh "root@$node" "pveum user token remove miso@pve $old" || return 1
  done
}

# ── stage 11: Technitium token ────────────────────────────────────────────

s_technitium() {
  need bws jq curl || return 1
  need_admin || return 1
  load_ids
  local reply
  ask TECHNITIUM_URL "Technitium URL on the primary:"
  [[ -n "$TECHNITIUM_URL" ]] || TECHNITIUM_URL="https://10.10.20.71:53443"
  write_env TECHNITIUM_URL "$TECHNITIUM_URL"
  open_url "$TECHNITIUM_URL"
  step "Administration → Sessions → Create Token."
  step "Username admin, token name hermes-miso. Copy the token now."
  note "Technitium's UI wording may differ by version. The token must be a non-expiring API token."
  ask_secret TECHNITIUM_TOKEN "Paste the token:"
  [[ -n "$TECHNITIUM_TOKEN" ]] || return 1
  reply=$(http_body "$TECHNITIUM_URL/api/zones/list?token=$TECHNITIUM_TOKEN" "" insecure) || { warn "Technitium unreachable"; return 1; }
  jq -e '.status == "ok"' <<< "$reply" >/dev/null 2>&1 || { warn "Technitium rejected the token"; return 1; }
  say "Technitium accepts the token."
  store TECHNITIUM_API_TOKEN "$TECHNITIUM_TOKEN" "$PROJECT_OPS" || return 1
  store TECHNITIUM_URL "$TECHNITIUM_URL" "$PROJECT_OPS"
}

# ── stage 12: Talos os:admin config ───────────────────────────────────────

s_talos() {
  need bws jq talosctl || return 1
  need_admin || return 1
  load_ids
  local node="${TALOS_NODE:-10.10.20.51}" src dir
  [[ -f tf/output/talosconfig ]] && src="$ROOT/tf/output/talosconfig" || src="$HOME/.talos/config"
  say "tf writes the admin talosconfig to tf/output/talosconfig (modules/talos-cluster/bootstrap.tf)."
  say "talosctl config new asks a control plane for a fresh client cert limited to os:admin."
  ask TALOS_SRC "Existing admin talosconfig [$src]:"
  [[ -n "$TALOS_SRC" ]] || TALOS_SRC="$src"
  write_env TALOS_SRC "$TALOS_SRC"
  dir=$(mktemp -d)
  talosctl --talosconfig "$TALOS_SRC" config new "$dir/talosconfig" --roles os:admin --crt-ttl 8760h -n "$node" -e "$node" ||
    { rm -rf "$dir"; return 1; }
  talosctl --talosconfig "$dir/talosconfig" -n "$node" -e "$node" version >/dev/null 2>&1 ||
    { warn "the new config cannot reach $node"; rm -rf "$dir"; return 1; }
  say "The new config works against $node."
  store TALOSCONFIG "$(cat "$dir/talosconfig")" "$PROJECT_OPS"
  local rc=$?
  rm -rf "$dir"
  note "The certificate lasts one year. Re-run this stage to rotate it."
  return "$rc"
}

# ── stage 13: clean-up ────────────────────────────────────────────────────

s_cleanup() {
  say "Left for you to do:"
  step "Check the three ClusterSecretStores report Ready: kubectl get clustersecretstores."
  step "Revoke Miso's old access token in Bitwarden, once Miso runs on the miso-gateway token."
  step "Append the Miso public key to technitium_ssh_public_keys in tf/technitium.tf."
  note "Wizard state: $STATE_DIR (IDs and paths only, no secrets)."
}

# ── run ───────────────────────────────────────────────────────────────────

load_ids
banner "Hermes split: owner setup"

run "Bitwarden: machine accounts" projects s_projects
run "Bitwarden: seed hermes-build" copy s_copy
run "Gateway tokens and ESO bootstrap Secrets" "tokens-$KUBE_CONTEXT" s_tokens
run "GitHub App for the agents" github_app s_github_app
run "GitHub: rotate Miso's token" github_token s_github_token
run "GitHub: branch ruleset" ruleset s_ruleset
run "Telegram: Build bot" telegram s_telegram
run "Miso SSH key" ssh s_ssh
run "TrueNAS API key" truenas s_truenas
run "Proxmox: miso@pve token" proxmox s_proxmox
run "Technitium API token" technitium s_technitium
run "Talos: os:admin config" talos s_talos
run "Clean-up" cleanup s_cleanup

finish
