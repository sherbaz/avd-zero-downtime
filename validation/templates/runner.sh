#!/usr/bin/env bash
# TEMPLATE: a check that runs ON THE GITHUB RUNNER, in Bash, once for each new session host.
# Copy it to the validation folder, give it a clear name, and add it to validation.scripts in config/<environment>.tfvars:
#
#   { name = "Intranet", file = "test-intranet.sh", run_on = "runner", settings = { URL = "https://www.contoso.com" } },
#
# - "exit 0" passes. Any other exit code or a timeout keeps the host closed to users.
# - The last line you write is the message in the report. The log can be public, so never write secrets.
# - A failed script is run again about every minute until time runs out, so it must be safe to repeat.
# - "az" is signed in as the pipeline, which may change things in the subscription. Only read.
# - A runner from GitHub cannot reach the private address of a host. Use a host script for that.
set -euo pipefail

# Always there: AVD_ENVIRONMENT, AVD_HOST_NAME, AVD_HOST_POOL, AVD_RESOURCE_GROUP and AVD_IMAGE_VERSION.
# Every entry under "settings" is there too, by its own name.

# --- Your check starts here -------------------------------------------------------------------
if ! curl --fail --silent --show-error --max-time 20 --output /dev/null "$URL"; then
  echo "$URL does not answer."
  exit 1
fi
# --- Your check ends here ---------------------------------------------------------------------

echo "$URL answers."
exit 0
