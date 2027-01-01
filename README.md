# Terraform / Scaleway

## Purpose

This repository is used to manage the foundation of a Scaleway Organization using terraform: first bootstrapped with a script, then managed by this module.

## Bootstrap

Before Terraform can run, an Organization needs somewhere to store the Terraform state, and an identity for Terraform.
[`scripts/bootstrap.sh`](scripts/bootstrap.sh) creates them: a Project, a state bucket, an IAM application with an IAM policy holding the rights the module needs, and its API key, stored in Secret Manager.
It is idempotent, and can also adopt an existing Organization or repair a broken bootstrap.

```bash
scripts/bootstrap.sh --organization-id <organization-id> --dry-run
scripts/bootstrap.sh --organization-id <organization-id>
```

See the [bootstrap documentation](docs/bootstrap.md) for the resources it manages, its options and the credentials it needs.

## Usage

- Bootstrap the Organization with [`scripts/bootstrap.sh`](#bootstrap), and use the backend configuration and the module inputs it prints.
- Set the [environment variables](#environment-variables) below in the CI running Terraform.
- Set up the [scaleway provider](https://www.terraform.io/docs/providers/scaleway/index.html) in your tf file.
- Include this module in your tf file. Refer to [documentation](https://www.terraform.io/docs/modules/sources.html#generic-git-repository).

```hcl
module "foundation" {
  source  = "scaleway-terraform-modules/foundation/scaleway"
  version = "~> 0.2.0"

  # Only if scripts/bootstrap.sh was run with other values than the defaults:
  # name                   = "tf-foundation"
  # region                 = "fr-par"
  # use_default_project    = false
  # state_retention        = 90
  # audit_trail_to_cockpit = true
}
```

The module works on the Organization set in the provider configuration, and fails at plan time if none is set.
The inputs must match the options used with the bootstrap script: the module finds the bootstrap resources from them, and fails if they do not exist, or if the state bucket or the IAM application were not created by the script (they lack its `owner=foundation-bootscript` tag).

> [!WARNING]
> Keep `name`, `region` and `use_default_project` identical to the options of the bootstrap script, on every run.
> Changing them points the module to other bootstrap resources: it then moves the state bucket policy to the new bucket, and the previous bucket is no longer protected by it.
> To change them, bootstrap again with the new options, migrate the state to the new bucket (`terraform init -migrate-state` with the backend configuration printed by the script), then apply the module with the new inputs, also printed by the script.
> The script refuses to move its secret to another region or Project: changing `region` or `use_default_project` also needs a new `name`.
> It never deletes the previous resources: delete them by hand once they are no longer used.

See the [examples](examples) folder for runnable configurations: [basic](examples/basic/README.md) setup with the default options, and [budget](examples/budget/README.md).

### Environment variables

Terraform uses the API key created by the bootstrap script, stored in the `<name>-ci-key` secret (see [how to retrieve it](docs/bootstrap.md#retrieving-the-api-key)).
The S3 backend and the Scaleway provider read it from different variables, so set both:

| Variable | Used by | Value |
|---|---|---|
| `AWS_ACCESS_KEY_ID` | S3 backend | `access_key` field of the secret |
| `AWS_SECRET_ACCESS_KEY` | S3 backend | `secret_key` field of the secret |
| `SCW_ACCESS_KEY` | Scaleway provider | `access_key` field of the secret |
| `SCW_SECRET_KEY` | Scaleway provider, [Audit Trail alerts](#audit-trail-alerts) | `secret_key` field of the secret |
| `SCW_DEFAULT_ORGANIZATION_ID` | Scaleway provider | ID of the Organization |

The S3 backend ignores the `SCW_*` variables, and the Scaleway provider ignores the `AWS_*` ones.
The provider settings can also come from its arguments or from a `scw` profile instead, except `SCW_SECRET_KEY`, which the Audit Trail alerts need as an environment variable.

> [!IMPORTANT]
> The API key can manage billing, including payment information, read IAM and the Projects of the Organization, manage the Audit Trail and its alerts, and read and change the Terraform state: see the [rights of the Terraform application](docs/bootstrap.md#rights-of-the-terraform-application).
> Only give access to the secret, and to the CI secrets holding the key, to Organization admins.

### Terraform state bucket policy

The module sets a policy on the state bucket, so that only these principals can access the Terraform state:

- the members of the `Administrators` group (users and applications), with full access;
- the Terraform IAM application (`<name>-ci`), with full access to the bucket: its IAM policy, set by the bootstrap script, limits what it can actually do.

All requests must use TLS.

A bucket policy can only restrict access: a request must also be allowed by IAM.
Bucket policies cannot name a group, so the policy lists the group members: after changing the members of `Administrators`, run `terraform apply` to update it.
The plan fails if the group has no users, as only the Organization owner could then reach the state.
The Organization owner can always replace or delete the policy, should access be lost.

### Bootstrap drift

The module only reads the bootstrap resources, but warns on every plan, without stopping it, when one of them has lost a setting of the bootstrap script:

- versioning is not enabled on the state bucket: a corrupted or deleted state could not be restored;
- the secret holding the API key is missing, or no longer protected against deletion;
- the lifecycle rules of the state bucket are missing, or their retention of old state versions differs from the `state_retention` input.

Run `scripts/bootstrap.sh` again to repair them.
The module cannot detect every drift: see [detecting drift](docs/bootstrap.md#detecting-drift) to check the whole bootstrap.

### Budget

With the optional `budget` input, the module sets a monthly spending limit on the Organization, and emails the users of the `Billing Administrators` group when spending reaches thresholds expressed as percentages of that limit (80%, 95% and 100% by default).
Alerts can also be emailed to extra addresses, such as a shared mailbox, and sent to webhooks with the `budget_webhook_urls` input, for example to an alerting system.

See the [budget example](examples/budget/README.md) for the settings, how alerts work, and how to import a budget already created in the Scaleway console.

### Audit Trail in Cockpit

By default, the module forwards the [Audit Trail](https://www.scaleway.com/en/docs/audit-trail/) events of the whole Organization to the Cockpit of the bootstrap Project.
The events can then be queried in Grafana, in the `Scaleway Logs` data source, including the content of the requests: for example, which application a new API key is for.

To disable the forwarding, set the `audit_trail_to_cockpit` input to `false`, and see [the matching option of the bootstrap script](docs/bootstrap.md#audit-trail-forwarding).

> [!WARNING]
> An Organization has a single destination for its Audit Trail events, and the module replaces the one already set, without any mention of it in the plan.
> If the events already go to the Cockpit of another Project, set the input to `false` to keep it.

- Everyone with access to the Cockpit of the bootstrap Project can read the activity of the whole Organization. This is why the input must be `false` with `use_default_project`.
- Cockpit keeps these logs for 7 days by default.
- Setting the input to `false` stops the forwarding, and keeps the events already forwarded.

### Audit Trail alerts

By default, the module also emails the users of the `Administrators` group when, in the forwarded events:

- an API key is created for the Terraform application (`<name>-ci`);
- this application is changed or deleted, or a policy is attached to it;
- the members of the `Administrators` group change.

Alerts usually fire one to three minutes after the event. Cockpit can group several of them in one email.

To disable them, set the `audit_trail_alerts` input to `false`. They are also disabled with `audit_trail_to_cockpit = false`.

The Scaleway provider cannot create alert rules: the module calls the API of Cockpit with `curl`.
Where Terraform runs, it needs `sh`, `curl` and the `SCW_SECRET_KEY` environment variable, even when the provider gets its credentials another way.

Cockpit stores the alert rules in the `Scaleway Logs` data source of the bootstrap Project, in `fr-par`, which only exists once a first log has been received there.
With the state bucket in `fr-par`, it already exists: the logs of the bucket create it.
With the bucket in another region, enabling the alert manager creates it, by recording an Audit Trail event. The `terraform apply` enabling the alerts then pauses for 40 seconds in total: 30 seconds for the forwarding to work, and 10 seconds for Cockpit to create the data source.

If Terraform fails with `no data source found matching the specified criteria`, these pauses were too short. Record another event, for example by creating then deleting an IAM application, and run `terraform apply` again.

- Before removing the module from your configuration, set `audit_trail_alerts` to `false` and apply. Otherwise the alert rules stay in Cockpit.
- The module replaces the alert contacts of the Cockpit of the bootstrap Project. After changing the members of `Administrators`, run `terraform apply` to update them.
- The module warns on every plan if the alert rules were changed or deleted outside Terraform.
- Running `scripts/bootstrap.sh` can trigger an alert, for example when it replaces the API key.

These alerts do not see everything:

- Audit Trail does not record who reads a secret: reading the Terraform API key in Secret Manager triggers no alert.
- Changing the rules of a policy already attached to the application, or adding the application to a group other than `Administrators`, triggers no alert.
- Anyone holding the Terraform API key can disable the alerts.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement_terraform) | >= 1.11 |
| <a name="requirement_local"></a> [local](#requirement_local) | >= 2.6.0 |
| <a name="requirement_scaleway"></a> [scaleway](#requirement_scaleway) | >= 2.96.0 |
| <a name="requirement_time"></a> [time](#requirement_time) | >= 0.9.0 |

## Resources

| Name | Type |
|------|------|
| [scaleway_audit_trail_trail.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/audit_trail_trail) | resource |
| [scaleway_billing_budget.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/billing_budget) | resource |
| [scaleway_billing_budget_alert.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/billing_budget_alert) | resource |
| [scaleway_billing_budget_alert_notification.email](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/billing_budget_alert_notification) | resource |
| [scaleway_billing_budget_alert_notification.webhook](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/billing_budget_alert_notification) | resource |
| [scaleway_cockpit_alert_manager.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/cockpit_alert_manager) | resource |
| [scaleway_object_bucket_policy.tfstate](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/object_bucket_policy) | resource |
| [terraform_data.audit_trail_alert_rules](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [time_sleep.audit_trail_forwarding](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.audit_trail_logs_source](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [local_command.audit_trail_alert_rules](https://registry.terraform.io/providers/hashicorp/local/latest/docs/data-sources/command) | data source |
| [scaleway_account_project.foundation](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/data-sources/account_project) | data source |
| [scaleway_account_projects.organization](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/data-sources/account_projects) | data source |
| [scaleway_cockpit_source.audit_trail](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/data-sources/cockpit_source) | data source |
| [scaleway_iam_application.foundation](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/data-sources/iam_application) | data source |
| [scaleway_iam_group.administrators](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/data-sources/iam_group) | data source |
| [scaleway_iam_group.billing_administrators](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/data-sources/iam_group) | data source |
| [scaleway_iam_user.administrators](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/data-sources/iam_user) | data source |
| [scaleway_iam_user.billing_administrators](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/data-sources/iam_user) | data source |
| [scaleway_object_bucket.tfstate](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/data-sources/object_bucket) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_audit_trail_alerts"></a> [audit_trail_alerts](#input_audit_trail_alerts) | Whether to email the users of the `Administrators` group when an API key is created for the Terraform application, when this application is changed or a policy is attached to it, and when the members of `Administrators` change. Replaces the alert contacts of the Cockpit of the bootstrap Project, if any. Requires `curl` and the `SCW_SECRET_KEY` environment variable where Terraform runs. No effect if `audit_trail_to_cockpit` is `false`. | `bool` | `true` | no |
| <a name="input_audit_trail_to_cockpit"></a> [audit_trail_to_cockpit](#input_audit_trail_to_cockpit) | Whether to forward the Audit Trail events of the whole Organization to the Cockpit of the bootstrap Project. Replaces their current destination, if any. Set to `false` if `scripts/bootstrap.sh` was run with the `--no-audit-trail-to-cockpit` option. Must be `false` with `use_default_project`. | `bool` | `true` | no |
| <a name="input_budget"></a> [budget](#input_budget) | Monthly spending limit of the Organization, in euros (`limit`), and the thresholds at which the members of the `Billing Administrators` group are notified by email (`thresholds`, default `[80, 95, 100]`). Thresholds are percentages of the limit, greater than 0 and up to 100, the range accepted by Scaleway budget alerts, with at least one and at most 10 of them. `additional_emails` (default `[]`) adds email addresses notified along with the group. `enabled` (default `true`) disables the budget without deleting it. The group must have at least one user with an email address, even when the budget is disabled. Leave null to manage no budget. | ```object({ limit = number additional_emails = optional(list(string), []) enabled = optional(bool, true) thresholds = optional(list(number), [80, 95, 100]) })``` | `null` | no |
| <a name="input_budget_webhook_urls"></a> [budget_webhook_urls](#input_budget_webhook_urls) | URLs called by every budget alert, in addition to the emails: Scaleway sends them a JSON POST request with the threshold reached. They must use HTTPS. Sensitive, as the URL is the only protection of a webhook. Requires `budget`. | `list(string)` | `[]` | no |
| <a name="input_name"></a> [name](#input_name) | Name of the bootstrap resources: the `--name` option of `scripts/bootstrap.sh`. | `string` | `"tf-foundation"` | no |
| <a name="input_region"></a> [region](#input_region) | Region of the Terraform state bucket: the region used by `scripts/bootstrap.sh`, e.g. `fr-par`. | `string` | `"fr-par"` | no |
| <a name="input_state_retention"></a> [state_retention](#input_state_retention) | Days during which old versions of the Terraform state are kept after being replaced, or `never`: the `--state-retention` option of `scripts/bootstrap.sh`, `90` when not set. At least `30`. Only checked: the bootstrap script sets it on the state bucket. | `string` | `"90"` | no |
| <a name="input_use_default_project"></a> [use_default_project](#input_use_default_project) | Whether `scripts/bootstrap.sh` was run with the `--use-default-project` option. | `bool` | `false` | no |
<!-- END_TF_DOCS -->

## Authors

Module is maintained with help from [the community](https://github.com/scaleway-terraform-modules/terraform-scaleway-foundation/graphs/contributors).

## License

Mozilla Public License 2.0 Licensed. See [LICENSE](https://github.com/scaleway-terraform-modules/terraform-scaleway-foundation/tree/main/LICENSE) for full details.
