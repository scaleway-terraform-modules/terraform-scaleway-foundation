# Basic

Minimal setup on an Organization bootstrapped with the default options of `scripts/bootstrap.sh` (name `tf-foundation`, region `fr-par`, dedicated Project).

## Usage

1. Run `scripts/bootstrap.sh` on the Organization.
2. Add the backend configuration printed by the script to this example (for instance in a `backend.tf` file).
3. Configure the [scaleway provider](https://www.terraform.io/docs/providers/scaleway/index.html) with the API key stored in the `tf-foundation-ci-key` secret, and the Organization ID (for instance with the `SCW_DEFAULT_ORGANIZATION_ID` environment variable).
   Set the secret key in the `SCW_SECRET_KEY` environment variable, even if the provider gets it another way: the [Audit Trail alerts](../../README.md#audit-trail-alerts) need it.
4. Make sure `curl` is installed where Terraform runs: these alerts need it too.

Then:

```sh
terraform init
terraform apply
```

The plan fails if the state bucket or the IAM application found by the module were not created by the script: check that the inputs match its options.

By default, the module emails the users of the `Administrators` group on [security events](../../README.md#audit-trail-alerts), such as the creation of an API key for Terraform.
To disable these alerts, set `audit_trail_alerts = false` in the module: `SCW_SECRET_KEY` and `curl` are then no longer required.
