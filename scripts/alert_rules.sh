#!/bin/sh
# Manage the alert rules of the Audit Trail events, in the "Scaleway Logs" data source of
# Cockpit. Run by Terraform (alerts.tf), as the Scaleway provider cannot create alert
# rules: they belong to Loki, which has its own API. Not meant to be run by hand.
#
# Usage: alert_rules.sh set    <namespace URL>          create or replace the group in $RULES
#        alert_rules.sh delete <namespace URL> <group>  succeeds if the group does not exist
#        alert_rules.sh get    <namespace URL> <group>  print the group, in YAML
#
# Environment: SCW_SECRET_KEY, the key Terraform uses, and RULES (JSON) for "set".
# Requires curl.

set -eu

die() {
  echo "$*" >&2
  exit 1
}

action="$1"
url="$2"
[ -n "${SCW_SECRET_KEY:-}" ] || die "SCW_SECRET_KEY is not set: the module needs this environment variable to manage the Audit Trail alerts (see its 'audit_trail_alerts' input)."
command -v curl >/dev/null || die "curl is not installed: the module needs it to manage the Audit Trail alerts (see its 'audit_trail_alerts' input)."

# The key goes through standard input: arguments are visible to other processes. The
# HTTP status is added on a last line.
request() {
  printf 'X-Auth-Token: %s\n' "${SCW_SECRET_KEY}" |
    curl --silent --show-error --max-time 30 --write-out '\n%{http_code}' --header @- "$@"
}

case "${action}" in
  # JSON is valid YAML, the format of the API.
  set) response="$(request --request POST --header 'Content-Type: application/yaml' --data-binary "${RULES}" "${url}")" ;;
  delete) response="$(request --request DELETE "${url}/$3")" ;;
  get) response="$(request "${url}/$3")" ;;
  *) die "Unknown action: ${action}" ;;
esac

status="$(printf '%s\n' "${response}" | tail -n 1)"
body="$(printf '%s\n' "${response}" | sed '$d')"

case "${action} ${status}" in
  "get 200") printf '%s\n' "${body}" ;;
  "set 2"?? | "delete 2"?? | "delete 404") ;;
  *" 401" | *" 403") die "Cockpit refused to ${action} the alert rules (HTTP ${status}): the Terraform application may lack the ObservabilityFullAccess right. Run scripts/bootstrap.sh again to grant it." ;;
  *) die "Could not ${action} the alert rules (HTTP ${status}): ${body}" ;;
esac
