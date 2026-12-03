"""One-shot private DEV connectivity probe. Run inside the deployed supervisor job."""

import json
import os
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from azure.identity import ManagedIdentityCredential
from azure.storage.blob import ContainerClient
from pymongo import MongoClient
from reporting_system_supervisor.cli import inference_selector


def main():
    gateway = os.environ["INFERENCE_URL"]
    with urlopen(gateway + "/ready", timeout=10) as response:
        if not json.load(response).get("ready"):
            raise RuntimeError("The inference runtime is not ready")

    try:
        urlopen(Request(gateway + "/v1/findings/select", data=b"{}"), timeout=10)
    except HTTPError as exc:
        if exc.code != 401:
            raise RuntimeError(f"Unexpected anonymous gateway status {exc.code}") from None
    else:
        raise RuntimeError("Gateway accepted anonymous inference")

    with ManagedIdentityCredential(client_id=os.environ["AZURE_CLIENT_ID"]) as identity:
        for environment_key in ["INPUT_CONTAINER_URL", "OUTPUT_CONTAINER_URL"]:
            with ContainerClient.from_container_url(os.environ[environment_key], credential=identity) as blobs:
                blobs.get_container_properties()
        select = inference_selector(gateway, os.environ["INFERENCE_SCOPE"], identity)
        # Both outcomes are valid evidence of a role-authorized call. RS-07 owns model accuracy.
        result = select("When does the office open?", ["The office opens at 9 am."])
        if result not in ({"index": 0, "finding": None}, {"index": 1, "finding": "The office opens at 9 am."}):
            raise RuntimeError("Unexpected gateway response")

    with MongoClient(os.environ["MONGODB_URI"], serverSelectionTimeoutMS=8000) as mongo:
        hello = mongo.admin.command("hello")
        if not (hello.get("setName") or hello.get("msg") == "isdbgrid"):
            raise RuntimeError("MongoDB needs a transaction-capable topology")
        mongo[os.environ["MONGODB_DATABASE"]].report_runs.find_one({}, {"_id": 1})
    print("Private DEV checks passed: gateway TLS, anonymous denial, worker role, Blob containers, MongoDB.")


if __name__ == "__main__":
    main()
