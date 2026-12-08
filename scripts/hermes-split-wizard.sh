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

TOTAL_STAGES=14

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/hermes-split-wizard"
ENV_FILE="${HERMES_WIZARD_ENV:-$STATE_DIR/ids.env}" # non-secret IDs and paths only
DONE_FILE="$STATE_DIR/done"
mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR"
touch "$DONE_FILE"

REPO="lewisjared/home-infra"
BW_URL="${BW_URL:-https://vault.bitwarden.com}"
OLD_PROJECT_DEFAULT="1b86225f-e147-4c16-9383-b47500348d9b"
# ClusterSecretStores are bitwarden-<tier>, with bootstrap Secrets bitwarden-<tier>-auth (PR #456).
# The key is `token`, as in docs/EXTERNAL-SECRETS.md.
MISO_AUTH_SECRET="${MISO_AUTH_SECRET:-bitwarden-hermes-ops-auth}"
BUILD_AUTH_SECRET="${BUILD_AUTH_SECRET:-bitwarden-hermes-build-auth}"
CLUSTER_TIERS="platform data apps backup db-roles"
KUBE_CONTEXT="${KUBE_CONTEXT:-home-prod}"
PVE_HOSTS="churro:10.10.10.10 mole-proxmox:10.10.10.11 taco:10.10.10.12 nacho:10.10.10.13 tamale:10.10.10.14"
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
  read -r reply || true
  if [[ "$reply" =~ ^[Ss] ]]; then
    SKIPPED+=("stage $1 skipped")
    return 1
  fi
}

# run "Name" ID FUNCTION: one stage with skip and resume.
run() {
  stage "$1"
  if gate "$2"; then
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
  for k in PROJECT_OLD PROJECT_OPS PROJECT_BUILD PROJECT_SHARED PROJECT_MAC PROJECT_CLUSTER_PLATFORM PROJECT_CLUSTER_DATA PROJECT_CLUSTER_APPS PROJECT_CLUSTER_BACKUP PROJECT_CLUSTER_DB_ROLES EXTRA_SHARED; do
    v=$(_existing "$k" || true)
    printf -v "$k" '%s' "$v"
  done
}

# cvar TIER: the ID variable of a cluster project, such as db-roles → PROJECT_CLUSTER_DB_ROLES.
cvar() { printf 'PROJECT_CLUSTER_%s' "$(printf '%s' "$1" | tr '[:lower:]-' '[:upper:]_')"; }

bwsa() { BWS_ACCESS_TOKEN="$PROVISIONER_TOKEN" bws "$@"; }

need_admin() {
  [[ -n "${PROVISIONER_TOKEN:-}" ]] && return 0
  ask_secret PROVISIONER_TOKEN "Paste the hermes-provisioner access token:"
  [[ -n "$PROVISIONER_TOKEN" ]] || { warn "no token given"; return 1; }
}

