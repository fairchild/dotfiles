#!/usr/bin/env python3
#MISE description="Inspect local SSH readiness or enroll one personal hardware key"
"""Interactive personal SSH keys. No remote configuration or agent changes."""

import argparse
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


def find_brew():
    brew = shutil.which("brew") or next(
        (p for p in ("/opt/homebrew/bin/brew", "/usr/local/bin/brew") if os.access(p, os.X_OK)), None
    )
    if not brew:
        raise Problem("Homebrew missing. Run mise run install:brew on macOS.")
    return brew


def current(brew):
    """Fail when Homebrew's last-fetched index has a newer OpenSSH. Stays offline."""
    result = subprocess.run(
        (brew, "outdated", "--formula", "--verbose", "openssh"),
        env={**os.environ, "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ENV_HINTS": "1"},
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    if result.returncode:
        raise Problem("Could not ask Homebrew whether OpenSSH is current.")
    line = next((l for l in result.stdout.splitlines() if l.split()[:1] == ["openssh"]), None)
    if line:
        raise Problem(f"Homebrew OpenSSH is behind: {line.strip()}. Run brew upgrade openssh.")
    print("Homebrew OpenSSH is current as of Homebrew's last update.")


def tools(brew=None):
    brew = brew or find_brew()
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

    brew = check(find_brew)
    keygen = brew and check(tools, brew)
    if keygen:
        check(current, brew)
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
                issues.append(
                    f"{name}: unfinished enrollment in ~/.ssh/.enroll-{name}. "
                    f"Check the pair with mise run ssh:resume {role}."
                )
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


def terminal_env():
    env = dict(os.environ, SSH_ASKPASS_REQUIRE="never")
    env.pop("SSH_SK_PROVIDER", None)
    return env


def check_destinations(target):
    if any(os.path.lexists(path) for path in (target, target.with_suffix(".pub"))):
        raise Problem(f"Refusing to replace either half of {target.name}. Use ssh:doctor.")


def staged_pair(handle, pub):
    staging = handle.parent
    if directory_mode(staging.parent) != 0o700 or directory_mode(staging) != 0o700:
        raise Problem("Expected private SSH and staging directories (mode 700).")
    if set(staging.iterdir()) != {handle, pub}:
        raise Problem(f"Expected only {handle.name} and {pub.name} in {staging}. Inspect manually.")
    regular(handle, private=True)
    regular(pub)
    return [(s.st_dev, s.st_ino, s.st_ctime_ns) for s in (handle.lstat(), pub.lstat())]


def finish(keygen, target, staging, *, resume):
    handle = staging / target.name
    pub = handle.with_suffix(".pub")
    before = staged_pair(handle, pub)
    fp = fingerprint(keygen, pub)
    if resume:
        # Read the local handle only. OpenSSH owns any passphrase prompt.
        result = subprocess.run(
            [keygen, "-y", "-f", handle], stdout=subprocess.PIPE, env=terminal_env(), check=False
        )
        if result.returncode:
            raise Problem("Could not read the staged handle. Check the file and any local passphrase.")
        if result.stdout.split()[:2] != pub.read_bytes().split()[:2]:
            raise Problem("Staged handle and public key do not match.")
        print(f"Verified local pair for {target.name} ({fp}). No device or server was tested.")
        confirm("Install this existing pair without creating a new credential?")

    # Link rather than rename so a destination created during a prompt wins.
    check_destinations(target)
    if staged_pair(handle, pub) != before:
        raise Problem("Staged files changed during verification. Inspect before continuing.")
    public = target.with_suffix(".pub")
    os.link(handle, target)
    os.link(pub, public)
    handle.unlink()
    pub.unlink()
    print(f"Installed {public} ({fp}). Share only the .pub file.")


def enroll(directory, role, *, resume):
    if not (sys.stdin.isatty() and sys.stdout.isatty() and sys.stderr.isatty()):
        raise Problem("Use an interactive terminal for enrollment or recovery.")
    if role is None:
        role = input("Which YubiKey (daily/spare)? ").strip()
    if role not in ROLES:
        raise Problem("Choose daily or spare.")
    target = directory / f"homelab-{role}"
    staging = directory / (".enroll-" + target.name)
    mode = directory_mode(directory)
    check_destinations(target)
    if resume:
        if not os.path.lexists(staging):
            raise Problem(f"No staged enrollment in {staging}.")
        finish(tools(), target, staging, resume=True)
        staging.rmdir()
        return
    if os.path.lexists(staging):
        raise Problem(f"Inspect unfinished enrollment in {staging}. Try mise run ssh:resume {role}.")
    keygen = tools()
    print(f"Create {target.name} for interactive SSH. Insert only the {role} YubiKey.")
    print("Use a different physical key for the spare. Recover existing credentials separately.")
    print("Enter your YubiKey PIN and touch when prompted.")
    print("The local handle passphrase is optional. Press Return twice to skip it.")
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
        if subprocess.run(args, env=terminal_env(), check=False).returncode:
            raise Problem("OpenSSH stopped. Check the device for a resident credential before retrying.")
        finish(keygen, target, staging, resume=False)
    finally:
        if any(staging.iterdir()):
            print(f"Inspect retained files in {staging} before retrying.", file=sys.stderr)
        else:
            staging.rmdir()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("doctor")
    for command in ("enroll", "resume"):
        commands.add_parser(command).add_argument("role", nargs="?", choices=ROLES)
    args = parser.parse_args()
    os.umask(0o077)
    directory = Path.home() / ".ssh"
    if args.command == "doctor":
        doctor(directory)
    else:
        enroll(directory, args.role, resume=args.command == "resume")


if __name__ == "__main__":
    try:
        main()
    except (Problem, OSError, ValueError, KeyboardInterrupt, EOFError) as exc:
        sys.exit(f"Stopped: {exc or 'cancelled'}")
