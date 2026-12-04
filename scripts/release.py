"""Build or verify DEV release manifests from successful main CI artifacts."""

import argparse
import base64
import json
import re
import subprocess
import tempfile
import tomllib
from pathlib import Path

from validate_image_reference import COMPONENTS, validate

LEGACY_SPECIALISTS = (
    "sales-analyst",
    "production-analyst",
    "financial-analyst",
    "documentalist",
)
SPECIALISTS = (*LEGACY_SPECIALISTS, "hr-analyst")


def github(*args):
    return subprocess.check_output(["gh", *args], text=True)


def repository(component):
    return "MichalBoczula/reporting-system-" + component


def source_file(component, commit, path):
    encoded = github(
        "api",
        f"repos/{repository(component)}/contents/{path}?ref={commit}",
        "--jq",
        ".content",
    )
    return base64.b64decode(encoded).decode()


def source_pins(images, schema):
    model = dict(
        line.split("=", 1)
        for line in source_file(
            "inference", images["inference"]["commit"], "ops/model.env"
        ).splitlines()
        if line
    )
    specialists = specialist_pins(
        source_file("supervisor", images["supervisor"]["commit"], "uv.lock")
    )
    if schema == 2:
        api_pins = specialist_pins(source_file("api", images["api"]["commit"], "uv.lock"))
        if specialists != api_pins:
            raise ValueError("API and supervisor specialist pins differ")
    return model, specialists


def specialist_pins(lock):
    pins = {}
    for package in tomllib.loads(lock)["package"]:
        name = package["name"].removeprefix("reporting-system-")
        if name in SPECIALISTS:
            url = package["source"]["url"]
            match = re.fullmatch(
                r"https://github\.com/MichalBoczula/reporting-system-"
                + name
                + r"/archive/([a-f0-9]{40})\.zip",
                url,
            )
            if not match:
                raise ValueError(f"Unpinned package: {name}")
            pins[name] = {"version": package["version"], "commit": match[1]}
    return pins


def read_artifact(component, run_id):
    repo = repository(component)
    info = json.loads(
        github(
            "run",
            "view",
            str(run_id),
            "-R",
            repo,
            "--json",
            "headBranch,headSha,event,conclusion,workflowName",
        )
    )
    if (
        info["headBranch"],
        info["event"],
        info["conclusion"],
        info["workflowName"],
    ) != ("main", "push", "success", "CI"):
        raise ValueError(f"{component}: expected successful main push CI")
    with tempfile.TemporaryDirectory() as temp:
        github(
            "run",
            "download",
            str(run_id),
            "-R",
            repo,
            "-n",
            "image-reference-" + info["headSha"],
            "-D",
            temp,
        )
        ref = json.loads((Path(temp) / "image-reference.json").read_text())
    validate(ref, component)
    if ref["commit"] != info["headSha"]:
        raise ValueError(f"{component}: artifact commit mismatch")
    return {**ref, "run": run_id}


def snapshot(runs, schema=2):
    images = {name: read_artifact(name, runs[name]) for name in COMPONENTS}
    model, specialists = source_pins(images, schema)
    manifest = {
        "schema": schema,
        "images": images,
        "model": model,
        "specialists": specialists,
    }
    check(manifest)
    return manifest


