#!/usr/bin/env bash
# cpescrow.sh — encrypted, signed, verifiable source-code deposits for the
# CabinetPass Open-Source Promise (see the escrow agreement, clauses 3 and 6).
#
# A deposit is ONE encrypted archive (a git bundle of a single snapshot commit),
# split into parts small enough for GitHub, plus a signed plain-text MANIFEST.
#
#   deposits/<YYYYMMDD>-<commit12>/
#     source.bundle.age.part-aa …   encrypted with age to recipient.txt
#     MANIFEST                      what is inside, with SHA-256 hashes
#     MANIFEST.sig                  SSH signature of MANIFEST
#
# Anyone can check, WITHOUT the key, that a deposit is signed and intact, and
# (with the main repo) that it describes an exact commit of the main repo.
# With the key, anyone can decrypt it and get the source back.
#
# Needs: bash, git, age (https://age-encryption.org), ssh-keygen, shasum or sha256sum.
set -euo pipefail

VERSION=1
NAMESPACE="cabinetpass-escrow"            # SSH signature namespace
PRINCIPAL="cabinetpass-escrow"            # identity in allowed_signers
PART_SIZE="${CP_ESCROW_PART_SIZE:-45m}"   # GitHub rejects files over 100 MB, warns over 50 MB
DEFAULT_EXCLUDES="marketing"              # not software; override in escrow.conf
FORBIDDEN_RE='(^|/)(key\.properties|\.env(\..*)?|.*\.(jks|keystore|p12|p8|pem|mobileprovision|provisionprofile))$|(^|/)GoogleService-Info\.plist$'

