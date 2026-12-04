import copy
import json
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import release


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        self.manifest = json.loads(Path("releases/dev/baseline.json").read_text())

    def test_pins_are_component_specific_and_immutable(self):
        release.check(self.manifest)
        for key, value in (
            ("MODEL_REV", "main"),
            ("MODEL_FILE", "../model.gguf"),
            ("RUNTIME_IMAGE", "latest"),
        ):
            with self.subTest(key=key), self.assertRaises(ValueError):
                release.check(
                    {**self.manifest, "model": {**self.manifest["model"], key: value}}
                )
        modified = copy.deepcopy(self.manifest)
        modified["images"]["api"] = modified["images"]["web"]
        with self.assertRaises(ValueError):
            release.check(modified)

    def test_rejects_non_main_ci_before_downloading(self):
        with (
            patch.object(
                release,
                "github",
                return_value=json.dumps(
                    {
                        "headBranch": "feature",
                        "event": "pull_request",
                        "workflowName": "CI",
                        "conclusion": "success",
                    }
                ),
            ) as gh,
            self.assertRaises(ValueError),
        ):
            release.read_artifact("api", 1)
        self.assertEqual(gh.call_count, 1)

    def test_existing_mismatched_destination_is_rejected(self):
        with (
            patch.object(
                subprocess, "run", return_value=subprocess.CompletedProcess([], 0)
            ) as run,
            patch.object(subprocess, "check_output", return_value="sha256:wrong"),
            self.assertRaises(ValueError),
        ):
            release.promote(self.manifest, "registrytest")
        self.assertNotIn("import", run.call_args.args[0])

    def test_hr_releases_require_five_pins_and_preserve_legacy(self):
        manifest = copy.deepcopy(self.manifest)
        manifest["schema"] = 2
        with self.assertRaisesRegex(ValueError, "specialist"):
            release.check(manifest)
        manifest["specialists"]["hr-analyst"] = {"version": "0.1.0", "commit": "f" * 40}
        release.check(manifest)
        with self.assertRaisesRegex(ValueError, "specialist"):
            release.check({**manifest, "schema": 1})

    def test_snapshot_rejects_mismatched_api_and_worker_specialists(self):
        def lock(commit):
            return ('[[package]]\nname = "reporting-system-hr-analyst"\nversion = "0.1.0"\n'
                    f'source = {{url = "https://github.com/MichalBoczula/reporting-system-hr-analyst/archive/{commit}.zip"}}')
        with patch.object(release, "source_file", side_effect=["MODEL_REV=abc", lock("a"*40), lock("b"*40)]):
            with self.assertRaisesRegex(ValueError, "API and supervisor"):
                release.source_pins(self.manifest["images"], 2)

    def test_prior_manifest_renders_its_own_digests(self):
        path = "releases/dev/baseline.json"
        output = subprocess.check_output(
            [sys.executable, "scripts/release.py", "tfvars", path], text=True
        )
        for key, value in json.loads(output)["workload_digests"].items():
            self.assertEqual(value, self.manifest["images"][key]["image"].split("@")[1])
