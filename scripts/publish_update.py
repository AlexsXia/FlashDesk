#!/usr/bin/env python3
"""Package a signed macOS build for FlashDesk's in-app updater.

Produces the two files `src/flashdesk_update.rs` expects next to a release:

    flashdesk-<version>-<target>.zip
    update-<target>.json

The manifest holds the zip's URL, size, and an Ed25519 signature over its
SHA-256 digest. The app verifies that signature with the public key compiled
into `src/flashdesk_update.rs` before it installs anything. For Windows, pass
the setup exe with `--archive` and the MSI with `--msi` so MSI installs update
through Windows Installer directly; both are signed and recorded in the same
manifest.

Example:

    ./scripts/publish_update.py --app flutter/build/macos/Build/Products/Release/FlashDesk.app \
        --version 1.0.1 --notes "Fix reconnect after sleep" --out dist

Then upload both files to a GitHub release (tag v1.0.1), or to a self-hosted
server and point the app's `update-manifest-url` option at the manifest URL.
"""

import argparse
import base64
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile

REPO = "AlexsXia/FlashDesk"
DEFAULT_KEY = "~/Library/Application Support/RustDesk/signing/flashdesk-update-ed25519.pem"
RUST_SOURCE = os.path.join(os.path.dirname(__file__), "..", "src", "flashdesk_update.rs")
# macOS ships LibreSSL as /usr/bin/openssl, which lacks Ed25519 -rawin.
OPENSSL = shutil.which("openssl") or "/usr/bin/openssl"


def run(*args):
    subprocess.run(args, check=True)


def rust_release_version():
    with open(RUST_SOURCE, encoding="utf-8") as handle:
        match = re.search(r'RELEASE_VERSION: &str = "([^"]+)"', handle.read())
    return match.group(1) if match else None


def app_arch(app):
    exe = os.path.join(app, "Contents", "MacOS", "FlashDesk")
    if not os.path.exists(exe):
        raise SystemExit(f"not an app bundle: {app}")
    output = subprocess.run(
        ["/usr/bin/lipo", "-archs", exe], check=True, capture_output=True, text=True
    ).stdout.split()
    return output


def target_for(archs, requested):
    if requested:
        return requested
    if archs == ["arm64"]:
        return "darwin-arm64"
    if archs == ["x86_64"]:
        return "darwin-amd64"
    raise SystemExit(f"cannot infer a target from architectures {archs}; pass --target")