die()  { echo "error: $*" >&2; exit 1; }
info() { echo "• $*"; }
ok()   { echo "✔ $*"; }
warn() { echo "! $*" >&2; }

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
sha256_stdin() { if command -v sha256sum >/dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
bytes() { wc -c <"$1" | tr -d ' '; }
need() { command -v "$1" >/dev/null || die "'$1' is not installed${2:+ ($2)}"; }
field() { sed -n "s/^$2: //p" "$1" | head -1; }   # field MANIFEST key

usage() {
  cat <<'EOF'
Usage: cpescrow.sh <command> [args]

Set up (once)
  init   <escrow-dir>                      Create the escrow repo layout and copy this script in.
  keygen [--ci] <escrow-dir> <secret-key-file>
                                           Make an age key pair; its public key goes in escrow-dir/recipient.txt.
                                           Without --ci: the escrow key (printed for the Sealed Key Envelope).
                                           With --ci: an extra build key for the GitHub verification workflow
                                           (store it as the CP_ESCROW_CI_KEY secret, then delete the file).
                                           The secret key file must be OUTSIDE any git repo.
  signer <escrow-dir> [ssh-public-key]     Trust an SSH key for signing (default ~/.ssh/id_ed25519.pub
                                           or ~/.ssh/id_rsa.pub). Writes escrow-dir/allowed_signers.

Every deposit
  deposit <main-repo> <escrow-dir> [--ref REF] [--exclude PATH]... [--no-sign]
                                           Snapshot REF (default HEAD), encrypt, split, write MANIFEST, sign.
  sign    <deposit-dir>                    Sign (or re-sign) an existing deposit's MANIFEST.

Checking
  verify  <deposit-dir> [--repo MAIN-REPO] [--identity SECRET-KEY-FILE]
                                           Signature + hashes (no key needed). --repo: prove the deposit is
                                           an exact commit of the main repo. --identity: also decrypt in a
                                           temp folder and compare the decrypted source.
  decrypt <deposit-dir> <secret-key-file> <out-dir>
                                           Decrypt and restore the source as a git repo in out-dir.

Environment
  CP_ESCROW_SSH_KEY   private SSH key used to sign (default ~/.ssh/id_ed25519, then ~/.ssh/id_rsa)
  CP_ESCROW_PART_SIZE part size for split (default 45m)
EOF
}

# ---------------------------------------------------------------- helpers

# snapshot <repo> <commit> <excludes...>  ->  prints "<tree> <commit> <license>"
# If SNAP_LICENSE names a file and the source has no LICENSE at its root, that
# file is added as LICENSE; <license> is then its blob hash, otherwise "none".
# Deterministic: same source commit + excludes + licence text => same tree and
# commit hash, so anyone with the main repo can recompute what a deposit holds.
SNAP_LICENSE=""
snapshot() {
  local repo=$1 src=$2; shift 2
  local idx tree date commit lic=none added=""
  idx=$(mktemp "${TMPDIR:-/tmp}/cpescrow-index.XXXXXX")
  GIT_INDEX_FILE=$idx git -C "$repo" read-tree "$src"
  if [ $# -gt 0 ]; then
    GIT_INDEX_FILE=$idx git -C "$repo" rm -r -q --cached --ignore-unmatch -- "$@" >/dev/null
  fi
  if [ -n "$SNAP_LICENSE" ] && ! GIT_INDEX_FILE=$idx git -C "$repo" ls-files --cached --error-unmatch LICENSE >/dev/null 2>&1; then
    lic=$(git -C "$repo" hash-object -w "$SNAP_LICENSE")
    GIT_INDEX_FILE=$idx git -C "$repo" update-index --add --cacheinfo "100644,$lic,LICENSE"
    added="Added: LICENSE (GNU GPL v3, for release under the CabinetPass Open-Source Promise)\n"
  fi
  tree=$(GIT_INDEX_FILE=$idx git -C "$repo" write-tree)
  rm -f "$idx"
  date="@$(git -C "$repo" show -s --format=%ct "$src") +0000"
  commit=$(printf "CabinetPass escrow snapshot\n\nSource commit: %s\nExcluded: %s\n${added}" "$src" "${*:-none}" |
    GIT_AUTHOR_NAME="CabinetPass Escrow" GIT_AUTHOR_EMAIL="escrow@cabinetpass.com" GIT_AUTHOR_DATE="$date" \
    GIT_COMMITTER_NAME="CabinetPass Escrow" GIT_COMMITTER_EMAIL="escrow@cabinetpass.com" GIT_COMMITTER_DATE="$date" \
    git -C "$repo" commit-tree "$tree")
  echo "$tree $commit $lic"
}

default_ssh_key() {
  if [ -n "${CP_ESCROW_SSH_KEY:-}" ]; then echo "$CP_ESCROW_SSH_KEY"; return; fi
  for k in "$HOME/.ssh/id_ed25519" "$HOME/.ssh/id_rsa"; do [ -f "$k" ] && { echo "$k"; return; }; done
  echo ""
}

escrow_root_of() { (cd "$1/../.." && pwd); }   # deposits/<name> -> escrow repo root

check_signature() {   # <deposit-dir>; returns 0 ok, 1 bad, 2 not checkable
  local d=$1 root signers
  root=$(escrow_root_of "$d"); signers="$root/allowed_signers"
  [ -f "$d/MANIFEST.sig" ] || { warn "no MANIFEST.sig: deposit is not signed"; return 2; }
  [ -f "$signers" ] || { warn "no allowed_signers in $root: cannot check the signature"; return 2; }
  if ssh-keygen -Y verify -f "$signers" -I "$PRINCIPAL" -n "$NAMESPACE" -s "$d/MANIFEST.sig" <"$d/MANIFEST" >/dev/null 2>&1; then
    ok "signature valid (allowed_signers: $PRINCIPAL)"; return 0
  fi
  echo "✘ SIGNATURE INVALID: MANIFEST was changed or signed by an untrusted key" >&2; return 1
}

check_parts() {   # <deposit-dir>: every part hash + whole ciphertext hash
  local d=$1 bad=0 name want size got all
  while read -r _ name want size; do
    [ -f "$d/$name" ] || { echo "✘ missing part $name" >&2; bad=1; continue; }
    got=$(sha256 "$d/$name")
    [ "$got" = "$want" ] || { echo "✘ part $name hash mismatch" >&2; bad=1; }
    [ "$(bytes "$d/$name")" = "$size" ] || { echo "✘ part $name size mismatch" >&2; bad=1; }
  done < <(grep '^part: ' "$d/MANIFEST" | sed 's/^part: /part /')
  [ $bad -eq 0 ] || return 1
  all=$(cat_parts "$d" | sha256_stdin)
  [ "$all" = "$(field "$d/MANIFEST" cipher_sha256)" ] || { echo "✘ ciphertext hash mismatch" >&2; return 1; }
  ok "all $(grep -c '^part: ' "$d/MANIFEST") encrypted part(s) match MANIFEST hashes"
}

cat_parts() { grep '^part: ' "$1/MANIFEST" | awk '{print $2}' | while read -r p; do cat "$1/$p"; done; }

# ---------------------------------------------------------------- commands

cmd_init() {
  [ $# -eq 1 ] || die "usage: init <escrow-dir>"
  local dir=$1 here
  here=$(cd "$(dirname "$0")" && pwd)
  mkdir -p "$dir/deposits"
  cp "$here/cpescrow.sh" "$dir/cpescrow.sh"; chmod +x "$dir/cpescrow.sh"
  [ -f "$here/ESCROW-README.md" ] && [ ! -f "$dir/README.md" ] && cp "$here/ESCROW-README.md" "$dir/README.md"
  mkdir -p "$dir/docs"
  [ -f "$here/ESCROW-RELEASE.md" ] && [ ! -f "$dir/docs/RELEASE.md" ] && cp "$here/ESCROW-RELEASE.md" "$dir/docs/RELEASE.md"
  [ -f "$here/ESCROW-DEPOSITING.md" ] && [ ! -f "$dir/docs/DEPOSITING.md" ] && cp "$here/ESCROW-DEPOSITING.md" "$dir/docs/DEPOSITING.md"
  [ -f "$here/GPL-3.0.txt" ] && [ ! -f "$dir/GPL-3.0.txt" ] && cp "$here/GPL-3.0.txt" "$dir/GPL-3.0.txt"
  if [ -f "$here/verify-build.yml" ] && [ ! -f "$dir/.github/workflows/verify-build.yml" ]; then
    mkdir -p "$dir/.github/workflows"; cp "$here/verify-build.yml" "$dir/.github/workflows/verify-build.yml"
  fi
  [ -f "$dir/escrow.conf" ] || printf '# Paths left out of every deposit (space-separated, relative to the main repo root).\nEXCLUDES="%s"\n# Added to each deposit as LICENSE when the source has none (relative to this repo).\nADD_LICENSE="GPL-3.0.txt"\n' "$DEFAULT_EXCLUDES" >"$dir/escrow.conf"
  [ -f "$dir/.gitattributes" ] || printf '*.age* binary\n' >"$dir/.gitattributes"
  [ -d "$dir/.git" ] || git -C "$dir" init -q -b main
  ok "escrow repo ready at $dir"
  echo "  next: $0 keygen $dir <secret-key-file outside any repo>"
  echo "        $0 signer $dir"
}

cmd_keygen() {
  local ci=0; [ "${1:-}" = --ci ] && { ci=1; shift; }
  [ $# -eq 2 ] || die "usage: keygen [--ci] <escrow-dir> <secret-key-file>"
  need age-keygen "install age"
  local dir=$1 key=$2 keydir label
  [ -e "$key" ] && die "$key already exists; refusing to overwrite a key"
  if [ $ci -eq 1 ]; then
    label="ci-build-key"
    grep -q "^# escrow-key" "$dir/recipient.txt" 2>/dev/null || die "make the escrow key first (keygen without --ci)"
    grep -q "^# ci-build-key" "$dir/recipient.txt" && die "recipient.txt already has a CI build key; remove its two lines first to replace it"
  else
    label="escrow-key"
    [ -f "$dir/recipient.txt" ] && die "$dir/recipient.txt already exists; delete it first if you really mean to replace the key"
  fi
  keydir=$(cd "$(dirname "$key")" && pwd)
  if git -C "$keydir" rev-parse --show-toplevel >/dev/null 2>&1; then
    die "$key is inside a git repository ($(git -C "$keydir" rev-parse --show-toplevel)); keep the secret key outside every repo"
  fi
  (umask 077; age-keygen -o "$key" 2>/dev/null)
  { echo "# $label (created $(date -u +%Y-%m-%d))"; age-keygen -y "$key"; } >>"$dir/recipient.txt"
  ok "secret key written to $key (mode 600)"
  ok "public key added to $dir/recipient.txt as $label"
  echo
  if [ $ci -eq 1 ]; then
    echo "  Add it to GitHub: repo Settings > Secrets and variables > Actions > New secret,"
    echo "  name CP_ESCROW_CI_KEY, value = the line starting with AGE-SECRET-KEY- in: cat '$key'"
    echo "  Then delete the file. New deposits are encrypted to both keys; if this key leaks, replace it."
  else
    echo "  Print the secret key for the Sealed Key Envelope with:  cat '$key'"
    echo "  It is the line that starts with AGE-SECRET-KEY-. Anyone holding it can decrypt every deposit."
  fi
}

cmd_signer() {
  [ $# -ge 1 ] || die "usage: signer <escrow-dir> [ssh-public-key]"
  local dir=$1 pub=${2:-}
  if [ -z "$pub" ]; then
    for k in "$HOME/.ssh/id_ed25519.pub" "$HOME/.ssh/id_rsa.pub"; do [ -f "$k" ] && { pub=$k; break; }; done
  fi
  [ -n "$pub" ] && [ -f "$pub" ] || die "no SSH public key found; pass one"
  local line
  line="$PRINCIPAL namespaces=\"$NAMESPACE\" $(awk '{print $1" "$2}' "$pub")"
  touch "$dir/allowed_signers"
  grep -qF "$(awk '{print $2}' "$pub")" "$dir/allowed_signers" && { info "already trusted: $pub"; return; }
  echo "$line" >>"$dir/allowed_signers"
  ok "trusted $pub for signing deposits ($dir/allowed_signers)"
}

cmd_deposit() {
  [ $# -ge 2 ] || die "usage: deposit <main-repo> <escrow-dir> [--ref REF] [--exclude PATH]... [--no-sign]"
  need age "install age"; need git
  local repo=$1 dir=$2; shift 2
  local ref=HEAD sign=1 excludes=() cli_excludes=0
  while [ $# -gt 0 ]; do
    case $1 in
      --ref) ref=$2; shift 2 ;;
      --exclude) excludes+=("$2"); cli_excludes=1; shift 2 ;;
      --no-sign) sign=0; shift ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ -f "$dir/recipient.txt" ] || die "$dir/recipient.txt missing; run keygen first"
  local keys; keys=$(grep -v '^#' "$dir/recipient.txt" | grep -c . || true)
  local EXCLUDES="$DEFAULT_EXCLUDES" ADD_LICENSE="GPL-3.0.txt"
  # shellcheck disable=SC1091
  [ -f "$dir/escrow.conf" ] && . "$dir/escrow.conf"
  [ $cli_excludes -eq 0 ] && read -r -a excludes <<<"${EXCLUDES:-}"
  SNAP_LICENSE=""
  if [ -n "${ADD_LICENSE:-}" ]; then
    [ -f "$dir/$ADD_LICENSE" ] || die "$dir/$ADD_LICENSE not found (ADD_LICENSE in escrow.conf); set ADD_LICENSE=\"\" to turn this off"
    SNAP_LICENSE="$dir/$ADD_LICENSE"
  fi

  local src short name out tmp tree commit
  src=$(git -C "$repo" rev-parse --verify "$ref^{commit}") || die "no commit $ref in $repo"
  short=${src:0:12}
  name="$(date -u +%Y%m%d)-$short"
  out="$dir/deposits/$name"
  [ -e "$out" ] && die "$out already exists (this commit was deposited today)"
  if [ -n "$(git -C "$repo" status --porcelain --untracked-files=no)" ]; then
    warn "main repo has uncommitted changes; they are NOT in the deposit (only commit $short is)"
  fi

  info "snapshot of $short (excluding: ${excludes[*]+${excludes[*]}})"
  local lic
  read -r tree commit lic < <(snapshot "$repo" "$src" ${excludes[@]+"${excludes[@]}"})
  [ "$lic" != none ] && info "added LICENSE from $ADD_LICENSE (blob ${lic:0:12})"

  local forbidden
  forbidden=$(git -C "$repo" ls-tree -r --name-only "$tree" | grep -E "$FORBIDDEN_RE" || true)
  [ -z "$forbidden" ] || die "snapshot contains files that must never be deposited (Excluded Material):
$forbidden
Add them to EXCLUDES in $dir/escrow.conf, or remove them from the repo."
  git -C "$repo" cat-file -e "$tree:LICENSE" 2>/dev/null || warn "no LICENSE file in the deposit (the agreement expects a GPL-3.0 LICENSE in each deposit)"

  tmp=$(mktemp -d "${TMPDIR:-/tmp}/cpescrow.XXXXXX")
  CP_TMP=$tmp CP_REPO=$repo
  trap 'rm -rf "$CP_TMP"; git -C "$CP_REPO" update-ref -d refs/cp-escrow/snapshot 2>/dev/null || true' EXIT
  git -C "$repo" update-ref refs/cp-escrow/snapshot "$commit"
  git -C "$repo" bundle create -q "$tmp/source.bundle" refs/cp-escrow/snapshot
  git -C "$repo" update-ref -d refs/cp-escrow/snapshot

  info "encrypting $(( $(bytes "$tmp/source.bundle") / 1048576 )) MB bundle to $keys key(s): $(grep '^#' "$dir/recipient.txt" | sed 's/^# \([^ ]*\).*/\1/' | paste -sd, -)"
  age -R "$dir/recipient.txt" -o "$tmp/source.bundle.age" "$tmp/source.bundle"
  mkdir -p "$out"
  split -b "$PART_SIZE" "$tmp/source.bundle.age" "$out/source.bundle.age.part-"

  {
    echo "format: cabinetpass-escrow/$VERSION"
    echo "created_utc: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "source_commit: $src"
    echo "source_ref: $(git -C "$repo" rev-parse --abbrev-ref "$ref" 2>/dev/null || echo "$ref")"
    echo "source_commit_date: $(git -C "$repo" show -s --format=%cI "$src")"
    echo "source_subject: $(git -C "$repo" show -s --format=%s "$src")"
    echo "excludes: ${excludes[*]+${excludes[*]}}"
    echo "license_added: $lic${SNAP_LICENSE:+ ($ADD_LICENSE)}"
    echo "snapshot_tree: $tree"
    echo "snapshot_commit: $commit"
    echo "snapshot_files: $(git -C "$repo" ls-tree -r --name-only "$tree" | wc -l | tr -d ' ')"
    echo "bundle_sha256: $(sha256 "$tmp/source.bundle")"
    echo "bundle_bytes: $(bytes "$tmp/source.bundle")"
    case $(grep -v '^#' "$dir/recipient.txt" | head -1) in
      age1pq1*) echo "encryption: age, post-quantum hybrid ML-KEM-768 + X25519 (needs age 1.3 or later)" ;;
      *) echo "encryption: age, X25519" ;;
    esac
    grep '^#' "$dir/recipient.txt" | sed 's/^# \([^ ]*\).*/\1/' | paste - <(grep -v '^#' "$dir/recipient.txt") |
      while read -r lbl rcp; do echo "recipient: $lbl $rcp"; done
    echo "cipher_sha256: $(sha256 "$tmp/source.bundle.age")"
    echo "cipher_bytes: $(bytes "$tmp/source.bundle.age")"
    for p in "$out"/source.bundle.age.part-*; do
      echo "part: $(basename "$p") $(sha256 "$p") $(bytes "$p")"
    done
  } >"$out/MANIFEST"

  echo "$name" >"$dir/deposits/LATEST"
  ok "deposit written: $out ($(grep -c '^part: ' "$out/MANIFEST") part(s))"
  if [ $sign -eq 1 ]; then cmd_sign "$out"; else warn "not signed; run: $0 sign $out"; fi
  echo
  echo "  Schedule A: file $name, SHA-256 $(field "$out/MANIFEST" cipher_sha256)"
  echo "  Next: commit and push $dir, then run verify."
}

cmd_sign() {
  [ $# -eq 1 ] || die "usage: sign <deposit-dir>"
  local d=$1 key
  [ -f "$d/MANIFEST" ] || die "$d/MANIFEST not found"
  key=$(default_ssh_key)
  [ -n "$key" ] || die "no SSH private key found; set CP_ESCROW_SSH_KEY"
  rm -f "$d/MANIFEST.sig"
  ssh-keygen -Y sign -q -f "$key" -n "$NAMESPACE" "$d/MANIFEST"
  ok "signed MANIFEST with $key"
  check_signature "$d" || true
}

cmd_verify() {
  [ $# -ge 1 ] || die "usage: verify <deposit-dir> [--repo MAIN-REPO] [--identity SECRET-KEY-FILE]"
  local d=${1%/} repo="" ident="" fail=0; shift
  while [ $# -gt 0 ]; do
    case $1 in
      --repo) repo=$2; shift 2 ;;
      --identity) ident=$2; shift 2 ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ -f "$d/MANIFEST" ] || die "$d/MANIFEST not found"
  echo "Deposit $(basename "$d")  (source $(field "$d/MANIFEST" source_commit))"

  local s=0; check_signature "$d" || s=$?; [ $s -eq 1 ] && fail=1
  check_parts "$d" || fail=1

  if [ -n "$repo" ]; then
    local src want_tree want_commit tree commit head
    src=$(field "$d/MANIFEST" source_commit)
    want_tree=$(field "$d/MANIFEST" snapshot_tree); want_commit=$(field "$d/MANIFEST" snapshot_commit)
    if ! git -C "$repo" cat-file -e "$src^{commit}" 2>/dev/null; then
      echo "✘ source commit $src is not in $repo" >&2; fail=1
    else
      local want_lic lic_name lic
      want_lic=$(field "$d/MANIFEST" license_added | awk '{print $1}')
      lic_name=$(field "$d/MANIFEST" license_added | sed -n 's/.*(\(.*\))$/\1/p')
      SNAP_LICENSE=""
      if [ -n "$want_lic" ] && [ "$want_lic" != none ]; then
        SNAP_LICENSE="$(escrow_root_of "$d")/$lic_name"
        [ -f "$SNAP_LICENSE" ] || die "$SNAP_LICENSE is needed to rebuild the snapshot but is missing"
        [ "$(git -C "$repo" hash-object "$SNAP_LICENSE")" = "$want_lic" ] || { echo "✘ $lic_name differs from the LICENSE recorded in MANIFEST" >&2; fail=1; }
      fi
      # shellcheck disable=SC2046
      read -r tree commit lic < <(snapshot "$repo" "$src" $(field "$d/MANIFEST" excludes))
      if [ "$tree" = "$want_tree" ] && [ "$commit" = "$want_commit" ]; then
        ok "MANIFEST matches main repo commit ${src:0:12} exactly (tree $tree)"
      else
        echo "✘ MANIFEST does not match main repo commit ${src:0:12} (tree $tree, expected $want_tree)" >&2; fail=1
      fi
      head=$(git -C "$repo" rev-parse HEAD)
      if [ "$head" = "$src" ]; then ok "this is the main repo's current HEAD"
      else info "main repo HEAD is now ${head:0:12}; this deposit is $(git -C "$repo" rev-list --count "$src..$head" 2>/dev/null || echo '?') commit(s) behind"; fi
    fi
  fi

  if [ -n "$ident" ]; then
    local t; t=$(mktemp -d "${TMPDIR:-/tmp}/cpescrow-verify.XXXXXX")
    if (cmd_decrypt "$d" "$ident" "$t/source" >/dev/null); then ok "decrypted with the key and matched snapshot $(field "$d/MANIFEST" snapshot_commit | cut -c1-12)"
    else echo "✘ decryption check failed" >&2; fail=1; fi
    rm -rf "$t"
  fi

  if [ $fail -eq 0 ]; then ok "VERIFIED"; else echo "✘ VERIFICATION FAILED" >&2; return 1; fi
}

cmd_decrypt() {
  [ $# -eq 3 ] || die "usage: decrypt <deposit-dir> <secret-key-file> <out-dir>"
  need age "install age"; need git
  local d=${1%/} key=$2 out=$3 tmp bundle head tree
  [ -f "$d/MANIFEST" ] || die "$d/MANIFEST not found"
  [ -e "$out" ] && die "$out already exists"
  check_signature "$d" || [ $? -eq 2 ] || die "refusing to decrypt: signature invalid"
  check_parts "$d" || die "refusing to decrypt: encrypted parts are damaged or changed"

  tmp=$(mktemp -d "${TMPDIR:-/tmp}/cpescrow.XXXXXX"); bundle="$tmp/source.bundle"
  cat_parts "$d" | age -d -i "$key" -o "$bundle" || { rm -rf "$tmp"; die "decryption failed (wrong key?)"; }
  [ "$(sha256 "$bundle")" = "$(field "$d/MANIFEST" bundle_sha256)" ] || { rm -rf "$tmp"; die "decrypted bundle hash does not match MANIFEST"; }
  ok "decrypted; bundle hash matches MANIFEST"

  git bundle verify -q "$bundle" >/dev/null 2>&1 || { rm -rf "$tmp"; die "git bundle is not valid"; }
  git init -q -b main "$out"
  git -C "$out" fetch -q "$bundle" refs/cp-escrow/snapshot
  git -C "$out" update-ref refs/heads/main FETCH_HEAD
  git -C "$out" reset -q --hard main
  rm -rf "$tmp"

  head=$(git -C "$out" rev-parse HEAD); tree=$(git -C "$out" rev-parse "HEAD^{tree}")
  [ "$head" = "$(field "$d/MANIFEST" snapshot_commit)" ] && [ "$tree" = "$(field "$d/MANIFEST" snapshot_tree)" ] ||
    die "restored source does not match MANIFEST snapshot"
  ok "source restored to $out ($(git -C "$out" ls-files | wc -l | tr -d ' ') files, commit ${head:0:12})"
}

# ---------------------------------------------------------------- main
cmd=${1:-help}; [ $# -gt 0 ] && shift
case $cmd in
  init) cmd_init "$@" ;;
  keygen) cmd_keygen "$@" ;;
  signer) cmd_signer "$@" ;;
  deposit) cmd_deposit "$@" ;;
  sign) cmd_sign "$@" ;;
  verify) cmd_verify "$@" ;;
  decrypt) cmd_decrypt "$@" ;;
  help|-h|--help) usage ;;
  *) usage; exit 2 ;;
esac
