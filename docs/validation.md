# Add your own validation scripts

A new host opens to users only after it passes every check. You can add checks of your own, in PowerShell or sh. A script that fails keeps the host closed, like any other failed check, and users stay on the current hosts.

## Choose where it runs

| `run_on` | Runs | Language | Use it for |
| --- | --- | --- | --- |
| `host` | On each new host, as SYSTEM | PowerShell (`.ps1`, Windows PowerShell 5.1) | Services, files, registry, licences, and whether the host reaches your servers |
| `runner` | On the GitHub runner, once per new host | PowerShell 7 (`.ps1`) or Bash (`.sh`) | Anything you ask Azure or another service about the host |

Hosts run Windows, which has no sh, so `.sh` scripts run on the runner only.

## Add a script

1. Copy a template to the `validation` folder and rename it:
   - [`Host.ps1`](../validation/templates/Host.ps1) for a host
   - [`Runner.ps1`](../validation/templates/Runner.ps1) or [`runner.sh`](../validation/templates/runner.sh) for the runner
2. Replace the part between "Your check starts here" and "Your check ends here".
3. Add the script to `validation.scripts` in the `config/<environment>.tfvars` file of each environment that should use it:

   ```hcl
   scripts = [
     { name = "Print service", file = "Test-PrintService.ps1", settings = { SERVICE = "Spooler" } },
     { name = "Intranet", file = "test-intranet.sh", run_on = "runner", timeout_minutes = 2, settings = { URL = "https://www.contoso.com" } },
   ]
   ```

4. Open a pull request. Its checks fail if a script is missing or has a syntax error.
5. Merge it. The script runs on the hosts of the next rollout. Hosts that are already open are not checked again.

| Setting | Meaning | Default |
| --- | --- | --- |
| `name` | Name in the report. Each one must be different | |
| `file` | Path inside the `validation` folder | |
| `run_on` | `host` or `runner` | `host` |
| `timeout_minutes` | The script is stopped and fails after this time. 30 at most | 5 |
| `settings` | Values for the script, as environment variables. They differ per environment, so one script works everywhere | none |

## Rules for a script

- `exit 0` passes. Any other exit code or a timeout fails.
- The last line of output is the message in the report, up to 300 characters. If PowerShell stops with an error, the error is the message.
- It starts only after all the standard checks have passed. If it fails, it runs again about every minute until `rollout.validation_timeout_minutes` is over. So it must be safe to repeat and must not change anything.
- Never write passwords or other secrets in a script, in `settings` or in its output. The report and the log are visible to everyone who can see the repository.
- A host script is SYSTEM, not a user, so it cannot see what a signed-in user sees, such as mapped drives.
- A runner script can use `az`, with the rights of the pipeline. Review these scripts as carefully as the rest of the code.

Every script also gets these environment variables: `AVD_ENVIRONMENT`, `AVD_HOST_NAME`, `AVD_HOST_POOL`, `AVD_RESOURCE_GROUP` and `AVD_IMAGE_VERSION`.

## Read the results

The summary of the **Deploy** run has a table with each host, script, result and message. The full results are in the `host-checks` file that is attached to the run. For runner scripts, the job's log has all of their output.
