"""The nix commands: evaluate buildJobs, ask the cache, build on aule."""

import collections
import os
import shutil
import subprocess
import sys
import time

from .job import BuildJobs, DrvsGone, NoBuildJobs

FEATURES = "experimental-features = nix-command flakes\n"

# Instantiates a pinned commit's buildJobs.<system>, a flat attribute set
# of derivations like a hydraJobs set without nesting. An empty set when the
# flake has none.
EVAL = """
let
  flake = builtins.getFlake "github:{repo}/{sha}";
  system = "{system}";
in
flake.buildJobs.${{system}} or {{ }}
"""


class NixFailed(Exception):
    pass


def run(argv, env, input=None):
    """Runs nix, streams stderr to the journal, keeps its tail for errors."""
    proc = subprocess.Popen(
        argv,
        env={**os.environ, **env},
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    tail = collections.deque(maxlen=40)
    for line in proc.stderr:
        sys.stderr.write(line)
        tail.append(line)
    out = proc.stdout.read()
    return proc.wait(), out, "".join(tail)


class Nix:
    def __init__(
        self,
        system,
        cache_store,
        cache_credentials,
        ssh_key,
        known_hosts,
        roots_dir,
        ssh_user="nix-ssh",
        run=run,
        readlink=os.readlink,
        sleep=time.sleep,
        clock=time.monotonic,
    ):
        self.run = run
        self.readlink = readlink
        self.roots_dir = roots_dir
        self.system = system
        self.cache_store = cache_store
        self.cache_credentials = cache_credentials
        self.ssh_key = ssh_key
        self.known_hosts = known_hosts
        self.ssh_user = ssh_user
        self.sleep = sleep
        self.clock = clock

    def _nix(self, argv, env=None):
        rc, out, err = self.run(["nix", *argv], {"NIX_CONFIG": FEATURES, **(env or {})})
        if rc != 0:
            last = err.strip().splitlines()[-3:]
            raise NixFailed(f"nix {argv[0]} exited {rc}: " + " | ".join(last))
        return out

    def eval_jobs(self, push, token: str) -> BuildJobs:
        """Instantiates the commit's buildJobs, each .drv rooted.

        Nothing else roots a fresh .drv: a garbage collection between the
        evaluation and the copy to aule (orthanc collects whenever its disk
        runs low, min-free) would delete it. nix-instantiate adds the roots
        while it still holds the paths. They live until the next job's
        evaluation replaces them, and keep the derivations' closures (input
        derivations and sources) too.
        """
        expr = EVAL.format(repo=push.repo, sha=push.sha, system=self.system)
        shutil.rmtree(self.roots_dir, ignore_errors=True)
        os.makedirs(self.roots_dir)
        # The token is a nix setting, so it never shows up in argv (ps).
        env = {"NIX_CONFIG": FEATURES + f"access-tokens = github.com={token}\n"}
        rc, out, err = self.run(
            [
                "nix-instantiate",
                "--add-root",
                os.path.join(self.roots_dir, "drv"),
                "--expr",
                expr,
            ],
            env,
        )
        if rc != 0:
            last = err.strip().splitlines()[-3:]
            raise NixFailed(f"nix-instantiate exited {rc}: " + " | ".join(last))
        drvs = [self.readlink(root) for root in out.split()]
        if not drvs:
            raise NoBuildJobs(f"no buildJobs.{self.system} in the flake")
        rc, out, err = self.run(
            ["nix-store", "--query", "--outputs", *drvs], {"NIX_CONFIG": FEATURES}
        )
        if rc != 0:
            last = err.strip().splitlines()[-3:]
            raise NixFailed(f"nix-store --query exited {rc}: " + " | ".join(last))
        return BuildJobs(drvs=drvs, outputs=out.split())

    def _cached(self, path: str) -> bool:
        # A zero negative TTL: a path pushed a minute ago must count.
        rc, _, _ = self.run(
            [
                "nix",
                "path-info",
                "--store",
                self.cache_store,
                "--option",
                "narinfo-cache-negative-ttl",
                "0",
                path,
            ],
            {
                "NIX_CONFIG": FEATURES,
                "AWS_SHARED_CREDENTIALS_FILE": self.cache_credentials,
            },
        )
        return rc == 0

    def missing(self, paths: list) -> list:
        return [p for p in paths if not self._cached(p)]

    def wait_cached(self, paths: list, timeout: float) -> list:
        """Waits for aule's push queue; returns what is still missing."""
        start = self.clock()
        remaining = list(paths)
        while True:
            remaining = self.missing(remaining)
            if not remaining or self.clock() - start >= timeout:
                return remaining
            # Small builds upload in seconds; every poll interval is added
            # to the time until the commit turns green.
            self.sleep(3)

    def build(self, ip: str, drvs: list):
        """Copies the derivations to aule and builds them there.

        aule fetches sources and dependencies itself; outputs stay on aule,
        whose post-build hook signs and pushes them to the cache.
        """
        store = f"ssh-ng://{self.ssh_user}@{ip}"
        env = self._ssh_env()
        try:
            self._nix(["copy", "--derivation", "--to", store, *drvs], env)
        except NixFailed as e:
            # Not the commit's fault: the next poll evaluates it again.
            if "is not valid" in str(e):
                raise DrvsGone(f"derivations collected before the copy: {e}") from e
            raise
        self._nix(
            ["build", "--store", store, "--no-link", "-L", *[f"{d}^*" for d in drvs]],
            env,
        )

    def ping(self, ip: str) -> bool:
        try:
            self._nix(
                ["store", "info", "--store", f"ssh-ng://{self.ssh_user}@{ip}"],
                self._ssh_env(),
            )
            return True
        except NixFailed:
            return False

    def _ssh_env(self):
        # The host key is pinned under the alias `aule`: every server made
        # from the snapshot has the same key, but a new IP. Keepalives
        # notice a server that vanished mid-build within a minute.
        return {
            "NIX_SSHOPTS": " ".join(
                [
                    f"-i {self.ssh_key}",
                    "-o HostKeyAlias=aule",
                    f"-o UserKnownHostsFile={self.known_hosts}",
                    "-o StrictHostKeyChecking=yes",
                    "-o ConnectTimeout=5",
                    "-o ServerAliveInterval=15",
                    "-o ServerAliveCountMax=4",
                ]
            )
        }
