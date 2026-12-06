# CabinetPass source code escrow

[![Verify deposit build](https://github.com/CodeBreaker444/cabinetpass-escrow/actions/workflows/verify-build.yml/badge.svg)](https://github.com/CodeBreaker444/cabinetpass-escrow/actions/workflows/verify-build.yml)
[![Latest verification build](https://img.shields.io/github/v/release/CodeBreaker444/cabinetpass-escrow?label=verification%20build&sort=date)](https://github.com/CodeBreaker444/cabinetpass-escrow/releases/latest)
[![Released under](https://img.shields.io/badge/on%20release-GPL--3.0-blue)](GPL-3.0.txt)
[![Open-Source Promise](https://img.shields.io/badge/CabinetPass-Open--Source%20Promise-34557A)](https://www.cabinetpass.com/promise/)

This repository holds the complete source code of [CabinetPass](https://www.cabinetpass.com), the apps for iPhone, iPad, Mac and Android and the browser extension, **encrypted**.

It is the proof behind the [CabinetPass Open-Source Promise](https://www.cabinetpass.com/promise/): if CabinetPass development ever ends, this code is decrypted and published under the GNU GPL v3, and Pro is unlocked for everyone. Until then, nobody can read it, and nobody needs to take the promise on trust.

## How it works

- **The source is public, but locked.** Each deposit is a snapshot of the whole source, encrypted with [age](https://age-encryption.org) and signed. A new one is added at least every six months and after each major release. Old deposits are never changed or removed.
- **The key is not ours to hide.** It is printed on paper and sealed in a tamper-evident envelope held by an independent escrow agent. Before sealing, the agent checks that the key opens the deposit.
- **Every deposit is built in public.** GitHub Actions decrypts each new deposit with a separate build key and builds the Android app from it. The result is published under [Releases](https://github.com/CodeBreaker444/cabinetpass-escrow/releases) with a signed build attestation, so anyone can see the deposit is the real, working app.
- **Nobody can stop a release, including us.** If 12 months pass with no app update, no website update and no word from us, or if we announce the end, the agent opens the envelope and publishes the code within 30 days. It never needs our help.

The full conditions are in Section 11 of the [Terms of Service](https://www.cabinetpass.com/terms.html#source-release). A copy of the escrow agreement, with personal details removed, will be published soon.

## Why encrypted, and not open source today?

Pro purchases pay for CabinetPass. Publishing the source today would let anyone ship a copy with Pro stripped out, which a small team can't outrun. Encrypting it in public keeps the app sustainable while making the promise something you can check, not something you have to believe.

What you need to check us and to leave is already open: the [vault file format](https://github.com/codebreaker444/cabinetpass-decryptor/blob/main/decrypt/FORMAT.md), the [Vault Viewer](https://www.cabinetpass.com/decrypt/) and a [$10,000 bounty](https://www.cabinetpass.com/bounty/) on the encryption.

## Check it yourself

**Try the verification build.** Each release has one APK per CPU type, named like `CabinetPass-Verify-1.2.7-build13-arm64-v8a.apk`. Pick **arm64-v8a** for almost any phone in use today, **armeabi-v7a** for older 32-bit phones and **x86_64** for emulators and Chromebooks. It installs as a separate app, "CabinetPass Verify", next to CabinetPass, and Pro purchases don't work in it. It's for checking, not everyday use: get CabinetPass from the [App Store](https://apps.apple.com/us/app/cabinetpass/id6819596506) or [Google Play](https://play.google.com/store/apps/details?id=com.cabinetpass.app).

**Confirm the APK came from this repository's public build:**

```bash
gh attestation verify CabinetPass-Verify-1.2.7-build13-arm64-v8a.apk --repo CodeBreaker444/cabinetpass-escrow
```

**Confirm a deposit is signed and intact** (needs `git`, `ssh-keygen` and age 1.3 or later; no key needed):

```bash
./cpescrow.sh verify deposits/$(cat deposits/LATEST)
```

The [build workflow](.github/workflows/verify-build.yml) is public, so you can read exactly what it does. The decrypted source never leaves the build machine: it prints no file list and no build log, and publishes nothing but the APKs. The iPhone, iPad and Mac apps are built from the same Flutter code.

## What's in this repository

```
deposits/
  LATEST                          name of the newest deposit
  20261206-a1b2c3d4e5f6/          <date>-<source commit>
    MANIFEST                      what the deposit contains, with SHA-256 hashes
    MANIFEST.sig                  CabinetPass's signature of MANIFEST
    source.bundle.age.part-aa …   the encrypted source, in 45 MB parts
recipient.txt                     public encryption keys (they can lock, not unlock)
allowed_signers                   public key that signs deposits
GPL-3.0.txt                       the licence the code is released under
cpescrow.sh                       the script that makes, checks and decrypts deposits
docs/RELEASE.md                   how the escrow agent decrypts and publishes the code
docs/DEPOSITING.md                how the CabinetPass team adds a deposit
```

Each deposit is a single encrypted archive, so even the file names and folder layout stay private until release.
