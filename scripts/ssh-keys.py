#!/usr/bin/env python3
#MISE description="Inspect local SSH readiness or enroll one personal hardware key"
"""Interactive personal SSH keys. No remote configuration or agent changes."""

import argparse
import base64
import fnmatch
import os
from pathlib import Path
import re
import secrets
import shutil
import stat
import subprocess
import sys


ROLES = ("daily", "spare")
SK = "sk-ssh-ed25519@openssh.com"
HYBRID = ("mlkem768x25519-sha256", "sntrup761x25519-sha512")


class Problem(Exception):
    pass


def query(*args, version=False):
    result = subprocess.run(
        args,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT if version else subprocess.DEVNULL,
        text=True,
        check=False,
    )
    if result.returncode:
        raise Problem(f"Could not query {Path(args[0]).name}. Check the OpenSSH installation.")
    return result.stdout.strip()


def tools():
    brew = shutil.which("brew") or next(
        (p for p in ("/opt/homebrew/bin/brew", "/usr/local/bin/brew") if os.access(p, os.X_OK)), None
    )
    if not brew:
        raise Problem("Homebrew missing. Run mise run install:brew on macOS.")
    prefix = Path(query(brew, "--prefix", "openssh"))
    ssh, keygen = (prefix / "bin" / name for name in ("ssh", "ssh-keygen"))
    if not prefix.is_absolute() or not all(p.is_file() and os.access(p, os.X_OK) for p in (ssh, keygen)):
        raise Problem("Homebrew OpenSSH missing. Run mise run install:brew.")
    version = re.match(r"OpenSSH_(\d+)\.(\d+)\w*", query(ssh, "-V", version=True))
    if not version or tuple(map(int, version.groups())) < (10, 6):
        raise Problem("Update Homebrew OpenSSH to 10.6 or later.")
    print(f"Homebrew {version[0]} ({ssh})")
    if SK not in query(ssh, "-Q", "key").splitlines():
        raise Problem("Missing Ed25519 security key support.")
    supported = query(ssh, "-Q", "kex").splitlines()
    for algorithm in HYBRID:
        if algorithm not in supported:
            raise Problem(f"Missing hybrid key exchange {algorithm}.")
    print("Supported:", SK, *HYBRID)
    return keygen


def directory_mode(directory):
    if not directory.exists() and not directory.is_symlink():
        return None
    info = directory.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid():
        raise Problem("Inspect ~/.ssh ownership or symlink before continuing.")
    mode = stat.S_IMODE(info.st_mode)
    if mode & 0o7022 or (mode & 0o700) != 0o700:
        raise Problem("Unsafe ~/.ssh permissions. Inspect the directory before setting mode 700.")
    return mode


def regular(path, private=False):
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1:
        raise Problem(f"Inspect ownership, links or file type for {path.name!r}.")
    if not info.st_size or info.st_mode & (0o077 if private else 0o022):
        raise Problem(f"Inspect empty file or permissions for {path.name!r}.")


def inspect_config(path):
    # Avoid ssh -G on an arbitrary configuration. Match exec can run commands.
    ignored = False
    for line in path.read_text().splitlines():
        fields = line.partition("#")[0].replace("=", " ", 1).lower().split()
        if not fields:
            continue
        if fields[0] == "ignoreunknown":
            ignored = any(fnmatch.fnmatchcase("usekeychain", p) for p in "".join(fields[1:]).split(","))
        elif fields[0] == "usekeychain" and not ignored:
            raise Problem("Put IgnoreUnknown UseKeychain before UseKeychain in ~/.ssh/config.")
        elif fields[0] == "include":
            print("Note: review included SSH files separately.")


def fingerprint(keygen, public):
    regular(public)
    fields = public.read_text().strip().splitlines()
    if len(fields) != 1 or not fields[0].startswith(SK + " "):
        raise Problem(f"Expected one Ed25519 security key in {public.name!r}.")
    info = query(keygen, "-E", "sha256", "-lf", public).split()
    if len(info) < 2 or not re.fullmatch(r"SHA256:[A-Za-z0-9+/]{43}", info[1]):
        raise Problem("Could not verify the public fingerprint.")
    return info[1]


def doctor(directory):
    issues = []

    def check(callback, *args):
        try:
            return callback(*args)
        except (Problem, OSError, UnicodeError) as exc:
            issues.append(str(exc))

    keygen = check(tools)
    mode = check(directory_mode, directory)
    if mode is not None:
        if mode != 0o700:
            issues.append(f"~/.ssh is {mode:o}. Enrollment can tighten it to 700 with your approval.")
        entries = {p.name: p for p in directory.iterdir()}
        if "config" in entries:
            config = entries["config"]
            try:
                regular(config)
            except Problem as exc:
                issues.append(str(exc))
            else:
                check(inspect_config, config)
        # Only check metadata of existing handles. Never load private keys.
        for name, path in entries.items():
            if name.endswith(".pub") and name[:-4] in entries:
                check(regular, entries[name[:-4]], True)
        fingerprints = set()
        for role in ROLES:
            name = f"homelab-{role}"
            if ".enroll-" + name in entries:
                issues.append(f"{name}: inspect unfinished enrollment in ~/.ssh/.enroll-{name}.")
            elif name not in entries and name + ".pub" not in entries:
                print(f"{name}: available for enrollment")
            elif name not in entries or name + ".pub" not in entries:
                issues.append(f"{name}: incomplete pair. Inspect before proceeding.")
            elif keygen:
                fp = check(fingerprint, keygen, entries[name + ".pub"])
                if fp:
                    print(f"{name}: public fingerprint {fp}")
                    if fp in fingerprints:
                        issues.append("Daily and spare have the same public key. Check both devices.")
                    fingerprints.add(fp)
    elif not directory.is_symlink() and not directory.exists():
        print("~/.ssh is absent. Enrollment can create it.")
    if issues:
        raise Problem("\n".join(issues))
    print("Local checks passed. No device or server was tested.")


