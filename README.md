# Reporting System DEV infrastructure

This Terraform root owns the Reporting System Azure resources and Entra applications. The public React portal proxies requests to the internal FastAPI app. The API starts one manual Container Apps job that runs the supervisor and its four specialist packages. The worker accesses versioned reports, classic MongoDB and an HTTPS inference gateway on a private VM.

| Component | DEV configuration |
|---|---|
| Container Apps | Consumption environment on a delegated subnet. HTTPS portal on port 8080, internal API with one replica for its dispatch loop, manual supervisor job with one replica per execution. |
| Inference | Ubuntu 24.04 x86 VM, Standard_F4s_v2, 4 vCPU and 8 GiB. One private NIC, outbound NAT, inbound TCP 8443 from the ACA subnet. The gateway authorizes supervisor calls using Entra. |
| Reports and secrets | Private endpoints and private DNS for the StorageV2 account and Key Vault. Input and output containers have versioning and 30-day soft delete. MongoDB credentials are supplied directly to the vault. |
| Delivery and logs | Workload identities pull digest-pinned images from ACR. Container Apps streams console and system logs to a 30-day Log Analytics workspace. The VM monitor agent collects gateway syslog. RS-12B executes digest promotion, model installation and the release drill. |

The VM selection follows the four-CPU benchmark for Qwen3-4B-Instruct-2507 with two slots. Confirm regional SKU availability and quota before applying. The benchmark ran on a GitHub runner. Production-like Azure latency is a deployment check. [RS-07 evaluation](https://github.com/MichalBoczula/reporting-system-inference/blob/696dc809b77a496c884aec286cdb871fd5fe38a8/docs/evaluation.md)

## Plan and roll out DEV

1. Choose a unique suffix, region, an existing admin SSH public key and a private DNS subdomain you control. The default region is France Central. Ensure the VNet range 10.84.0.0/16 fits your peering plan. Register Microsoft.App, Microsoft.Compute, Microsoft.Network, Microsoft.Storage, Microsoft.KeyVault, Microsoft.OperationalInsights, Microsoft.ContainerRegistry and Microsoft.Insights as needed. Check F-family quota and role-assignment permissions.
2. Bootstrap an independently managed Azure Storage backend with blob versioning and restricted access. Give the planning identity state-container data contributor for the backend lease, read access to existing DEV Azure resources and the directory objects it plans. Use an OIDC federation for the azure-dev-plan GitHub Environment on this repository. Restrict its deployment branches to main. Configure its five Azure/state variables and DEV_TFVARS_JSON as described below. An identity used to apply also needs rights to create the listed Azure resources, scoped RBAC/custom roles, Entra applications, service principals, preauthorization and app-role assignments. Separate those privileges from the plan identity.
3. Review the foundation plan with workload_digests omitted. After explicit deployment approval, apply that reviewed plan from the trusted deployment environment. This phase creates billable resources including the VM, NAT, private endpoints and registry. The VM has no public IP or inbound SSH. Use Azure VM Run Command for administrative operations.
4. Connect an Atlas dedicated cluster, register the endpoint and enable backups using the [MongoDB runbook](docs/mongodb.md). From a VNet-connected provisioning host, set mongodb-api-uri and mongodb-supervisor-uri directly in the new vault. Supply a separate least-privilege database user for each. The job and API each receive access to their own secret. Seed the version-pinned input blobs and manifests with a dedicated ingestion identity.
5. Copy the three tested OCI images into the new ACR under reporting-system-web, reporting-system-api and reporting-system-supervisor. Supply the verified destination manifest digests in workload_digests. Preserve them in subsequent plans. Removing workload_digests after rollout plans removal of the three workloads. Set real board and operator group object IDs. Operators receive both reader and generator roles. Empty group lists do not grant board access.
6. Review the rollout plan and apply only with deployment approval. The portal mounts its public MSAL settings at /usr/share/nginx/html/config.json and uses the API ingress FQDN for its same-origin proxy. The API is the only reporting workload granted the job-start action. Azure allows a principal with job-start permission to override an execution template, so scope this grant to this job and treat the API as a trusted launcher.
7. For the inference release, use the gateway audience, VM and private hostname from terraform output -json dev. Install the pinned model and image on that VM using the [release runbook](docs/releases.md). Bind the TLS gateway to its private NIC on 8443. Use a certificate for that hostname with a chain trusted by the supervisor image, e.g. a publicly trusted certificate issued through DNS validation. The runtime port stays inside the VM. [Gateway configuration](https://github.com/MichalBoczula/reporting-system-inference/tree/696dc809b77a496c884aec286cdb871fd5fe38a8)
8. From the authenticated deployment host run bash scripts/check-dev.sh. It checks the public portal configuration, internal API ingress and anonymous denial, then starts one disposable execution of the deployed supervisor image. The probe checks TLS, gateway readiness, anonymous rejection, authorized model access, Blob reads and MongoDB connectivity. It uses synthetic text and leaves report data untouched. Record its execution name and the successful reader/operator checks with the release.

## CI and state

Pull requests run Terraform 1.13.1 formatting, locked initialization, validation, release-reference tests and verbose mock-provider plans for the foundation and full rollout. CI also checks rejection of mutable image tags. The plans can be reviewed in the terraform job log. No cloud identity is supplied to PRs.

Azure DEV plan is a manual workflow on main. It reads ARM and Microsoft Graph through GitHub OIDC, refreshes the real state and records a resource-action summary. Set AZURE_PLAN_CLIENT_ID, AZURE_TENANT_ID, AZURE_SUBSCRIPTION_ID, TF_STATE_ACCOUNT, TF_STATE_CONTAINER and DEV_TFVARS_JSON as GitHub Environment variables. The JSON accepts suffix, location, ssh_public_key, inference_dns_zone, reader_group_ids, operator_group_ids, atlas_private_link_service_id and workload_digests. The workflow supplies tenant_id and subscription_id from the Azure variables. It keeps the binary plan on the ephemeral runner. The backend must be reachable from the runner. For a private state endpoint, set AZURE_PLAN_RUNNER to the label of a VNet-connected runner.

For local review use the same Terraform version and provider lockfile. To plan against Azure, initialize the configured azurerm backend with your storage account, container and key reporting-system/dev.tfstate and enable Entra data-plane authentication. Use an ignored .tfvars file containing the required inputs. Preserve the plan for an authorized apply in a protected deployment workspace.

```sh
terraform fmt -check -recursive
terraform init -backend=false -input=false -lockfile=readonly
terraform validate
terraform test -verbose
python3 -m unittest discover -s tests -v
```
