"""Create/reuse a user-held encrypted Android signing key; configure GitHub Actions over stdin."""
import argparse
import base64
import getpass
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

ALIAS = "jellyfin-cinema-release"
FINGERPRINT = "ANDROID_SIGNING_SHA256"
SECRETS = ["ANDROID_KEYSTORE_BASE64", "ANDROID_KEYSTORE_PASSWORD",
           "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD"]


def run(argv, **kwargs):
    return subprocess.run(argv, check=True, **kwargs)


def configure(repo, key, fingerprint, password, retry_upload):
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repo):
        raise ValueError("Invalid owner/repository")
    gh = ["gh"]
    profile = run(gh + ["api", "user", "--jq", ".login"], capture_output=True, text=True)
    print(f"GitHub account: {profile.stdout.strip()} · repository: {repo}")
    variables = json.loads(run(gh + ["variable", "list", "--repo", repo, "--json", "name,value"],
                               capture_output=True, text=True).stdout)
    configured = next((row["value"] for row in variables if row["name"] == FINGERPRINT), None)
    if configured is not None and configured != fingerprint:
        raise ValueError("This repository already has a different release signer; nothing overwritten")
    secret_names = {row["name"] for row in json.loads(run(
        gh + ["secret", "list", "--repo", repo, "--json", "name"],
        capture_output=True, text=True).stdout)}
    if configured is None and secret_names.intersection(SECRETS) and not retry_upload:
        raise ValueError("Signer configuration is incomplete. Only retry with exactly the same saved key and --retry-upload.")
    print("Back up the encrypted keystore and its password separately before continuing.")
    if input(f"Type {repo} to write its Actions signing secrets: ").strip() != repo:
        raise ValueError("Repository confirmation did not match; nothing uploaded")
    values = [base64.b64encode(key.read_bytes()).decode("ascii"), password, ALIAS, password]
    for name, value in zip(SECRETS, values):
        run(gh + ["secret", "set", name, "--repo", repo], input=value, text=True)
    run(gh + ["variable", "set", FINGERPRINT, "--repo", repo],
        input=fingerprint, text=True)


def provision(key, repo, *, create_only, retry_upload):
    if key.is_symlink() or key.exists() and not key.is_file():
        raise ValueError("Keystore path must be a regular file")
    original = key.exists()
    password = getpass.getpass("Keystore password (not displayed): ")
    if not original and (len(password) < 14 or
                         password != getpass.getpass("Confirm new keystore password: ")):
        raise ValueError("Use a matching password of at least 14 characters")
    env = os.environ | {"CINEMA_SETUP_KEY_PASSWORD": password}
    flags = ["-alias", ALIAS, "-keystore", str(key), "-storetype", "PKCS12",
             "-storepass:env", "CINEMA_SETUP_KEY_PASSWORD"]
    os.umask(0o077)
    if not original:
        key.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        run(["keytool", "-genkeypair", *flags, "-keyalg", "RSA", "-keysize", "3072",
             "-validity", "10000", "-dname", "CN=Jellyfin Cinema Release",
             "-keypass:env", "CINEMA_SETUP_KEY_PASSWORD", "-noprompt"], env=env)
    with tempfile.TemporaryDirectory() as work:
        cert = Path(work) / "signer.der"
        run(["keytool", "-exportcert", *flags, "-file", str(cert)], env=env)
        fingerprint = hashlib.sha256(cert.read_bytes()).hexdigest()
    print(f"Encrypted signing keystore: {key}")
    print(f"Public certificate SHA-256: {fingerprint}")
    if not create_only:
        configure(repo, key, fingerprint, password, retry_upload)
    print("Backup stays with the owner. Never commit the keystore or disclose the password.")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--keystore", type=Path, default=Path.home() / "Jellyfin-Cinema-Signing" / "release.p12")
    cli.add_argument("--repo", default="kentinya/Jellyfin-Player")
    cli.add_argument("--create-only", action="store_true", help="Create/reuse the encrypted key without GitHub changes")
    cli.add_argument("--retry-upload", action="store_true", help="Retry a partial first-time upload with the same key")
    options = cli.parse_args()
    try:
        # Never put production material in the checked-out repository.
        key = options.keystore.expanduser().absolute()
        start = Path(__file__).resolve().parents[1]
        if start == key.resolve() or start in key.resolve().parents:
            raise ValueError("Store the keystore outside the source checkout")
        provision(key, options.repo, create_only=options.create_only, retry_upload=options.retry_upload)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        cli.exit(1, f"{error}\n")
