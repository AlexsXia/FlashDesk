# FlashDesk in-app updates

`src/flashdesk_update.rs` implements the update flow for the FlashDesk custom
client. It is independent of the RustDesk updater in `src/updater.rs`, which is
inert in a custom client because it only trusts RustDesk's own package id and
signing key.

## Flow

1. The app fetches a per-target manifest, `update-<target>.json`, from the
   configured update source.
2. If the manifest version is newer than `RELEASE_VERSION`, the UI offers
   **Download new version**.
3. The archive is streamed to the temp directory while its SHA-256 digest is
   computed. The download must match the manifest's `size`, and the manifest's
   Ed25519 signature must verify over the digest with the public key compiled
   into the app.
4. **Install and restart** stages the update and reports `installed`:
   - On macOS the zip is unpacked with `ditto`, the extracted bundle is checked
     with `codesign --verify --deep --strict`, and its `CFBundleIdentifier` must
     match the running app.
   - On Windows the archive is placed in a temp helper directory. An MSI
     install (detected through the installer registry) uses the manifest's
     MSI; any other install uses the manifest's setup exe, which runs the MSI
     it embeds.
5. The UI quits the app. A detached helper waits for the process to exit, then
   installs and reopens the app:
   - macOS moves the old bundle aside, moves the new one into place, and opens
     it with `open -n` after a short delay.
   - Windows runs the setup exe silently (`/S`), or the MSI through
     `msiexec`, and then starts the installed app rather than the copy the
     updater ran from. Both paths ask for administrator permission.

Linux can check and download but not install in-app; `install_capable` and
`install_impl` are the extension points.

## Manifest

```json
{
  "version": "1.0.1",
  "notes": "What changed",
  "date": "2026-12-04T00:00:00Z",
  "url": "https://github.com/AlexsXia/FlashDesk/releases/download/v1.0.1/flashdesk-1.0.1-darwin-arm64.zip",
  "size": 12345678,
  "signature": "<base64 Ed25519 signature of SHA-256(zip)>",
  "msi_url": "https://github.com/AlexsXia/FlashDesk/releases/download/v1.0.1/flashdesk-1.0.1-x86_64.msi",
  "msi_size": 12345678,
  "msi_signature": "<base64 Ed25519 signature of SHA-256(msi)>"
}
```

On Windows, `url` names the setup exe. The `msi_*` fields are optional and used
only by Windows MSI installs, which run Windows Installer directly; a manifest
without them still updates other installs through the setup exe. Manifests
published before these fields existed parse unchanged.

Targets: `darwin-arm64`, `darwin-amd64`, and placeholders for
`windows-amd64` / `windows-arm64` / `linux-amd64` / `linux-arm64`.

Limits: manifest <= 1 MiB, archive <= 1 GiB. URLs must be HTTPS; plain HTTP is
accepted only for loopback hosts so a local test server works.

## Publishing

The signing key lives outside the repository at
`~/Library/Application Support/RustDesk/signing/flashdesk-update-ed25519.pem`.
Its public half is the `UPDATE_PUBLIC_KEY` constant in
`src/flashdesk_update.rs`. Changing either key breaks updates for installed
builds; there is no key rotation path yet. CI reads the private key from the
`FLASHDESK_UPDATE_KEY` repository secret, which holds the same PEM file.

Bump `RELEASE_VERSION` in `src/flashdesk_update.rs` together with `VERSION` in
`.github/workflows/flashdesk-build.yml`, then push. CI builds the macOS app,
packages `flashdesk-<version>-darwin-arm64.zip`, signs
`update-darwin-arm64.json`, and attaches both to the `v<version>` GitHub
release together with the installers and `SHA256SUMS`. The release job also
signs `update-windows-amd64.json` over `flashdesk-<version>-x86_64-setup.exe`,
and includes the MSI for MSI installs. The default source is
`https://github.com/AlexsXia/FlashDesk/releases/latest/download/update-{target}.json`,
so the newest non-prerelease release must carry the manifest.

To package a build by hand (local testing, or when the secret is unavailable):

```bash
./scripts/publish_update.py \
    --app flutter/build/macos/Build/Products/Release/FlashDesk.app \
    --version 1.0.1 --notes "What changed" --out dist --force
```

This writes `flashdesk-1.0.1-darwin-<arch>.zip` and `update-darwin-<arch>.json`
and signs the zip. For an archive that is not a macOS app (for example the
Windows exe), pass `--archive <file> --target windows-amd64 --url <release URL>`
instead of `--app`, and add `--msi <file> [--msi-url <release URL>]` so MSI
installs can update too. It needs an `openssl` on `PATH` that supports Ed25519
`-rawin` (Homebrew's OpenSSL does; macOS's `/usr/bin/openssl` LibreSSL does
not). `--force` is needed when publishing the version already recorded in
`RELEASE_VERSION`.

**Self-hosted.** Serve the same two files from any HTTPS server, for example
`https://flashdesk.xiashisong.cn/updates/`, and set the local option
`update-manifest-url` to the manifest URL. `{target}` in the configured URL is
replaced with this build's target, so one setting can serve every platform:

```
https://flashdesk.xiashisong.cn/updates/update-{target}.json
```

The option can be set in the app's Settings > Network > Update source, or with
`bind.mainSetLocalOption('update-manifest-url', url)`. Leave it empty to use the
GitHub default. The value is read at check time, so changing it takes effect on
the next check.

## Testing locally

1. Build and install the app as usual (`./build.py --flutter ...`, then
   `install-macos-build.sh`). The installed copy must be a release build inside
   a writable `.app` bundle; debug builds and `cargo run` binaries refuse to
   install.
2. Publish a version higher than the one the app reports. For a quick loop you
   can package the installed bundle itself: `publish_update.py --force` then
   skips the source-version check, and the swap is still exercised even though
   the bundle's contents do not change.
3. Serve the published files:

   ```bash
   cd dist && python3 -m http.server 8000
   ```

4. Set the app's update source to
   `http://127.0.0.1:8000/update-{target}.json` (loopback HTTP is allowed),
   then run **Check for updates** from the home page menu.
5. Check -> download -> install -> quit -> bundle swap -> relaunch. The app
   reopens the new version; a wrong signature, size, bundle id, or unsigned
   bundle aborts the install with an error in the dialog.

## Known limits

- Automatic install is available on macOS and Windows; Linux can only download.
- A Windows MSI install needs the manifest's `msi_*` fields. A self-hosted
  manifest without them reports that the update has no MSI; publish the MSI
  with `--msi` to update MSI installs.
- The Windows install is per-machine, so the setup exe and `msiexec` both ask
  for administrator permission after the app exits.
- A copy run from a read-only location (e.g. a mounted DMG) reports
  `not_writable` instead of installing.
- The About/version display still shows the protocol version (`1.5.3`);
  `RELEASE_VERSION` is what the updater compares.
- Replacing an ad-hoc signed bundle changes its code signature, so macOS may
  ask for Screen Recording / Accessibility permissions again after an update.
- The update helper logs failures to `~/Library/Logs/FlashDesk/update.log` on
  macOS and `%LOCALAPPDATA%\FlashDesk\update.log` on Windows.
