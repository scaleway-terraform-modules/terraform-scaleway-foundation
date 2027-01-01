# Testing

The module and the bootstrap script must agree on the bootstrap resources, as described by their [contract](bootstrap.md#contract-with-the-module): their names, their ownership tag and their settings.
No automated test checks them against Scaleway: test by hand on a test Organization any change to the script, or to how the module finds or checks the bootstrap resources, and run this procedure before each release.

The procedure leaves the test Organization as it found it, so it can be run again on the same Organization.

## Requirements

- An Organization used only for tests, already bootstrapped by the script.
- The credentials of an Organization admin, for the script and the `scw` commands.
- A Terraform configuration using the module from the working copy (`source` set to its path), with the backend configuration and the module inputs printed by the script, and the [environment variables](../README.md#environment-variables) of the Terraform API key.

Use the same script options on every run, and the matching module inputs.

## Procedure

1. Check the bootstrap with the script of the working copy:

   ```bash
   scripts/bootstrap.sh --organization-id <organization-id> --dry-run
   ```

   Expected: nothing to create or fix, apart from the changes under test.

2. Apply the script without `--dry-run`, if the previous step listed changes.

   On an Organization bootstrapped by an earlier version, where the Terraform application is a member of `Administrators`: first run `terraform apply` with the working copy, so that the state bucket policy grants the application access to the bucket, then run the script, which removes the membership.
   Step 3 then shows the state bucket policy removing the application from its `Administrators` statement: apply it, which also checks that the application can manage the policy with its own rights.

3. Run `terraform init -upgrade`, then `terraform plan` in the test configuration.

   Expected: no changes, and no warnings.

4. Make the bootstrap drift. Suspend versioning on the state bucket, make it public and delete its lifecycle rules, and remove the protection of the secret:

   ```bash
   scw object bucket update name=<state-bucket> region=<region> enable-versioning=false acl=public-read
   scw object bucket-lifecycle delete <state-bucket> region=<region>
   scw secret secret unprotect secret-id=<secret-id> region=<region>
   ```

   The secret ID is printed by the script, or by `scw secret secret list name=<name>-ci-key region=<region>`.

5. Run `terraform plan` again.

   Expected: no changes, and warnings for the bucket versioning, the lifecycle rules and the secret protection.
   The module does not check the ACL of the bucket: the script repairs it.

6. Run the script again, without `--dry-run`.

   Expected: it enables versioning and sets the private ACL on the bucket, sets its lifecycle rules with the default retention, and protects the secret again.
   The module inputs it prints match the test configuration.

7. Run `terraform plan` a last time.

   Expected: no changes, and no warnings.

8. Change the state retention, then run the script again without the option:

   ```bash
   scripts/bootstrap.sh --organization-id <organization-id> --state-retention never
   scripts/bootstrap.sh --organization-id <organization-id> --dry-run
   ```

   Expected: the first run sets the lifecycle rules without expiration of old versions, and the dry run reports them as they are, with nothing to change.

9. Run `terraform plan`, then again with `state_retention` set to `never` in the test configuration.

   Expected: no changes in both cases, a warning on the retention of old state versions in the first one, and no warnings in the second one.

10. Run the script with `--state-retention` and the retention shown by step 1 to restore it, and restore `state_retention` in the test configuration.

11. Delete the IAM policy of the Terraform application, then run `terraform plan`:

    ```bash
    scw iam policy delete policy-id=<policy-id>
    ```

    The policy ID is printed by the script, or by `scw iam policy list policy-name=<name>-ci`.

    Expected: the plan fails with permission errors, as the application has no other rights.

12. Run the script again, then `terraform plan`.

    Expected: the script creates the policy again, and the plan shows no changes, and no warnings.

13. Disable the forwarding of the Audit Trail events: set `audit_trail_to_cockpit` to `false` in the test configuration, run `terraform apply`, then the script:

    ```bash
    scripts/bootstrap.sh --organization-id <organization-id> --no-audit-trail-to-cockpit
    ```

    Expected: the apply only destroys `scaleway_audit_trail_trail.this[0]`, `scaleway_cockpit_alert_manager.this[0]` and `terraform_data.audit_trail_alert_rules[0]`. The script warns that the application loses the rights, only sets the rules of the policy, and prints `audit_trail_to_cockpit = false` in the module inputs.

14. Run `terraform plan`.

    Expected: no changes, and no warnings.

15. Enable the forwarding again: run the script without the option, restore `audit_trail_to_cockpit` in the test configuration, run `terraform apply`, then `terraform plan`.

    Expected: the script only sets the rules of the policy, the apply only creates the three resources destroyed by step 13, and the plan shows no changes, and no warnings.
    The next events, such as the creation of an IAM application, appear within a few minutes in the `Scaleway Logs` data source of the Cockpit of the bootstrap Project.

16. Trigger the alerts: create an API key for the Terraform application, attach a policy to it, and add an application to the `Administrators` group. Undo each change right after.

    Expected: within a few minutes, the users of the `Administrators` group receive the three alerts by email, possibly grouped in one.
    The same changes on another application or group trigger no alert.

17. Delete the alert rules in Grafana or with the API of Cockpit, then run `terraform plan`.

    Expected: a warning on the alert rules, which explains how to create them again. Do so, then run `terraform plan`: no warnings.

18. Set `audit_trail_alerts` to `false` in the test configuration and run `terraform apply`, then restore it and apply again.

    Expected: the first apply only destroys `scaleway_cockpit_alert_manager.this[0]` and `terraform_data.audit_trail_alert_rules[0]`, and the second one creates them again.
    With the state bucket outside `fr-par`, both steps 13 and 18 also destroy and create two `time_sleep` resources, which pause for 40 seconds in total on creation.