# bws_put KEY VALUE PROJECT_ID: create the secret, or update it when it already exists.
bws_put() {
  local id
  id=$(bwsa secret list "$3" | jq -r --arg k "$1" '.[] | select(.key == $k) | .id' | head -n1) || return 1
  if [[ -n "$id" ]]; then
    bwsa secret edit "$id" --value "$2" >/dev/null
  else
    bwsa secret create "$1" "$2" "$3" >/dev/null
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

# bws_get KEY PROJECT_ID prints the value of an existing secret, or nothing.
bws_get() {
  bwsa secret list "$2" | jq -r --arg k "$1" '.[] | select(.key == $k) | .value' | head -n1
}

# can_read TOKEN PROJECT_ID
can_read() { BWS_ACCESS_TOKEN="$1" bws secret list "$2" >/dev/null 2>&1; }

# http_get URL HEADER [insecure]: GET with the secret kept off the process list.
http_get() {
  {
    printf 'url = "%s"\n' "$1"
    [[ -z "${2:-}" ]] || printf 'header = "%s"\n' "$2"
    [[ -z "${3:-}" ]] || printf 'insecure\n'
  } | curl -sS --max-time 10 -o /dev/null -w '%{http_code}' -K -
}

owner_ssh() { ssh -o StrictHostKeyChecking=accept-new "$@"; }

# ── stage 1: Bitwarden projects and machine accounts ──────────────────────

s_projects() {
  need bws jq || return 1
  say "Projects and machine accounts can only be created in the web vault."
  open_url "$BW_URL/#/sm"
  step "Projects → New project, four times: hermes-ops, hermes-build, hermes-shared, hermes-mac."
  step "Machine accounts → New, named hermes-provisioner."
  step "Projects → also check that cluster-platform, cluster-data, cluster-apps, cluster-backup and cluster-db-roles exist (PR #456 uses them). Create any that are missing."
  step "Its Projects tab: add the four new projects, the five cluster projects and the existing one, each as 'Can read, write'."
  step "Its Access tokens tab: create a token, copy it now (shown once)."
  pause "Done so far?"
  step "Machine accounts → New, three more, with these project grants:"
  say "    hermes-miso:   hermes-ops (read, write), hermes-shared (read),"
  say "                   the five cluster-* projects (read, write: Miso creates and rotates app secrets)"
  say "    hermes-build:  hermes-build (read, write), hermes-shared (read)"
  say "    hermes-mac:    hermes-mac (read, write), hermes-shared (read)"
  note "Optional: one more machine account per cluster-* project with read on just that project, for the ESO stores (stage 4)."
  note "Their tokens come in stage 3. hermes-mac's token is for the Mac and never enters this repo."
  pause "Machine accounts created?"
  need_admin || return 1
  local projects name var id
  projects=$(bwsa project list) || { warn "provisioner token rejected"; return 1; }
  for name in ops build shared mac; do
    var="PROJECT_$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]')"
    id=$(jq -r --arg n "hermes-$name" '.[] | select(.name == $n) | .id' <<< "$projects" | head -n1)
    [[ -n "$id" ]] || { warn "project hermes-$name not visible to the provisioner"; return 1; }
    write_env "$var" "$id"
  done
  for name in $CLUSTER_TIERS; do
    var=$(cvar "$name")
    id=$(jq -r --arg n "cluster-$name" '.[] | select(.name == $n) | .id' <<< "$projects" | head -n1)
    if [[ -n "$id" ]]; then
      write_env "$var" "$id"
    else
      warn "project cluster-$name is not visible to the provisioner, so Miso's access to it cannot be verified"
    fi
  done
  [[ -n "$(_existing PROJECT_OLD || true)" ]] || write_env PROJECT_OLD "$OLD_PROJECT_DEFAULT"
  load_ids
  can_read "$PROVISIONER_TOKEN" "$PROJECT_OLD" || { warn "provisioner cannot read the existing project"; return 1; }
  say "All five projects are readable by the provisioner."
}

# ── stage 2: copy existing secrets ────────────────────────────────────────

dest_for() {
  if [[ "$1" =~ $SHARED_RE ]] || [[ " $EXTRA_SHARED " == *" $1 "* ]]; then
    printf 'shared'
  else
    printf 'ops'
  fi
}

s_copy() {
  need bws jq || return 1
  need_admin || return 1
  load_ids
  local secrets n i key dest target existing failed=0
  secrets=$(bwsa secret list "$PROJECT_OLD") || return 1
  n=$(jq length <<< "$secrets")
  [[ "$n" -gt 0 ]] || { say "The old project is empty."; return 0; }
  say "Hindsight, Exa and model keys go to hermes-shared, the rest to hermes-ops."
  say "This copies. The old project stays intact, so the running Miso keeps working until stage 3 has rolled out."
  printf '  Extra names for hermes-shared, space separated (Enter for none): '
  read -r EXTRA_SHARED || true
  write_env EXTRA_SHARED "$EXTRA_SHARED"
  for ((i = 0; i < n; i++)); do
    key=$(jq -r ".[$i].key" <<< "$secrets")
    printf '    %-36s → hermes-%s\n' "$key" "$(dest_for "$key")"
  done
  confirm "Copy these secrets?" || return 1
  for ((i = 0; i < n; i++)); do
    key=$(jq -r ".[$i].key" <<< "$secrets")
    dest=$(dest_for "$key")
    if [[ "$dest" == shared ]]; then target="$PROJECT_SHARED"; else target="$PROJECT_OPS"; fi
    existing=$(bwsa secret list "$target" | jq -r --arg k "$key" '.[] | select(.key == $k) | .id' | head -n1)
    if [[ -n "$existing" ]]; then
      printf '  %s•%s %s is already in hermes-%s\n' "$BLUE" "$RESET" "$key" "$dest"
    elif bwsa secret create "$key" "$(jq -r ".[$i].value" <<< "$secrets")" "$target" --note "$(jq -r ".[$i].note // \"\"" <<< "$secrets")" >/dev/null; then
      printf '  %s✓ copied%s %s\n' "$GREEN" "$RESET" "$key"
    else
      warn "failed to copy $key"
      failed=1
    fi
  done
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
  need bws kubectl || return 1
  need_admin || return 1
  load_ids
  local t v id name
  ask_secret MISO_TOKEN "Paste the hermes-miso access token:"
  ask_secret BUILD_TOKEN "Paste the hermes-build access token:"
  for t in "$MISO_TOKEN" "$BUILD_TOKEN"; do
    [[ "$t" =~ ^[A-Za-z0-9._:=+/-]+$ ]] || { warn "a token is empty or has unexpected characters"; return 1; }
  done
  if ! can_read "$MISO_TOKEN" "$PROJECT_OPS" || ! can_read "$MISO_TOKEN" "$PROJECT_SHARED"; then
    warn "miso token cannot read ops and shared"
    return 1
  fi
  for name in $CLUSTER_TIERS; do
    v=$(cvar "$name")
    id="${!v}"
    [[ -n "$id" ]] || continue
    can_read "$MISO_TOKEN" "$id" || { warn "miso token cannot read cluster-$name"; return 1; }
    ! can_read "$BUILD_TOKEN" "$id" || { warn "build token can read cluster-$name, so tighten its grants"; return 1; }
  done
  ! can_read "$MISO_TOKEN" "$PROJECT_BUILD" || { warn "miso token can read hermes-build, so tighten its grants"; return 1; }
  if ! can_read "$BUILD_TOKEN" "$PROJECT_BUILD" || ! can_read "$BUILD_TOKEN" "$PROJECT_SHARED"; then
    warn "build token cannot read build and shared"
    return 1
  fi
  ! can_read "$BUILD_TOKEN" "$PROJECT_OPS" || { warn "build token can read hermes-ops, so tighten its grants"; return 1; }
  say "Both tokens reach exactly their projects."

  store BWS_ACCESS_TOKEN "$MISO_TOKEN" "$PROJECT_OPS" || return 1
  store BWS_ACCESS_TOKEN "$BUILD_TOKEN" "$PROJECT_BUILD" || return 1

  say "Bootstrap Secrets go into the external-secrets namespace of context $KUBE_CONTEXT, out of band and never into git:"
  say "  $MISO_AUTH_SECRET   for the ClusterSecretStore bitwarden-hermes-ops"
  say "  $BUILD_AUTH_SECRET  for the ClusterSecretStore bitwarden-hermes-build"
  note "The stores come from PR #456. Set MISO_AUTH_SECRET or BUILD_AUTH_SECRET if its Secret names differ."
  kubectl --context "$KUBE_CONTEXT" get namespace external-secrets >/dev/null 2>&1 ||
    { warn "namespace external-secrets not found in $KUBE_CONTEXT: merge the ESO PR first"; return 1; }
  confirm "Create or replace both Secrets in $KUBE_CONTEXT?" || return 1
  bootstrap_secret "$MISO_AUTH_SECRET" "$MISO_TOKEN" || return 1
  bootstrap_secret "$BUILD_AUTH_SECRET" "$BUILD_TOKEN" || return 1
  say "Created. Recovery copies of both tokens belong in your Bitwarden Password Manager."
}

# ── stage 4: cluster store tokens (optional) ──────────────────────────────

s_cluster_stores() {
  need bws kubectl || return 1
  load_ids
  local name var id secret tok
  say "One bootstrap Secret per cluster store: bitwarden-cluster-<tier>-auth, from a machine account with read on that tier's project."
  for name in $CLUSTER_TIERS; do
    var=$(cvar "$name")
    id="${!var}"
    secret="bitwarden-cluster-$name-auth"
    [[ -n "$id" ]] || { warn "project cluster-$name is unknown, so it is skipped"; continue; }
    confirm "Bootstrap $secret for the store bitwarden-cluster-$name?" || continue
    ask_secret tok "Paste the access token for cluster-$name:"
    [[ "$tok" =~ ^[A-Za-z0-9._:=+/-]+$ ]] || { warn "empty token or unexpected characters"; continue; }
    can_read "$tok" "$id" || { warn "that token cannot read cluster-$name"; continue; }
    if bootstrap_secret "$secret" "$tok"; then
      printf '  %s✓ created%s %s\n' "$GREEN" "$RESET" "$secret"
    else
      warn "could not create $secret"
    fi
  done
  note "Keep a recovery copy of each token in your Bitwarden Password Manager."
}

# ── stage 5: GitHub App ───────────────────────────────────────────────────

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
  local name="${GH_APP_NAME:-lewisjared-hermes-agents}" jwt code
  say "The agents push and merge as a GitHub App, not as you. Miso and Build both read it from hermes-shared."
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
  code=$(http_get "https://api.github.com/app/installations/$GITHUB_APP_INSTALLATION_ID" "Authorization: Bearer $jwt") || true
  [[ "$code" == 200 ]] || { warn "GitHub answered $code: App ID, key or installation ID is wrong"; return 1; }
  say "GitHub accepts the key and the installation."
  write_env GITHUB_APP_ID "$GITHUB_APP_ID"
  write_env GITHUB_APP_INSTALLATION_ID "$GITHUB_APP_INSTALLATION_ID"
  store GITHUB_APP_ID "$GITHUB_APP_ID" "$PROJECT_SHARED" || return 1
  store GITHUB_APP_INSTALLATION_ID "$GITHUB_APP_INSTALLATION_ID" "$PROJECT_SHARED" || return 1
  store GITHUB_APP_PRIVATE_KEY "$(cat "$GITHUB_APP_PEM")" "$PROJECT_SHARED" || return 1
  if confirm "Delete the local .pem now that Bitwarden holds it?"; then rm -f "$GITHUB_APP_PEM"; fi
  rotate_github_token
}

