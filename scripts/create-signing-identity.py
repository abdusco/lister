#!/usr/bin/env python3
"""Create and install a local code-signing identity for Lister."""

import argparse
import logging
import secrets
import subprocess
import tempfile
from pathlib import Path

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s: %(message)s")
LOG = logging.getLogger("lister-signing")

OPENSSL = Path("/usr/bin/openssl")
SECURITY = Path("/usr/bin/security")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Create a self-signed code-signing certificate and add it to a keychain.",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    parser.add_argument("--name", default="Lister Development", help="certificate common name")
    parser.add_argument("--days", type=int, default=3650, help="certificate lifetime in days")
    parser.add_argument("--keychain", type=Path, default=None, help="destination keychain")
    parser.add_argument("--force", action="store_true", help="replace an existing identity with this name")
    return parser.parse_args()


def run(command: list[str], *, secret: str | None = None) -> subprocess.CompletedProcess[str]:
    LOG.debug("running %s", " ".join(command))
    return subprocess.run(command, check=True, text=True, capture_output=True, input=secret)


def keychain_path(requested: Path | None) -> Path:
    if requested is not None:
        return requested.expanduser()
    result = run([str(SECURITY), "default-keychain", "-d", "user"])
    return Path(result.stdout.strip().strip('"')).expanduser()


def certificate_hash(name: str, keychain: Path) -> str | None:
    result = subprocess.run(
        [str(SECURITY), "find-certificate", "-c", name, "-a", "-Z", str(keychain)],
        text=True,
        capture_output=True,
    )
    for line in result.stdout.splitlines():
        if line.strip().startswith("SHA-1 hash:"):
            return line.split(":", 1)[1].strip()
    return None


def has_valid_identity(name: str, keychain: Path) -> bool:
    result = subprocess.run(
        [str(SECURITY), "find-identity", "-v", "-p", "codesigning", str(keychain)],
        text=True,
        capture_output=True,
    )
    return any(f'"{name}"' in line for line in result.stdout.splitlines())


def create_certificate(name: str, days: int, directory: Path) -> tuple[Path, Path]:
    key = directory / "key.pem"
    certificate = directory / "cert.pem"
    run([
        str(OPENSSL), "req", "-x509", "-newkey", "rsa:2048", "-sha256",
        "-days", str(days), "-nodes",
        "-keyout", str(key), "-out", str(certificate),
        "-subj", f"/CN={name}",
        "-addext", "basicConstraints=critical,CA:false",
        "-addext", "keyUsage=critical,digitalSignature",
        "-addext", "extendedKeyUsage=critical,codeSigning",
        "-addext", "subjectKeyIdentifier=hash",
    ])
    return key, certificate


def create_archive(name: str, key: Path, certificate: Path, directory: Path) -> tuple[Path, str]:
    archive = directory / "identity.p12"
    password = secrets.token_urlsafe(24)
    # macOS Security.framework cannot import OpenSSL 3's default PBES2 archives.
    run([
        str(OPENSSL), "pkcs12", "-export",
        "-inkey", str(key), "-in", str(certificate), "-out", str(archive),
        "-name", name, "-passout", f"pass:{password}",
        "-macalg", "sha1", "-certpbe", "PBE-SHA1-3DES", "-keypbe", "PBE-SHA1-3DES",
    ])
    return archive, password


def import_identity(archive: Path, password: str, keychain: Path) -> None:
    run([
        str(SECURITY), "import", str(archive),
        "-k", str(keychain), "-P", password,
        "-T", "/usr/bin/codesign", "-T", "/usr/bin/security",
    ])


def trust_certificate(certificate: Path, keychain: Path) -> None:
    run([
        str(SECURITY), "add-trusted-cert",
        "-r", "trustRoot", "-k", str(keychain), str(certificate),
    ])


def main() -> None:
    args = parse_args()
    keychain = keychain_path(args.keychain)
    if not keychain.exists():
        raise SystemExit(f"keychain not found: {keychain}")

    if certificate_hash(args.name, keychain) is not None:
        if not args.force:
            LOG.info("certificate %r already exists in %s", args.name, keychain)
            if not has_valid_identity(args.name, keychain):
                LOG.info("it is not marked trusted; build.sh can still sign with it by certificate hash")
            return
        LOG.info("deleting existing identity %r", args.name)
        run([str(SECURITY), "delete-identity", "-c", args.name, str(keychain)])

    with tempfile.TemporaryDirectory(prefix="lister-signing-") as temporary:
        directory = Path(temporary)
        try:
            key, certificate = create_certificate(name=args.name, days=args.days, directory=directory)
            archive, password = create_archive(args.name, key, certificate, directory)
            import_identity(archive, password, keychain)
            try:
                trust_certificate(certificate, keychain)
            except subprocess.CalledProcessError as error:
                details = (error.stderr or error.stdout or str(error)).strip()
                LOG.warning("certificate imported, but trust was not granted: %s", details)
                LOG.warning("to trust it, open Keychain Access > %r > Trust > Code Signing > Always Trust", args.name)
        except subprocess.CalledProcessError as error:
            details = (error.stderr or error.stdout or str(error)).strip()
            raise SystemExit(details) from error

    if certificate_hash(args.name, keychain) is None:
        raise SystemExit(f"identity {args.name!r} was not imported into {keychain}")
    if not has_valid_identity(args.name, keychain):
        LOG.warning("identity is installed but not trusted; build.sh will sign by certificate hash")
    LOG.info("code-signing identity %r is ready", args.name)
    LOG.info("back it up: Keychain Access > My Certificates > export the certificate and private key as .p12")
    LOG.info("next: ./build.sh")


if __name__ == "__main__":
    main()
