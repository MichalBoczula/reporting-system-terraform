"""Validate the image-reference artifact emitted by reporting CI."""

import argparse
import json
import re
from pathlib import Path

COMPONENTS = ("api", "inference", "supervisor", "web")


def validate(reference, component):
    if component not in COMPONENTS:
        raise ValueError(f"Unknown image component: {component}")
    image = rf"ghcr\.io/michalboczula/reporting-system-{component}@sha256:[0-9a-f]{{64}}"
    if not isinstance(reference, dict) or set(reference) != {"image", "commit"}:
        raise ValueError("Expected image and commit fields")
    if not isinstance(reference["image"], str) or not re.fullmatch(image, reference["image"]):
        raise ValueError("Expected the component's GHCR image pinned by SHA-256")
    if not isinstance(reference["commit"], str) or not re.fullmatch(r"[0-9a-f]{40}", reference["commit"]):
        raise ValueError("Expected a full source commit SHA")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("component", choices=COMPONENTS)
    parser.add_argument("artifact", type=Path)
    args = parser.parse_args()
    validate(json.loads(args.artifact.read_text()), args.component)