# Miso's GITHUB_TOKEN leaked partly into a transcript, so it is replaced here.
rotate_github_token() {
  local code old
  say "Rotate Miso's current GITHUB_TOKEN, because part of it leaked into a transcript."
  open_url "https://github.com/settings/tokens"
  step "Find the token Miso uses, then Regenerate token (or delete it and create a new one with the same scopes)."
  ask_secret GITHUB_NEW_TOKEN "Paste the new token (Enter to skip):"
  [[ -n "$GITHUB_NEW_TOKEN" ]] || { SKIPPED+=("rotate Miso's GITHUB_TOKEN"); return 0; }
  code=$(http_get "https://api.github.com/user" "Authorization: Bearer $GITHUB_NEW_TOKEN") || true
  [[ "$code" == 200 ]] || { warn "GitHub answered $code for the new token"; return 1; }
  store GITHUB_TOKEN "$GITHUB_NEW_TOKEN" "$PROJECT_OPS" || return 1
  old=$(bwsa secret list "$PROJECT_OLD" | jq -r '.[] | select(.key == "GITHUB_TOKEN") | .id' | head -n1)
  if [[ -n "$old" ]]; then
    store GITHUB_TOKEN "$GITHUB_NEW_TOKEN" "$PROJECT_OLD" || return 1
    note "The old project holds the new value too, so the running Miso keeps working until the switch."
  fi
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
        required_status_checks: [{context: "validate"}, {context: "YAML Lint"}, {context: "Markdown Lint"}, {context: "Ansible Lint"}]}}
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

