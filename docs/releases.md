# DEV releases and rollback

RS-12 supplies release tooling and telemetry. RS-12B is the authorized live deployment, smoke test and rollback drill. RS-13 verifies the complete board reporting workflow.

## Prepare a candidate

Each manifest in releases/dev selects four immutable GHCR images, their source commits and successful main CI run IDs. It also pins the specialist versions and source commits from the selected supervisor lockfile, and the GGUF file, revision, checksum and llama.cpp image from the selected inference source. baseline.json records the successful builds preceding RS-12. New snapshots use schema 2 and require identical five-specialist package pins in the API and worker, including HR. Select successful main builds of the HR-enabled supervisor and API. Historical schema 1 manifests retain their original four pins and verify against their original images. The portal can reuse its recorded build.

With GitHub CLI authenticated for Actions artifact reads across the four repositories, run the commands below. Each run ID belongs to its named component. The tool checks the repository, workflow, event, branch, conclusion and artifact commit before accepting an image. It reads the lockfile and model settings from those exact commits. Keep each reviewed manifest under a new filename; retain previous files for rollback. Archive the source artifacts with the release evidence before their GitHub retention expires.

```bash
candidate=releases/dev/hr-v2.json
python3 scripts/release.py snapshot --api "$API_RUN" --web "$WEB_RUN" \
  --supervisor "$WORKER_RUN" --inference "$GATEWAY_RUN" > "$candidate.tmp" &&
  mv "$candidate.tmp" "$candidate"
python3 scripts/release.py verify "$candidate"
python3 scripts/release.py tfvars "$candidate"
```

## Roll out the reviewed candidate in RS-12B

1. Apply the authorized RS-11 foundation plan and confirm the registry, private endpoint DNS, Atlas connection and per-service MongoDB secrets. Record the deployment repo commit and manifest filename. Verify source artifact provenance before promotion.
2. Run `python3 scripts/release.py promote "$candidate" --registry "$ACR_NAME"` with the deployment identity. Import all four images by digest and verify the destination manifest digest. A retry reuses an existing matching tag. A conflicting tag stops the promotion. The source packages must permit the ACR import service to pull the images.
3. Stage the gateway TLS certificate and key for UID 65532 on the VM. Use its private DNS name and the trust chain installed in the worker. On the provisioned VM, install Docker Engine with Compose and rsyslog. Authenticate Docker to the ACR using the VM managed identity with AcrPull. Use `az login --identity --client-id "$VM_CLIENT_ID"` and `az acr login --name "$ACR_NAME"` as the account running Compose.
4. Render the VM pins and start the gateway with the commands below from the reviewed checkout. Set ENTRA_TENANT_ID, ENTRA_AUDIENCE, PRIVATE_BIND_IP and TLS_DIR from the approved environment. Store weights in a revision-specific directory to preserve the preceding version. The download checks SHA-256 before replacing a file. The runtime has two slots, four threads and no published host port.
5. For tracing, stage the langsmith-api-key secret directly in the private vault and set enable_langsmith to true in DEV inputs. The job receives a reference to this secret. The API and VM receive no LangSmith key. Review the manual Azure DEV plan on main with the selected manifest filename. For the authorized apply, use the same release commit and environment inputs, render the pins to a separate variable file, run Terraform plan with the pins file last, then apply that exact reviewed plan from the trusted deployment environment. The GitHub plan workflow performs a plan only.
6. Run bash scripts/check-dev.sh. With a reader assigned to Reports.Read, verify that both files from a known published smoke edition download and match the stored digests. Save the selected manifest and commit, image digests, execution ID, checksums and redacted telemetry evidence for RS-12B.

```bash
python3 scripts/release.py vm-env "$candidate" --registry "$ACR_NAME" > /tmp/rs-release.env
set -a
source /tmp/rs-release.env
set +a
export MODEL_DIR="/var/lib/reporting/models/$MODEL_REV/$MODEL_SHA256"
bash scripts/fetch-release-model.sh "$MODEL_DIR"
docker compose -p reporting-inference -f releases/compose.gateway.yml up -d --wait
```

## Correlate a reporting run

The API emits its run UUID on acceptance. Each worker execution emits that UUID and its own trace UUID on stdout, and passes the reporting UUID to the authenticated inference request. The gateway writes the UUID and HTTP status to the VM's local5 syslog facility. Azure Monitor Agent forwards informational local5 records to LAW. The optional LangSmith export contains the attempt trace ID, reporting UUID, terminal status and stage durations. Automatic graph tracing is disabled during execution so checkpoint data and node inputs stay out of the trace.

Set the reporting UUID in releases/run-events.kql and run it in the DEV workspace. Use trace_id from a worker row to open the corresponding LangSmith run, or filter metadata by report_run_id. A worker restart creates a new trace ID for the same reporting UUID. Gateway rows occur only when financial findings require inference. A trace_export_failed worker event records exporter failure; the reporting outcome is preserved.

## Roll back

Use the deployment record to select the preceding verified manifest and its release configuration. Retain the old ACR digests and model directory. Pause new run submissions and let active executions finish before changing the worker or gateway. Re-render the previous VM environment, select its model directory, restart the same Compose project, and review and apply the previous ACA pins. Repeat the access, gateway and download checks and record both release IDs. Keep published blobs, run history, secrets and remote Terraform state. A first deployment establishes the first known-good release; a rollback drill requires a second release.
