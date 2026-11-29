import os
import tempfile
import unittest

from nix_builds.job import BuildJobs, DrvsGone, NoBuildJobs
from nix_builds.nix import Nix, NixFailed
from nix_builds.webhook import Push

PUSH = Push("haglobah/ht", "refs/heads/main", "c" * 40, "main")


class FakeRun:
    """Stands in for subprocess.run: answers by the nix subcommand, or by
    the program for the older CLIs (nix-instantiate, nix-store)."""

    def __init__(self, answers):
        self.answers = answers
        self.calls = []

    def __call__(self, argv, env, input=None):
        self.calls.append((argv, env))
        key = argv[1] if argv[0] == "nix" else argv[0]
        answer = self.answers[key]
        if callable(answer):
            answer = answer(argv)
        return answer  # (returncode, stdout, stderr)


ROOTS = os.path.join(tempfile.gettempdir(), "nix-builds-test-gcroots")


def nix(run, readlink=None):
    return Nix(
        run=run,
        readlink=readlink or os.readlink,
        roots_dir=ROOTS,
        system="x86_64-linux",
        cache_store="s3://nix-cache?profile=nix-cache-read",
        cache_credentials="/run/creds",
        ssh_key="/run/key",
        known_hosts="/etc/aule_known_hosts",
        ssh_user="nix-ssh",
        sleep=lambda s: None,
    )


class EvalJobs(unittest.TestCase):
    def test_collects_every_output_of_every_job(self):
        roots = {
            f"{ROOTS}/drv": "/nix/store/b.drv",
            f"{ROOTS}/drv-2": "/nix/store/f.drv",
        }
        run = FakeRun(
            {
                "nix-instantiate": (0, "\n".join(roots) + "\n", ""),
                "nix-store": (0, "/nix/store/b\n/nix/store/f\n/nix/store/f-doc\n", ""),
            }
        )
        result = nix(run, readlink=roots.__getitem__).eval_jobs(PUSH, token="ghs_x")
        self.assertEqual(
            result,
            BuildJobs(
                drvs=["/nix/store/b.drv", "/nix/store/f.drv"],
                outputs=["/nix/store/b", "/nix/store/f", "/nix/store/f-doc"],
            ),
        )
        (argv, env), (query, _) = run.calls
        # The commit is pinned; the token reaches nix through NIX_CONFIG, not argv.
        self.assertIn(
            'builtins.getFlake "github:haglobah/ht/' + "c" * 40 + '"', argv[-1]
        )
        self.assertNotIn("ghs_x", " ".join(argv))
        self.assertIn("access-tokens = github.com=ghs_x", env["NIX_CONFIG"])
        self.assertEqual(query[-2:], ["/nix/store/b.drv", "/nix/store/f.drv"])

    def test_roots_every_derivation_in_a_fresh_directory(self):
        # A garbage collection between the evaluation and the copy to aule
        # must not delete the derivations.
        os.makedirs(ROOTS, exist_ok=True)
        stale = os.path.join(ROOTS, "drv-7")
        open(stale, "w").close()
        run = FakeRun({"nix-instantiate": (0, "", "")})
        with self.assertRaises(NoBuildJobs):
            nix(run).eval_jobs(PUSH, token="t")
        argv, _ = run.calls[0]
        self.assertEqual(argv[1:3], ["--add-root", os.path.join(ROOTS, "drv")])
        self.assertTrue(os.path.isdir(ROOTS))
        self.assertFalse(os.path.exists(stale))

    def test_no_build_jobs(self):
        run = FakeRun({"nix-instantiate": (0, "", "")})
        with self.assertRaises(NoBuildJobs):
            nix(run).eval_jobs(PUSH, token="t")

    def test_eval_error_carries_the_end_of_stderr(self):
        run = FakeRun(
            {"nix-instantiate": (1, "", "lots\nof\nerror: attribute 'x' missing\n")}
        )
        with self.assertRaises(NixFailed) as e:
            nix(run).eval_jobs(PUSH, token="t")
        self.assertIn("attribute 'x' missing", str(e.exception))


class Cache(unittest.TestCase):
    def test_missing_asks_the_cache_per_path_without_negative_caching(self):
        run = FakeRun(
            {"path-info": lambda argv: (0 if argv[-1] == "/nix/store/a" else 1, "", "")}
        )
        self.assertEqual(
            nix(run).missing(["/nix/store/a", "/nix/store/b"]), ["/nix/store/b"]
        )
        argv, env = run.calls[0]
        self.assertIn("s3://nix-cache?profile=nix-cache-read", argv)
        self.assertIn("narinfo-cache-negative-ttl", argv)
        self.assertEqual(env["AWS_SHARED_CREDENTIALS_FILE"], "/run/creds")

    def test_wait_cached_polls_until_present(self):
        seen = {"n": 0}

        def path_info(argv):
            seen["n"] += 1
            return (0 if seen["n"] > 2 else 1, "", "")

        run = FakeRun({"path-info": path_info})
        self.assertEqual(nix(run).wait_cached(["/nix/store/a"], timeout=60), [])

    def test_wait_cached_gives_up_after_the_timeout(self):
        run = FakeRun({"path-info": (1, "", "")})
        n = nix(run)
        n.clock = iter(range(0, 10_000, 30)).__next__
        self.assertEqual(n.wait_cached(["/nix/store/a"], timeout=60), ["/nix/store/a"])


class Build(unittest.TestCase):
    def test_copies_derivations_then_builds_them_remotely(self):
        run = FakeRun({"copy": (0, "", ""), "build": (0, "", "")})
        nix(run).build("1.2.3.4", ["/nix/store/b.drv"])
        (copy, env), (build, _) = run.calls
        self.assertEqual(copy[:4], ["nix", "copy", "--derivation", "--to"])
        self.assertEqual(copy[4], "ssh-ng://nix-ssh@1.2.3.4")
        self.assertIn("--store", build)
        self.assertIn("/nix/store/b.drv^*", build)
        # Host key pinned under the alias; never trust a new key silently.
        self.assertIn("StrictHostKeyChecking=yes", env["NIX_SSHOPTS"])
        self.assertIn("HostKeyAlias=aule", env["NIX_SSHOPTS"])

    def test_a_failed_build_raises(self):
        run = FakeRun(
            {"copy": (0, "", ""), "build": (1, "", "error: builder failed\n")}
        )
        with self.assertRaises(NixFailed):
            nix(run).build("1.2.3.4", ["/nix/store/b.drv"])

    def test_a_derivation_missing_locally_is_drvs_gone(self):
        err = "error: path '/nix/store/b.drv' is not valid\n"
        run = FakeRun({"copy": (1, "", err)})
        with self.assertRaises(DrvsGone):
            nix(run).build("1.2.3.4", ["/nix/store/b.drv"])


if __name__ == "__main__":
    unittest.main()