ssh_probe() {
  ssh -i "$1" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=5 \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "root@$2" true 2>/dev/null
}

s_ssh() {
  need bws jq ssh ssh-keygen || return 1
  need_admin || return 1
  load_ids
  local dir key pub entry name ip existing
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
    confirm "Run: ssh-copy-id -i <miso.pub> root@$ip ($name)?" || continue
    ssh-copy-id -o StrictHostKeyChecking=accept-new -i "$pub" "root@$ip" || { warn "ssh-copy-id failed for $name"; continue; }
    if ssh_probe "$key" "$ip"; then
      printf '  %s✓%s %s accepts the key\n' "$GREEN" "$RESET" "$name"
    else
      warn "$name still refuses the key"
    fi
  done

  say "TrueNAS on mole (10.10.20.20) is manual because the UI replaces the whole key list."
  open_url "https://10.10.20.20/ui/credentials/users"
  step "Local Users → root (or a dedicated user) → Edit → Authorized Keys: append the public key above."
  step "System → Services: SSH must be running, with root login by key allowed."
  pause "Key saved on mole?"
  if ssh_probe "$key" 10.10.20.20; then
    say "mole accepts the key."
  else
    warn "TrueNAS on mole refuses the key as root (a dedicated user is not probed)"
  fi
  rm -rf "$dir"
}

