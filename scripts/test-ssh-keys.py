#!/usr/bin/env python3
#MISE description="Check SSH tasks with disposable homes and simulated hardware"
"""These tests never load a real SSH configuration or talk to a security key."""

import os
from pathlib import Path
import pty
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("ssh-keys.py").resolve()
CLIENT = """#!/bin/sh
case "$*" in
    -V) echo OpenSSH_10.6p2 >&2 ;;
    '-Q key') echo sk-ssh-ed25519@openssh.com ;;
    '-Q kex') echo mlkem768x25519-sha256
              if [ ! -f "$HOME/limited" ]; then echo sntrup761x25519-sha512; fi ;;
    *) exit 2 ;;
esac
"""
KEYGEN = r"""#!/usr/bin/env python3
import base64
import os
from pathlib import Path
import sys

home = Path.home()
args = sys.argv[1:]
if "-lf" in args:
    assert args[-1].endswith(".pub")
    digest = "x" if "daily" in Path(args[-1]).read_text() else "y"
    print("256 SHA256:" + digest*43 + " ignored-comment (ED25519-SK)")
    sys.exit(0)

assert os.environ["SSH_ASKPASS_REQUIRE"] == "never"
assert "SSH_SK_PROVIDER" not in os.environ
(home / "args").write_text(" ".join(args))
if (home / "failure").exists():
    sys.exit(1)
dest = Path(args[-1])
cipher = b"none" if (home / "empty").exists() else b"aes256-ctr"
header = b"openssh-key-v1\0" + len(cipher).to_bytes(4, "big") + cipher
dest.write_bytes(b"fixture\n" + base64.b64encode(header + b"private-sentinel") + b"\n")
dest.with_suffix(".pub").write_text("sk-ssh-ed25519@openssh.com sample " + dest.name + " ignored-comment\n")
if (home / "race").exists():
    (dest.parent.parent / dest.name).write_text("someone else")
"""


