# reporting-system-terraform

Azure infrastructure and deployment configuration for the Reporting System. Run Terraform from this directory using the version in `.terraform-version`.

```sh
terraform fmt -check -recursive
terraform init -backend=false -input=false -lockfile=readonly
terraform validate
```

The baseline declares the AzureRM provider. The remote state backend, Azure resources and release workflows are owned by RS-11 and RS-12. PR checks run without Azure credentials.