# ── stage 9: TrueNAS API key ──────────────────────────────────────────────

s_truenas() {
  need bws curl || return 1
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
  if [[ "$code" == 200 ]]; then say "TrueNAS accepts the key."; else warn "REST answered $code: could not verify, check the key by hand"; fi
  store TRUENAS_API_KEY "$TRUENAS_KEY" "$PROJECT_OPS"
}

# ── stage 10: Proxmox miso@pve token ───────────────────────────────────────

s_proxmox() {
  need bws jq curl ssh || return 1
  need_admin || return 1
  load_ids
  local node=10.10.10.10 tokens out secret code
  say "Endpoint is https://$node:8006 (tf/variables.tf). The commands below run as root on $node:"
  say "  pveum user add miso@pve --comment 'Hermes Miso'"
  say "  pveum aclmod / -user miso@pve -role PVEVMAdmin"
  say "  pveum user token add miso@pve hermes --privsep 0 --output-format json"
  confirm "Run them over ssh?" || return 1
  if ! owner_ssh "root@$node" "pveum user list --output-format json" | jq -e '.[] | select(.userid == "miso@pve")' >/dev/null; then
    owner_ssh "root@$node" "pveum user add miso@pve --comment 'Hermes Miso'" || return 1
  fi
  owner_ssh "root@$node" "pveum aclmod / -user miso@pve -role PVEVMAdmin" || return 1
  tokens=$(owner_ssh "root@$node" "pveum user token list miso@pve --output-format json") || return 1
  if jq -e '.[] | select(.tokenid == "hermes")' <<< "$tokens" >/dev/null; then
    confirm "Token miso@pve!hermes exists and its value cannot be read back. Rotate it?" || return 1
    owner_ssh "root@$node" "pveum user token remove miso@pve hermes" || return 1
  fi
  out=$(owner_ssh "root@$node" "pveum user token add miso@pve hermes --privsep 0 --output-format json") || return 1
  secret=$(jq -r '.value' <<< "$out")
  [[ -n "$secret" && "$secret" != null ]] || { warn "no token value returned"; return 1; }
  code=$(http_get "https://$node:8006/api2/json/version" "Authorization: PVEAPIToken=miso@pve!hermes=$secret" insecure) || true
  [[ "$code" == 200 ]] || { warn "Proxmox answered $code for the new token"; return 1; }
  say "Proxmox accepts the token."
  store PROXMOX_API_TOKEN "miso@pve!hermes=$secret" "$PROJECT_OPS"
}

# ── stage 11: Technitium token ────────────────────────────────────────────