def check(manifest):
    if (
        set(manifest) != {"schema", "images", "model", "specialists"}
        or type(manifest["schema"]) is not int
        or manifest["schema"] not in (1, 2)
    ):
        raise ValueError("Invalid manifest schema")
    images = manifest["images"]
    if set(images) != set(COMPONENTS):
        raise ValueError("Four image references required")
    for name, image in images.items():
        if (
            set(image) != {"image", "commit", "run"}
            or type(image["run"]) is not int
            or image["run"] < 1
        ):
            raise ValueError(f"{name}: invalid CI provenance")
        validate({k: image[k] for k in ("image", "commit")}, name)
    model = manifest["model"]
    patterns = {
        "MODEL_REPO": r"[A-Za-z0-9_-]+/[A-Za-z0-9_-]+",
        "MODEL_REV": r"[a-f0-9]{40}",
        "MODEL_FILE": r"[A-Za-z0-9_-]+\.gguf",
        "MODEL_SHA256": r"[a-f0-9]{64}",
        "RUNTIME_IMAGE": r"ghcr\.io/ggml-org/llama\.cpp@sha256:[a-f0-9]{64}",
    }
    if set(model) != set(patterns) or not all(
        re.fullmatch(pattern, model[key]) for key, pattern in patterns.items()
    ):
        raise ValueError("Invalid model or runtime pin")
    pins = manifest["specialists"]
    expected = SPECIALISTS if manifest["schema"] == 2 else LEGACY_SPECIALISTS
    if set(pins) != set(expected) or not all(
        set(p) == {"version", "commit"}
        and re.fullmatch(r"\d+\.\d+\.\d+", p["version"])
        and re.fullmatch(r"[a-f0-9]{40}", p["commit"])
        for p in pins.values()
    ):
        raise ValueError("Invalid specialist pins")


def digests(manifest):
    return {
        name: ref["image"].split("@")[1] for name, ref in manifest["images"].items()
    }


def promote(manifest, registry):
    if not re.fullmatch("[a-z0-9]{5,50}", registry):
        raise ValueError("Expected ACR resource name")
    for component, ref in manifest["images"].items():
        target = f"reporting-system-{component}:git-{ref['commit']}"
        common = [
            "az",
            "acr",
            "repository",
            "show",
            "-n",
            registry,
            "--image",
            target,
            "--query",
            "digest",
            "-o",
            "tsv",
        ]
        existing = subprocess.run(common, capture_output=True, text=True)
        if existing.returncode:
            # Import refuses a conflicting tag. Verify the destination after a concurrent import too.
            attempt = subprocess.run(
                [
                    "az",
                    "acr",
                    "import",
                    "-n",
                    registry,
                    "--source",
                    ref["image"],
                    "--image",
                    target,
                ]
            )
            if (
                attempt.returncode
                and subprocess.run(common, capture_output=True).returncode
            ):
                raise RuntimeError(f"ACR import failed for {component}")
        if (
            subprocess.check_output(common, text=True).strip()
            != digests(manifest)[component]
        ):
            raise ValueError(f"{component}: ACR tag points to a different digest")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    create = commands.add_parser("snapshot")
    for component in COMPONENTS:
        create.add_argument(
            "--" + component, required=True, type=int, help="successful main CI run ID"
        )
    for name in ("validate", "verify", "tfvars", "vm-env", "promote"):
        cmd = commands.add_parser(name)
        cmd.add_argument("manifest", type=Path)
        if name in ("vm-env", "promote"):
            cmd.add_argument("--registry", required=True, help="ACR resource name")
    args = parser.parse_args()
    if args.action == "snapshot":
        result = snapshot({c: getattr(args, c) for c in COMPONENTS})
        print(json.dumps(result, indent=2, sort_keys=True))
        return
    manifest = json.loads(args.manifest.read_text())
    check(manifest)
    if args.action == "verify":
        rebuilt = snapshot({k: v["run"] for k, v in manifest["images"].items()}, manifest["schema"])
        if manifest != rebuilt:
            raise ValueError(
                "Manifest differs from the CI artifacts or their pinned source"
            )
    elif args.action == "tfvars":
        print(
            json.dumps(
                {
                    "workload_digests": {
                        k: v for k, v in digests(manifest).items() if k != "inference"
                    }
                }
            )
        )
    elif args.action == "vm-env":
        if not re.fullmatch("[a-z0-9]{5,50}", args.registry):
            raise ValueError("Expected ACR resource name")
        print(
            f"GATEWAY_IMAGE={args.registry}.azurecr.io/reporting-system-inference@{digests(manifest)['inference']}"
        )
        for k, v in manifest["model"].items():
            print(f"{k}={v}")
    elif args.action == "promote":
        promote(manifest, args.registry)


if __name__ == "__main__":
    main()
