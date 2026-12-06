# Making a deposit

For the CabinetPass team. Run these from the main CabinetPass repository.

## One-time setup

```bash
tools/escrow/cpescrow.sh init ../cabinetpass-escrow
tools/escrow/cpescrow.sh keygen ../cabinetpass-escrow ~/Secure/cabinetpass-escrow.key   # keep this file outside every repo
tools/escrow/cpescrow.sh signer ../cabinetpass-escrow                                    # trusts ~/.ssh/id_ed25519.pub or id_rsa.pub
tools/escrow/cpescrow.sh keygen --ci ../cabinetpass-escrow ~/Secure/cabinetpass-ci.key    # CI build key, for the verification build
```

Paste the line starting with `AGE-SECRET-KEY-` from `~/Secure/cabinetpass-ci.key` into the repository's **Settings → Secrets and variables → Actions → New repository secret**, named `CP_ESCROW_CI_KEY`, then delete the file. Never store the escrow key there.

## Each deposit

At least every 6 months, and after each major release:

```bash
tools/escrow/cpescrow.sh deposit . ../cabinetpass-escrow
tools/escrow/cpescrow.sh verify ../cabinetpass-escrow/deposits/$(cat ../cabinetpass-escrow/deposits/LATEST) --repo . --identity ~/Secure/cabinetpass-escrow.key
cd ../cabinetpass-escrow && git add -A && git commit -m "Deposit $(cat deposits/LATEST)" && git push
```

The deposit is a snapshot of the committed `HEAD`; uncommitted changes are not included. The script refuses to deposit signing keys, keystores, `.env` files and similar Excluded Material.

Pushing a deposit starts the [verification build](../.github/workflows/verify-build.yml). Other commits do not.

To prove a deposit is an exact copy of a main-repo commit, `verify --repo` rebuilds the snapshot from that commit and compares the tree and commit hashes; `--identity` also decrypts it in a temporary folder and compares it.
