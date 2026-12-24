# Zero-downtime Azure Virtual Desktop

Terraform and GitHub Actions for an Azure Virtual Desktop (AVD) environment whose session hosts are patched every month without signing users out.

Hosts are never patched in place. Each month new hosts, built from a patched image, join the same host pool. They stay closed to users until they pass every check. Then the old hosts stop taking new sign-ins and are deleted once their last user has left.

**Status:** tested in Azure in December 2026, in a small test environment with one host that was not joined to a directory. Creating, checking, patching, rolling back and deleting hosts worked, and a host that failed its checks stayed closed. Not tested in Azure yet: signing in to a desktop, users staying connected during a rollout, the directory join, and the features that test leaves off, such as Intune, FSLogix and single sign-on. Prove those in test before using it for real users. See [Set up test](docs/test.md).

## Start here

| You want to | Read |
| --- | --- |
| Try it cheaply, without Intune and other extras | [Set up test](docs/test.md) |
| Set up nonprod and production, and the production approval | [Set up nonprod and production](docs/production.md) |
| Patch the hosts, roll back, or deal with a problem | [Monthly patching](docs/patching.md) |
| Add your own checks for new hosts, in PowerShell or sh | [Your own validation scripts](docs/validation.md) |
| Switch a feature on or off, change sizes, add drives | [Settings](docs/settings.md) |
| Use an existing network, resource group or other resource, and choose role assignments | [Use what you already have](docs/existing.md) |

## The pipeline

Every change goes through one workflow, **Deploy**, in this order:

```text
checks > images > test > nonprod > production
                  plan   plan      plan
                  apply  apply     approval
                                   apply
```

- Each environment uses its own `config/<environment>.tfvars`. The pipeline picks the file from the stage it is in.
- An environment starts only after the one before it has succeeded. New hosts must have passed their checks, too.
- Production waits for a required reviewer in GitHub between its plan and its apply. This needs GitHub Enterprise in a private repository. If the plan has changed since the approval, nothing is applied.
- Environments that are off (`enabled = false`) are skipped. A stage without changes applies nothing and needs no approval.
- A pull request runs the checks and shows the plans, and changes nothing.

## What is where

| Folder | Contents |
| --- | --- |
| `config/<environment>.tfvars` | Settings and feature switches of `test`, `nonprod`, `prod` and the shared `images` |
| `config/<environment>.hosts.tfvars.json` | Image version and number of hosts. The only files that change when you patch |
| `config/common.tfvars` | Settings that every environment shares |
| `terraform/infrastructure` | Joins the modules for everything except the hosts |
| `terraform/session-hosts` | The hosts, in two generations called blue and green |
| `terraform/image-gallery` | The gallery that stores patched images |
| `terraform/modules` | One module per component, listed below |
| `image` | Packer build of the patched image. Add applications in `image/scripts/Install-Applications.ps1` |
| `scripts` | Planning, rollout, checks, draining and clean-up |
| `validation` | Your own checks for new hosts, with templates |
| `bootstrap` | One-time setup of Azure and GitHub |

## Modules

Most modules get their resources from [Azure Verified Modules](https://azure.github.io/Azure-Verified-Modules/indexes/terraform/), at a fixed version.

| Module | Source |
| --- | --- |
| `host-pool`, `application-group`, `workspace`, `scaling-plan` | Azure Verified Modules for AVD |
| `network` | Verified modules for the virtual network, security group and NAT gateway |
| `file-storage`, `private-dns-zone` | Verified modules for the storage account, private endpoint and private DNS zone |
| `monitoring` | Verified modules for Log Analytics and the data collection rule |
| `key-vault`, `image-gallery` | Verified modules for Key Vault and Compute Gallery |
| `resource-group`, `role-assignment` | Local code. Each is a single resource |
| `session-host` | Local code. The verified virtual machine module resets tags on every apply, and the rollout uses a tag to mark which hosts are closed |

The verified AVD modules do not support version 5 of the `azurerm` provider yet, so the code uses version 4.

## Other workflows

| Workflow | Starts | Does |
| --- | --- | --- |
| Image build | Day after Patch Tuesday, or by hand | Builds and tests a patched image, then opens a pull request that rolls it out |
| Propose rollout | By hand | Opens a pull request that sets a new image version |
| Retire old hosts | Every 4 hours | Warns remaining users, stops empty hosts, proposes their deletion |
| Propose rollback | By hand | Opens a pull request that goes back to the previous hosts |
| Sign out remaining users | By hand, no approval | The only workflow that ends sessions |
| Drift check | Nightly | Reports differences between Azure and the code |
| Destroy environment | By hand, no approval | Deletes an environment that has `allow_destroy = true`, such as test |

## What protects users

- A Terraform plan that would change or delete a host with users on it is refused before anything happens.
- New hosts register with remote desktop switched off, and are put in drain mode before it is switched on.
- If a new host fails its checks twice, the rollout stops and users stay on the current hosts.
- Old hosts are drained only after every new host is open.
- Autoscale never signs users out, and skips hosts that are being checked or drained.