s_technitium() {
  need bws curl || return 1
  need_admin || return 1
  load_ids
  local code
  ask TECHNITIUM_URL "Technitium URL on the primary:"
  [[ -n "$TECHNITIUM_URL" ]] || TECHNITIUM_URL="https://10.10.20.71:53443"
  write_env TECHNITIUM_URL "$TECHNITIUM_URL"
  open_url "$TECHNITIUM_URL"
  step "Administration → Sessions → Create Token."
  step "Username admin, token name hermes-miso. Copy the token now."
  note "Technitium's UI wording may differ by version. The token must be a non-expiring API token."
  ask_secret TECHNITIUM_TOKEN "Paste the token:"
  [[ -n "$TECHNITIUM_TOKEN" ]] || return 1
  code=$(http_get "$TECHNITIUM_URL/api/zones/list?token=$TECHNITIUM_TOKEN" "" insecure) || true
  [[ "$code" == 200 ]] || { warn "Technitium answered $code"; return 1; }
  say "Technitium accepts the token."
  store TECHNITIUM_API_TOKEN "$TECHNITIUM_TOKEN" "$PROJECT_OPS" || return 1
  store TECHNITIUM_URL "$TECHNITIUM_URL" "$PROJECT_OPS"
}

# ── stage 12: Talos os:admin config ───────────────────────────────────────

s_talos() {
  need bws talosctl || return 1
  need_admin || return 1
  load_ids
  local node=10.10.20.11 src dir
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

# ── stage 13: delete old copies ───────────────────────────────────────────

s_delete_old() {
  need bws jq || return 1
  need_admin || return 1
  load_ids
  local secrets n i key dest target copy ids="" names=""
  warn "Only run this after the new Miso token has reconciled and Miso reads from hermes-ops."
  confirm "Has that been confirmed (for example hermes-ops secrets resolve in the Miso pod)?" || return 1
  secrets=$(bwsa secret list "$PROJECT_OLD") || return 1
  n=$(jq length <<< "$secrets")
  for ((i = 0; i < n; i++)); do
    key=$(jq -r ".[$i].key" <<< "$secrets")
    dest=$(dest_for "$key")
    if [[ "$dest" == shared ]]; then target="$PROJECT_SHARED"; else target="$PROJECT_OPS"; fi
    copy=$(bws_get "$key" "$target")
    if [[ -n "$copy" && "$copy" == "$(jq -r ".[$i].value" <<< "$secrets")" ]]; then
      ids="$ids $(jq -r ".[$i].id" <<< "$secrets")"
      names="$names $key"
    else
      warn "$key has no identical copy in hermes-$dest, so it stays"
    fi
  done
  [[ -n "$ids" ]] || { say "Nothing to delete."; return 0; }
  say "Identical copies exist for:$names"
  confirm "Delete these from the old project? This cannot be undone." || return 1
  # shellcheck disable=SC2086 # IDs contain no whitespace
  bwsa secret delete $ids >/dev/null || return 1
  say "Deleted."
}

# ── stage 14: clean-up ────────────────────────────────────────────────────

s_cleanup() {
  say "Left for you to do:"
  step "Merge feat/eso-cluster-wide so the hermes-ops and hermes-build stores pick up the bootstrap Secrets."
  step "Revoke Miso's old access token in Bitwarden, after the delete-old-copies stage."
  step "Delete the hermes-provisioner machine account, or at least its access token."
  step "Append the Miso public key to technitium_ssh_public_keys in tf/technitium.tf."
  step "Make the hermes-mac token (Bitwarden → hermes-mac account) and keep it on the Mac only."
  note "Wizard state: $STATE_DIR (IDs and paths only, no secrets)."
}

# ── run ───────────────────────────────────────────────────────────────────

load_ids
banner "Hermes split: owner setup"

run "Bitwarden: projects and machine accounts" projects s_projects
run "Bitwarden: copy existing secrets" copy s_copy
run "Gateway tokens and ESO bootstrap Secrets" tokens s_tokens
run "ESO: cluster store tokens (optional)" cluster_stores s_cluster_stores
run "GitHub App for the agents" github_app s_github_app
run "GitHub: branch ruleset" ruleset s_ruleset
run "Telegram: Build bot" telegram s_telegram
run "Miso SSH key" ssh s_ssh
run "TrueNAS API key" truenas s_truenas
run "Proxmox: miso@pve token" proxmox s_proxmox
run "Technitium API token" technitium s_technitium
run "Talos: os:admin config" talos s_talos
run "Bitwarden: delete old copies" delete_old s_delete_old
run "Clean-up" cleanup s_cleanup

finish