def confirm(question):
    if input(question + " [y/N] ").strip().lower() not in ("y", "yes"):
        raise Problem("Cancelled.")


def require_encryption(handle):
    # OpenSSH records the cipher before the encrypted data. Inspect only
    # the generated file's header. Never accept a passphrase in argv or env.
    regular(handle, private=True)
    with handle.open("rb") as stream:
        stream.readline(64)  # Skip the PEM label.
        prefix = base64.b64decode(stream.readline(128).strip()[:48], validate=True)
    magic = b"openssh-key-v1\0"
    size = int.from_bytes(prefix[len(magic) : len(magic) + 4], "big")
    cipher = prefix[len(magic) + 4 : len(magic) + 4 + size]
    if not prefix.startswith(magic) or not size or len(cipher) != size or cipher == b"none":
        raise Problem("A passphrase-protected OpenSSH handle is required.")


def enroll(directory, role):
    if not (sys.stdin.isatty() and sys.stdout.isatty() and sys.stderr.isatty()):
        raise Problem("Use an interactive terminal for enrollment.")
    if role is None:
        role = input("Which YubiKey (daily/spare)? ").strip()
    if role not in ROLES:
        raise Problem("Choose daily or spare.")
    target = directory / f"homelab-{role}"
    public = target.with_suffix(".pub")
    staging = directory / (".enroll-" + target.name)
    mode = directory_mode(directory)
    if os.path.lexists(staging):
        raise Problem(f"Inspect unfinished enrollment in {staging} before retrying.")
    if any(os.path.lexists(path) for path in (target, public)):
        raise Problem(f"Refusing to replace either half of {target.name}. Use ssh:doctor.")
    keygen = tools()
    print(f"Create {target.name} for interactive SSH. Insert only the {role} YubiKey.")
    print("Use a different physical key for the spare. Recover existing credentials separately.")
    print("OpenSSH will ask for your PIN, touch and a nonempty local passphrase.")
    confirm("Create a NEW resident credential on this device?")
    if mode is None:
        directory.mkdir(mode=0o700)
    elif mode != 0o700:
        confirm(f"Change ~/.ssh from {mode:o} to 700, leaving its contents alone?")
        if directory_mode(directory) != mode:
            raise Problem("Directory changed during confirmation.")
        directory.chmod(0o700)

    # Unique scope avoids colliding with a resident key from another Mac.
    application = "ssh:" + target.name + "-" + secrets.token_hex(8)
    if directory_mode(directory) != 0o700:
        raise Problem("Check ~/.ssh before proceeding.")
    # Exclusive creation also serializes two terminal sessions for this role.
    staging.mkdir(mode=0o700)
    handle = staging / target.name
    pub = handle.with_suffix(".pub")
    try:
        args = [
            keygen,
            "-q",
            "-t",
            "ed25519-sk",
            "-a",
            "64",
            "-O",
            "resident",
            "-O",
            "verify-required",
            "-O",
            "application=" + application,
            "-C",
            target.name,
            "-f",
            handle,
        ]
        env = dict(os.environ, SSH_ASKPASS_REQUIRE="never")
        env.pop("SSH_SK_PROVIDER", None)
        if subprocess.run(args, env=env, check=False).returncode:
            raise Problem("OpenSSH stopped. Check the device for a resident credential before retrying.")
        require_encryption(handle)
        fp = fingerprint(keygen, pub)
        # link fails atomically if a destination appeared during the prompts.
        # Preserve both staged files on failure for manual recovery.
        if any(os.path.lexists(path) for path in (target, public)):
            raise Problem("Destination changed during enrollment.")
        os.link(handle, target)
        os.link(pub, public)
        handle.unlink()
        pub.unlink()
    finally:
        if any(staging.iterdir()):
            print(f"Inspect retained files in {staging} before retrying.", file=sys.stderr)
        else:
            staging.rmdir()
    print(f"Created {public} ({fp}). Share only the .pub file.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("doctor")
    commands.add_parser("enroll").add_argument("role", nargs="?", choices=ROLES)
    args = parser.parse_args()
    os.umask(0o077)
    directory = Path.home() / ".ssh"
    if args.command == "doctor":
        doctor(directory)
    else:
        enroll(directory, args.role)


if __name__ == "__main__":
    try:
        main()
    except (Problem, OSError, ValueError, KeyboardInterrupt, EOFError) as exc:
        sys.exit(f"Stopped: {exc or 'cancelled'}")