def signature_for(archive, key):
    digest = hashlib.sha256()
    with open(archive, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    digest_bytes = digest.digest()
    # Ed25519 oneshot mode needs -in/-out files, not stdin.
    with tempfile.TemporaryDirectory() as tmp:
        digest_path = os.path.join(tmp, "digest.bin")
        sig_path = os.path.join(tmp, "sig.bin")
        with open(digest_path, "wb") as handle:
            handle.write(digest_bytes)
        subprocess.run(
            [OPENSSL, "pkeyutl", "-sign", "-rawin", "-inkey", key,
             "-in", digest_path, "-out", sig_path],
            check=True,
            capture_output=True,
        )
        with open(sig_path, "rb") as handle:
            signature = handle.read()
    if len(signature) != 64:
        raise SystemExit(f"unexpected Ed25519 signature length {len(signature)}")
    verify_signature(digest_bytes, signature, key)
    return base64.b64encode(signature).decode(), digest.hexdigest()


def verify_signature(digest_bytes, signature, key):
    public_key = subprocess.run(
        [OPENSSL, "pkey", "-in", key, "-pubout"],
        check=True,
        capture_output=True,
    ).stdout
    with tempfile.TemporaryDirectory() as tmp:
        paths = {}
        for name, data in (("pub.pem", public_key), ("digest.bin", digest_bytes), ("sig.bin", signature)):
            paths[name] = os.path.join(tmp, name)
            with open(paths[name], "wb") as handle:
                handle.write(data)
        subprocess.run(
            [OPENSSL, "pkeyutl", "-verify", "-pubin", "-rawin",
             "-inkey", paths["pub.pem"], "-sigfile", paths["sig.bin"],
             "-in", paths["digest.bin"]],
            check=True,
            capture_output=True,
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--app", help="built FlashDesk.app (macOS)")
    parser.add_argument("--archive", help="prebuilt archive to publish, such as a Windows installer; requires --target and --url")
    parser.add_argument("--msi", help="Windows MSI for per-machine installs; requires --archive")
    parser.add_argument("--msi-url", help="MSI URL; defaults to the GitHub release asset")
    parser.add_argument("--version", required=True, help="release version, e.g. 1.0.1")
    parser.add_argument("--notes", default="", help="release notes shown in the app")
    parser.add_argument("--target", help="manifest target, default from lipo (darwin-arm64 / darwin-amd64)")
    parser.add_argument("--key", default=DEFAULT_KEY, help="Ed25519 private key (PEM)")
    parser.add_argument("--base-url", help="base URL the files will be served from; defaults to the GitHub release")
    parser.add_argument("--url", help="archive URL for the manifest; required with --archive")
    parser.add_argument("--out", default="dist", help="output directory")
    parser.add_argument("--force", action="store_true", help="publish even if the version does not exceed the app's")
    args = parser.parse_args()

    version = args.version.lstrip("v")
    key = os.path.expanduser(args.key)
    if bool(args.app) == bool(args.archive):
        raise SystemExit("pass exactly one of --app or --archive")
    if not os.path.exists(key):
        raise SystemExit(f"signing key not found: {key}")

    release_version = rust_release_version()
    if release_version and not args.force:
        def parts(value):
            return [int(p) for p in re.findall(r"\d+", value)]
        if parts(version) <= parts(release_version):
            raise SystemExit(
                f"version {version} does not exceed RELEASE_VERSION {release_version} in "
                f"{os.path.normpath(RUST_SOURCE)}; bump it with the app first (or pass --force)"
            )

    if args.archive:
        if not args.target or not args.url:
            raise SystemExit("--archive requires --target and --url")
        package_path = os.path.abspath(args.archive)
        if not os.path.isfile(package_path):
            raise SystemExit(f"not an archive: {package_path}")
        target = args.target
        os.makedirs(args.out, exist_ok=True)
    else:
        app = os.path.abspath(args.app)
        if not os.path.isdir(os.path.join(app, "Contents", "MacOS")):
            raise SystemExit(f"not an app bundle: {app}")
        target = target_for(app_arch(app), args.target)
        os.makedirs(args.out, exist_ok=True)
        zip_name = f"flashdesk-{version}-{target}.zip"
        package_path = os.path.join(args.out, zip_name)

        # ditto keeps the bundle's signature and extended attributes intact.
        run("/usr/bin/ditto", "-c", "-k", "--keepParent", app, package_path)

    signature, digest = signature_for(package_path, key)

    if args.archive:
        url = args.url
    elif args.base_url:
        url = args.base_url.rstrip("/") + "/" + os.path.basename(package_path)
    else:
        url = f"https://github.com/{REPO}/releases/download/v{version}/{os.path.basename(package_path)}"

    msi = None
    if args.msi:
        if not args.archive:
            raise SystemExit("--msi requires --archive")
        msi_path = os.path.abspath(args.msi)
        if not os.path.isfile(msi_path):
            raise SystemExit(f"not an MSI: {msi_path}")
        msi_signature, msi_digest = signature_for(msi_path, key)
        msi_url = args.msi_url
        if not msi_url:
            if args.base_url:
                msi_url = args.base_url.rstrip("/") + "/" + os.path.basename(msi_path)
            else:
                msi_url = f"https://github.com/{REPO}/releases/download/v{version}/{os.path.basename(msi_path)}"
        msi = (msi_path, msi_url, msi_signature, msi_digest)

    manifest = {
        "version": version,
        "notes": args.notes,
        "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "url": url,
        "size": os.path.getsize(package_path),
        "signature": signature,
    }
    if msi is not None:
        msi_path, msi_url, msi_signature, _ = msi
        manifest["msi_url"] = msi_url
        manifest["msi_size"] = os.path.getsize(msi_path)
        manifest["msi_signature"] = msi_signature
    manifest_name = f"update-{target}.json"
    manifest_path = os.path.join(args.out, manifest_name)
    with open(manifest_path, "w", encoding="utf-8") as handle:
        json.dump(manifest, handle, ensure_ascii=False, indent=2)
        handle.write("\n")

    print(f"archive   {package_path}  ({manifest['size']} bytes)")
    print(f"sha256    {digest}")
    print(f"manifest  {manifest_path}")
    print(f"url       {url}")
    if msi is not None:
        msi_path, msi_url, _, msi_digest = msi
        print(f"msi       {msi_path}  ({manifest['msi_size']} bytes)")
        print(f"msi sha256 {msi_digest}")
        print(f"msi url   {msi_url}")
    print()
    print("Next steps:")
    print(f"  GitHub: create a release tagged v{version} and attach both files.")
    print(f"          The app's default source fetches releases/latest/download/{manifest_name}.")
    print(f"  Self-hosted: upload both files and set the app option update-manifest-url")
    print(f"          to the manifest URL ({{target}} may replace {target}).")


if __name__ == "__main__":
    main()
