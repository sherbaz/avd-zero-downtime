# Zero-downtime Azure Virtual Desktop

Terraform and GitHub Actions for an Azure Virtual Desktop (AVD) environment whose session hosts are patched every month without signing users out.

Hosts are never patched in place. Each month new hosts, built from a patched image, join the same host pool. They stay closed to users until they pass every check. Then the old hosts stop taking new sign-ins and are deleted once their last user has left.

**Status:** the code passes its offline tests, but it has not been deployed to Azure yet. Prove it in the lab before using it for real users. See [Set up the lab](docs/lab.md).

## Start here

| You want to | Read |
| --- | --- |
| Try it cheaply, without Intune and other extras | [Set up the lab](docs/lab.md) |
| Set up test and production | [Set up test and production](docs/production.md) |
| Patch the hosts, roll back, or deal with a problem | [Monthly patching](docs/patching.md) |
| Switch a feature on or off, or change sizes | [Settings](docs/settings.md) |

## What is where

| Folder | Contents |
| --- | --- |
| `environments/<name>/environment.json` | Settings and feature switches of one environment |
| `environments/<name>/session-hosts.json` | Image version and number of hosts. The only file that changes when you patch |
| `terraform/platform` | Network, profile storage, monitoring |
| `terraform/avd-core` | Host pool, application group, workspace, autoscale |
| `terraform/session-hosts` | The hosts, in two generations called blue and green |
| `terraform/image-gallery` | The gallery that stores patched images |
| `image` | Packer build of the patched image. Add applications in `image/scripts/Install-Applications.ps1` |
| `scripts` | Rollout, checks, draining and clean-up |
| `bootstrap` | One-time setup of Azure and GitHub |

## Workflows

| Workflow | Starts | Does |
| --- | --- | --- |
| Checks | Pull request | Formatting, validation, security scan, tests |
| Infrastructure | Pull request, merge | Plans, then applies platform and AVD core |
| Image build | Day after Patch Tuesday, or by hand | Builds and tests a patched image, proposes it for test |
| Propose rollout | By hand | Opens a pull request that sets a new image version |
| Rollout | Merge of `session-hosts.json` | Adds, checks and opens new hosts, then drains old ones |
| Retire old hosts | Every 4 hours | Warns remaining users, stops empty hosts, proposes their deletion |
| Propose rollback | By hand | Opens a pull request that goes back to the previous hosts |
| Sign out remaining users | By hand | The only workflow that ends sessions |
| Drift check | Nightly | Reports differences between Azure and the code |
| Destroy environment | By hand | Deletes an environment that allows it, such as the lab |

## What protects users

- A Terraform plan that would change or delete a host with users on it is refused before anything happens.
- New hosts register with remote desktop switched off, and are put in drain mode before it is switched on.
- If a new host fails its checks twice, the rollout stops and users stay on the current hosts.
- Old hosts are drained only after every new host is open.
- Autoscale never signs users out, and skips hosts that are being checked or drained.