class KeyTasks(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.home = Path(fixture.name)
        self.ssh = self.home / ".ssh"
        self.bin = self.home / "bin"
        self.bin.mkdir()
        for name, body in (
            ("brew", '#!/bin/sh\necho "$HOME"\n'),
            ("ssh", CLIENT),
            ("ssh-keygen", KEYGEN),
        ):
            path = self.bin / name
            path.write_text(body)
            path.chmod(0o700)

    def invoke(self, *args, answers=None, ok=True):
        env = {
            "HOME": str(self.home),
            "PATH": str(self.bin) + os.pathsep + os.environ["PATH"],
            "SSH_SK_PROVIDER": "unused",
        }
        command = [sys.executable, "-I", str(SCRIPT), *args]
        if answers is None:
            result = subprocess.run(
                command,
                env=env,
                capture_output=True,
                stdin=subprocess.DEVNULL,
                text=True,
                timeout=10,
                check=False,
            )
            output = result.stdout + result.stderr
        else:
            master, slave = pty.openpty()
            try:
                os.write(master, answers.encode())
                result = subprocess.run(
                    command, env=env, stdin=slave, stdout=slave, stderr=slave, timeout=10, check=False
                )
                output = os.read(master, 8192).decode()
            finally:
                os.close(slave)
                os.close(master)
        self.assertEqual(result.returncode == 0, ok, output)
        self.assertNotIn("Traceback", output)
        self.assertNotIn("private-sentinel", output)
        self.assertNotIn("ignored-comment", output)
        return output

    def test_doctor_creates_nothing_and_detects_missing_tools(self):
        self.invoke("doctor")
        self.assertFalse(self.ssh.exists())
        (self.home / "limited").touch()
        self.assertIn("sntrup", self.invoke("doctor", ok=False))
        (self.bin / "ssh-keygen").unlink()
        self.assertIn("install:brew", self.invoke("doctor", ok=False))

    def test_doctor_reports_problems_without_following_config_or_altering_files(self):
        self.ssh.mkdir(mode=0o700)
        self.ssh.chmod(0o755)
        cfg = self.ssh / "config"
        cfg.write_text('Match exec "touch $HOME/executed"\n  UseKeychain yes\n')
        handle = self.ssh / "other"
        handle.write_text("private-sentinel")
        handle.chmod(0o644)
        handle.with_suffix(".pub").touch()
        before = {p: (p.stat().st_mode, p.read_bytes()) for p in self.ssh.iterdir()}
        output = self.invoke("doctor", ok=False)
        for warning in ("UseKeychain", "755", "other"):
            self.assertIn(warning, output)
        self.assertFalse((self.home / "executed").exists())
        self.assertEqual(self.ssh.stat().st_mode & 0o777, 0o755)
        self.assertEqual(before, {p: (p.stat().st_mode, p.read_bytes()) for p in self.ssh.iterdir()})
        cfg.write_text("IgnoreUnknown UseKeychain\n" + cfg.read_text())
        handle.chmod(0o600)
        self.ssh.chmod(0o700)
        self.invoke("doctor")

    def test_requires_terminal_known_role_and_confirmation(self):
        self.invoke("enroll", "daily", ok=False)
        self.invoke("enroll", "../other", ok=False)
        self.invoke("enroll", answers="daily\n\n", ok=False)
        self.assertFalse(self.ssh.exists())
        self.assertFalse((self.home / "args").exists())

    def test_permissions_and_enrollment(self):
        self.ssh.mkdir()
        self.ssh.chmod(0o755)
        config = self.ssh / "config"
        config.write_text("Host *\n")
        self.invoke("enroll", "daily", answers="y\nn\n", ok=False)
        self.assertEqual(self.ssh.stat().st_mode & 0o777, 0o755)
        self.assertFalse((self.home / "args").exists())
        for role, answers in (("daily", "daily\ny\ny\n"), ("spare", "spare\ny\n")):
            self.invoke("enroll", answers=answers)
            self.assertEqual(self.ssh.stat().st_mode & 0o777, 0o700)
            target = self.ssh / ("homelab-" + role)
            self.assertEqual(target.stat().st_mode & 0o777, 0o600)
            self.assertTrue(target.with_suffix(".pub").exists())
            args = (self.home / "args").read_text()
            self.assertIn("-t ed25519-sk -a 64 -O resident -O verify-required", args)
            self.assertIn("-O application=ssh:homelab-" + role + "-", args)
            for flag in ("-N", "-P", "no-touch-required"):
                self.assertNotIn(flag, args)
            self.invoke("enroll", role, answers="y\n", ok=False)
            self.assertEqual((self.home / "args").read_text(), args)
        self.assertEqual(config.read_text(), "Host *\n")
        self.assertEqual(self.invoke("doctor").count("public fingerprint"), 2)
        (self.ssh / "homelab-spare.pub").write_bytes((self.ssh / "homelab-daily.pub").read_bytes())
        self.assertIn("same public key", self.invoke("doctor", ok=False))

    def test_refuse_links_and_partial_pairs(self):
        self.ssh.symlink_to(self.home)
        self.invoke("doctor", ok=False)
        self.invoke("enroll", "spare", answers="y\n", ok=False)
        self.ssh.unlink()
        self.ssh.mkdir(mode=0o700)
        public = self.ssh / "homelab-spare.pub"
        public.symlink_to(self.home / "absent")
        self.invoke("enroll", "spare", answers="y\n", ok=False)
        self.assertTrue(public.is_symlink())
        self.invoke("doctor", ok=False)
        self.assertFalse((self.home / "args").exists())

    def test_cancelled_hardware_and_unencrypted_output(self):
        failure = self.home / "failure"
        failure.touch()
        self.invoke("enroll", "daily", answers="yes\n", ok=False)
        self.assertEqual(list(self.ssh.iterdir()), [])
        failure.unlink()
        (self.home / "empty").touch()
        self.assertIn("passphrase", self.invoke("enroll", "daily", answers="y\n", ok=False))
        self.assertFalse((self.ssh / "homelab-daily").exists())
        self.assertFalse((self.ssh / "homelab-daily.pub").exists())
        self.assertIn("unfinished", self.invoke("doctor", ok=False))
        self.assertIn("unfinished", self.invoke("enroll", "daily", answers="y\n", ok=False))

    def test_never_clobber_a_file_created_during_the_touch(self):
        (self.home / "race").touch()
        self.invoke("enroll", "daily", answers="y\n", ok=False)
        self.assertEqual((self.ssh / "homelab-daily").read_text(), "someone else")
        self.assertFalse((self.ssh / "homelab-daily.pub").exists())


if __name__ == "__main__":
    unittest.main()
