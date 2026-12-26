# Forwarding of the Audit Trail events of the Organization to the Cockpit of the bootstrap
# Project, where they can be queried and used by alerts.

# An Organization has a single trail: this resource replaces a destination set elsewhere,
# and destroying it only stops the forwarding.
resource "scaleway_audit_trail_trail" "this" {
  count = var.audit_trail_to_cockpit ? 1 : 0

  organization_id = local.organization_id

  # Only selects the API endpoint: the trail covers the whole Organization. Audit Trail is
  # not available in every region, so var.region cannot be used.
  region = "fr-par"

  cockpit = {
    target_project_id = local.project_id
  }
}
