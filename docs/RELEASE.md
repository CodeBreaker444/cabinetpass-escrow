# Releasing the source

This guide is for the escrow agent, or the technical helper it appoints, when a Release Condition in the escrow agreement has been met.

1. Install `git` and [age](https://age-encryption.org) 1.3 or later. On a Mac: `brew install git age`. On Windows, use WSL or Git Bash.
2. Download this repository: green **Code** button → **Download ZIP**, then unzip it. Or run `git clone <this repository's URL>`.
3. Open the Sealed Key Envelope. Type the key line, which starts with `AGE-SECRET-KEY-`, into a plain text file named `key.txt`. Save it **outside** the repository folder.
4. In a terminal, inside the repository folder, run:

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

For the full procedure (notices, waiting period, publication), follow Clause 6 and Schedule B of the escrow agreement.
