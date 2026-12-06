# CabinetPass source code escrow

[![Verify deposit build](https://github.com/CodeBreaker444/cabinetpass-escrow/actions/workflows/verify-build.yml/badge.svg)](https://github.com/CodeBreaker444/cabinetpass-escrow/actions/workflows/verify-build.yml)
[![Latest verification build](https://img.shields.io/github/v/release/CodeBreaker444/cabinetpass-escrow?label=verification%20build&sort=date)](https://github.com/CodeBreaker444/cabinetpass-escrow/releases/latest)
[![Released under](https://img.shields.io/badge/on%20release-GPL--3.0-blue)](GPL-3.0.txt)
[![Open-Source Promise](https://img.shields.io/badge/CabinetPass-Open--Source%20Promise-34557A)](https://www.cabinetpass.com/promise/)

This repository holds **encrypted** copies of the complete CabinetPass source code: the apps for iPhone, iPad, Mac and Android and the browser extension.

It exists for the [CabinetPass Open-Source Promise](https://www.cabinetpass.com/promise/): if CabinetPass development ever ends, the source is published under the GNU GPL v3. Until then, nobody can read these files. The decryption key is printed on paper and kept in a sealed envelope by an independent escrow agent, who opens it only to carry out a release. See Section 11 of the [Terms of Service](https://www.cabinetpass.com/terms.html#source-release).

## What is here

```
cabinetpass-escrow/
├── README.md                          this file
├── cpescrow.sh                        makes, checks and decrypts deposits
├── recipient.txt                      public encryption keys: escrow key + CI build key (encrypt only)
├── allowed_signers                    public SSH key that signs deposits
├── escrow.conf                        folders left out of every deposit (not software)
├── GPL-3.0.txt                        GNU GPL v3, added to each deposit as LICENSE
├── .gitattributes                     marks encrypted parts as binary
├── .github/workflows/verify-build.yml public verification build (see below)
└── deposits/
    ├── LATEST                         name of the newest deposit
    └── 20261206-a1b2c3d4e5f6/         <UTC date>-<first 12 characters of the source commit>
        ├── MANIFEST                   what the deposit contains, with SHA-256 hashes
        ├── MANIFEST.sig               signature of MANIFEST by the CabinetPass developer
        ├── source.bundle.age.part-aa  the encrypted source, split into parts of 45 MB
        ├── source.bundle.age.part-ab
        └── source.bundle.age.part-ac
```

Old deposits stay in place; nothing is ever rewritten or deleted.

Each deposit is one encrypted archive: a git bundle of a single snapshot of the source, with the GNU GPL v3 added as `LICENSE` so the code is ready to publish. It is one archive rather than a file per source file, so the file names, sizes and folder layout stay private too.

## Check a deposit (no key needed)

You need `git`, `ssh-keygen` (part of OpenSSH) and [age](https://age-encryption.org) 1.3 or later.

```bash
./cpescrow.sh verify deposits/$(cat deposits/LATEST)
```

This confirms that:

- `MANIFEST` was signed by the key in `allowed_signers` and has not been changed since; and
- every encrypted part matches the SHA-256 hash in `MANIFEST`, so nothing was swapped or damaged.

**For the CabinetPass team:** add `--repo <path to the main repo>` to prove the deposit is an exact copy of a main-repo commit. The script rebuilds the snapshot from that commit and compares the tree and commit hashes. Add `--identity <key file>` to also decrypt the deposit in a temporary folder and compare it.

## Proof that a deposit is real: the verification build

Anyone can check the signature, but that alone does not show what is inside. So every new deposit is also built in public:

1. Each deposit is encrypted to two keys: the **escrow key** (in the sealed envelope) and a separate **CI build key**, stored only as the GitHub Actions secret `CP_ESCROW_CI_KEY` of this repository.
2. When a deposit is pushed, the [Verify deposit build](.github/workflows/verify-build.yml) workflow checks it, decrypts it with the CI build key, and builds the Android app as a separate app, **CabinetPass Verify** (`com.cabinetpass.app.verify`, debug-signed, Pro purchases do not work).
3. The APKs are published under **Releases**, one release per deposit, with the deposit's hashes, a `SHA256SUMS` file and a signed build attestation.

Release tags follow `v<app version>-build<build number>-<deposit>`, for example `v1.2.7-build13-20261206-a1b2c3d4e5f6`. Each release has one APK per CPU type:

| File | For |
|---|---|
| `CabinetPass-Verify-1.2.7-build13-arm64-v8a.apk` | almost every phone in use today |
| `CabinetPass-Verify-1.2.7-build13-armeabi-v7a.apk` | older 32-bit phones |
| `CabinetPass-Verify-1.2.7-build13-x86_64.apk` | emulators and Chromebooks |

Check that an APK came from this workflow and this repository:

```bash
gh attestation verify CabinetPass-Verify-1.2.7-build13-arm64-v8a.apk --repo CodeBreaker444/cabinetpass-escrow
```

The decrypted source never leaves the build machine: the workflow prints no file list and no build log, and uploads nothing but the APKs. They are built like the Play Store app: release mode, obfuscated, with debug symbols removed and deleted. The workflow file is public, so you can read exactly what it does. The iPhone, iPad and Mac apps are built from the same Flutter code.

The CI build key plays no part in a release, and the escrow agent never needs it. If it ever leaks, a new one is made and a fresh deposit published.

## Release: decrypt the source

This is for the escrow agent, or the technical helper it appoints, when a Release Condition in the escrow agreement has been met.

1. Install `git` and [age](https://age-encryption.org) 1.3 or later. On a Mac: `brew install git age`. On Windows, use WSL or Git Bash.
2. Download this repository: green **Code** button → **Download ZIP**, then unzip it. Or run `git clone <this repository's URL>`.
3. Open the Sealed Key Envelope. Type the key line, which starts with `AGE-SECRET-KEY-`, into a plain text file named `key.txt`. Save it **outside** this folder.
4. In a terminal, inside this folder, run:

   ```bash
   ./cpescrow.sh decrypt deposits/$(cat deposits/LATEST) /path/to/key.txt ../cabinetpass-source
   ```

   The script checks the signature and hashes, decrypts the archive, and restores the source into `../cabinetpass-source` as a git repository. It confirms that the result matches `MANIFEST` exactly.
5. Continue with Schedule B of the escrow agreement: check the `LICENSE` file, then publish `../cabinetpass-source` as a new public repository.

If the script cannot run, the same steps can be done by hand:

```bash
cat deposits/<name>/source.bundle.age.part-* | age -d -i key.txt -o source.bundle
git init cabinetpass-source && cd cabinetpass-source
git fetch ../source.bundle refs/cp-escrow/snapshot
git checkout -b main FETCH_HEAD
```

## For the CabinetPass team: making a deposit

Do this once:

```bash
tools/escrow/cpescrow.sh init ../cabinetpass-escrow
tools/escrow/cpescrow.sh keygen ../cabinetpass-escrow ~/Secure/cabinetpass-escrow.key   # keep this file outside every repo
tools/escrow/cpescrow.sh signer ../cabinetpass-escrow                                    # trusts ~/.ssh/id_ed25519.pub or id_rsa.pub
tools/escrow/cpescrow.sh keygen --ci ../cabinetpass-escrow ~/Secure/cabinetpass-ci.key    # CI build key, for the verification build
```

Paste the line starting with `AGE-SECRET-KEY-` from `~/Secure/cabinetpass-ci.key` into the repository's **Settings → Secrets and variables → Actions → New repository secret**, named `CP_ESCROW_CI_KEY`, then delete the file. Never store the escrow key there.

Then for each deposit (at least every 6 months, and after each major release):

```bash
tools/escrow/cpescrow.sh deposit . ../cabinetpass-escrow
tools/escrow/cpescrow.sh verify ../cabinetpass-escrow/deposits/$(cat ../cabinetpass-escrow/deposits/LATEST) --repo . --identity ~/Secure/cabinetpass-escrow.key
cd ../cabinetpass-escrow && git add -A && git commit -m "Deposit $(cat deposits/LATEST)" && git push
```

The deposit is a snapshot of the committed `HEAD`; uncommitted changes are not included. The script refuses to deposit signing keys, keystores, `.env` files and similar Excluded Material.
