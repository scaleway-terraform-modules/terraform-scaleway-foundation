# Alerts on the Audit Trail events forwarded to Cockpit (see audit_trail.tf), emailed to
# the users of the Administrators group.
#
# The Scaleway provider manages the contacts, but not the alert rules: they belong to
# Loki, the log storage of Cockpit. scripts/alert_rules.sh manages them through its API.

locals {
  audit_trail_alerts = var.audit_trail_alerts && var.audit_trail_to_cockpit

  # IAM events are recorded in fr-par, whatever var.region is.
  audit_trail_region = "fr-par"

  # The alert rules are stored in the "Scaleway Logs" data source of this region, which
  # Cockpit only creates with the first log received there. With the state bucket in the same
  # region, the logs of the bucket already did. Otherwise, the event recorded when the alert
  # manager is enabled does.
  audit_trail_first_event = local.audit_trail_alerts && var.region != local.audit_trail_region

  # Applications of the group have no email: only users are notified. Membership
  # changes are applied on the next terraform apply.
  administrators_emails = sort(distinct([
    for user in data.scaleway_iam_user.administrators : user.email
    if user.email != null && user.email != ""
  ]))

  # Successful IAM requests only. The 10 minutes leave Cockpit enough time to group the
  # alerts of several events in an email before they end.
  audit_trail_alert_expression = "sum(count_over_time({resource_type=\"audit_trail_event\", product_name=\"iam\"} | json method=\"methodName\", status=\"statusCode\", target=\"requestBody.%s\" | status < 300 | method=~\"%s\" | target=\"%s\" [10m])) > 0"

  audit_trail_alert_rules = {
    name     = "audit-trail"
    interval = "1m"
    rules = [
      {
        alert = "FoundationApiKeyCreated"
        expr = format(local.audit_trail_alert_expression,
          "application_id",
          "CreateAPIKey",
          data.scaleway_iam_application.foundation.id,
        )
        labels      = { severity = "critical" }
        annotations = { summary = "An API key was created for the Terraform application '${data.scaleway_iam_application.foundation.name}'." }
      },
      {
        alert = "FoundationApplicationChanged"
        expr = format(local.audit_trail_alert_expression,
          "application_id",
          "UpdateApplication|DeleteApplication|CreatePolicy|UpdatePolicy",
          data.scaleway_iam_application.foundation.id,
        )
        labels      = { severity = "critical" }
        annotations = { summary = "The Terraform application '${data.scaleway_iam_application.foundation.name}' was changed or deleted, or a policy was attached to it." }
      },
      {
        alert = "AdministratorsChanged"
        expr = format(local.audit_trail_alert_expression,
          "group_id",
          "AddGroupMembers?|RemoveGroupMember|SetGroupMembers",
          data.scaleway_iam_group.administrators.id,
        )
        labels      = { severity = "critical" }
        annotations = { summary = "The members of the '${data.scaleway_iam_group.administrators.name}' group changed." }
      },
    ]
  }
}

data "scaleway_iam_user" "administrators" {
  for_each = local.audit_trail_alerts ? toset(data.scaleway_iam_group.administrators.user_ids) : toset([])

  user_id = each.value
}

# Events recorded right after the forwarding is enabled are lost: wait before recording the
# first one.
resource "time_sleep" "audit_trail_forwarding" {
  count = local.audit_trail_first_event ? 1 : 0

  create_duration = "30s"
  triggers        = { project_id = local.project_id }

  depends_on = [scaleway_audit_trail_trail.this]
}

# A Project has a single alert manager: this resource replaces the contacts set elsewhere.
# Enabling it also records an Audit Trail event (see local.audit_trail_first_event).
resource "scaleway_cockpit_alert_manager" "this" {
  count = local.audit_trail_alerts ? 1 : 0

  project_id = local.project_id
  region     = local.audit_trail_region

  dynamic "contact_points" {
    for_each = local.administrators_emails

    content {
      email = contact_points.value
    }
  }

  lifecycle {
    precondition {
      condition     = length(local.administrators_emails) > 0
      error_message = "No email address found for the members of the `Administrators` group: the Audit Trail alerts would reach nobody. Add users to the group, or set 'audit_trail_alerts' to false."
    }
  }

  depends_on = [time_sleep.audit_trail_forwarding]
}

# Lets Cockpit create the data source below.
resource "time_sleep" "audit_trail_logs_source" {
  count = local.audit_trail_first_event ? 1 : 0

  create_duration = "10s"
  triggers        = { project_id = local.project_id }

  depends_on = [scaleway_cockpit_alert_manager.this]
}

data "scaleway_cockpit_source" "audit_trail" {
  count = local.audit_trail_alerts ? 1 : 0

  project_id = local.project_id
  region     = local.audit_trail_region
  type       = "logs"
  origin     = "scaleway"

  # Read during the apply when the data source may not exist yet.
  depends_on = [time_sleep.audit_trail_logs_source]
}

# Any change replaces this resource, which deletes the rules, then creates them again.
resource "terraform_data" "audit_trail_alert_rules" {
  count = local.audit_trail_alerts ? 1 : 0

  # Kept in the state, as deleting the rules can only use the attributes of this resource.
  input = {
    url   = "${data.scaleway_cockpit_source.audit_trail[0].url}/loki/api/v1/rules/${var.name}"
    group = local.audit_trail_alert_rules.name
    rules = jsonencode(local.audit_trail_alert_rules)
  }

  triggers_replace = [
    data.scaleway_cockpit_source.audit_trail[0].url,
    var.name,
    local.audit_trail_alert_rules,
  ]

  provisioner "local-exec" {
    command = "sh \"$SCRIPT\" set \"$URL\""

    environment = {
      SCRIPT = "${path.module}/scripts/alert_rules.sh"
      URL    = self.input.url
      RULES  = self.input.rules
    }
  }

  provisioner "local-exec" {
    when    = destroy
    command = "sh \"$SCRIPT\" delete \"$URL\" \"$GROUP\""

    environment = {
      SCRIPT = "${path.module}/scripts/alert_rules.sh"
      URL    = self.input.url
      GROUP  = self.input.group
    }
  }
}

# Terraform does not know when the rules are changed or deleted outside of it: read them
# on every plan. A failure is reported by the check below, without stopping the plan.
data "local_command" "audit_trail_alert_rules" {
  count = local.audit_trail_alerts ? 1 : 0

  command                  = "sh"
  arguments                = ["${path.module}/scripts/alert_rules.sh", "get", terraform_data.audit_trail_alert_rules[0].output.url, terraform_data.audit_trail_alert_rules[0].output.group]
  allow_non_zero_exit_code = true
}

check "audit_trail_alert_rules" {
  assert {
    condition = !local.audit_trail_alerts || try(
      jsonencode(yamldecode(data.local_command.audit_trail_alert_rules[0].stdout)) == terraform_data.audit_trail_alert_rules[0].output.rules,
      false
    )
    error_message = "The Audit Trail alert rules in Cockpit are missing, were changed outside Terraform, or could not be read: security events may not be notified. To create them again, run `terraform apply` with the `-replace` option on the `terraform_data.audit_trail_alert_rules[0]` resource of this module. ${try(coalesce(data.local_command.audit_trail_alert_rules[0].stderr), "")}"
  }
}
