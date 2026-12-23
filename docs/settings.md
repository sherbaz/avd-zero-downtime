# Settings

The settings of an environment are in `config/<environment>.tfvars`. Settings for all environments are in `config/common.tfvars`, and the environment's own file wins. Leave out anything you do not want to change. The defaults are in `terraform/infrastructure/variables.tf`, and `terraform/session-hosts` has the same file.

To plan by hand, use the same script as the pipeline: `./scripts/New-EnvironmentPlan.ps1 -Environment test -Preview`.

## Feature switches

Set these to `true` or `false` under `features`. They are all on in nonprod and production, and all off in test.

| Switch | When off | Needs, when on |
| --- | --- | --- |
| `intune` | Hosts are not enrolled, and the Intune checks are skipped | Intune licences, and Graph permissions granted by the setup script |
| `fslogix` | Profiles are stored on the host and are lost when it is replaced | The Entra ID steps in [Set up nonprod and production](production.md) |
| `private_networking` | The profile share uses a public address, but only the hosts' subnet can reach it | The private endpoint step in the same guide |
| `nat_gateway` | Hosts use Azure's default outbound access | Nothing |
| `zone_redundant` | All hosts and profile storage are in one place | A region with three availability zones |
| `scaling_plan` | Hosts stay on | The power permission, granted by the setup script |
| `monitoring` | No logs, and the log check is skipped | Nothing |
| `single_sign_on` | Users enter their password a second time | The single sign-on step in the same guide |

After you turn `intune` on, run the setup script again to grant the extra permissions.

These checks always run, whatever the switches say: VM extensions, patch level, pending restart, Entra ID join, Defender, required addresses, applications and AVD health.

## Other settings

| Setting | Meaning |
| --- | --- |
| `image.source` | `gallery` for images from the Image build workflow, `marketplace` for a Microsoft image |
| `hosts.vm_size`, `hosts.max_sessions` | Size of a host, and users per host |
| `hosts.disconnected_timeout` | Hours before a disconnected session is signed out |
| `rollout.validation_timeout_minutes` | How long new hosts may take to pass |
| `rollout.canary_watch_minutes` | How long the first new host is watched |
| `rollout.rollback_window_hours` | How long old hosts are kept after they are empty |
| `rollout.warn_every_hours` | How often users on old hosts are reminded |
| `rollout.active_session_limit_hours` | When you are told that old hosts still have users |
| `validation.required_policies` | Intune policies a host must have, by name |
| `validation.applications` | Applications a host must have: `name`, `path`, and optionally `test_command` |
| `enabled` | Whether the pipeline deploys the environment. The setup script turns it on |
| `approvers` | Who approves production: GitHub users, or teams as `organisation/team`. Run the setup script again after a change |
| `scaling.*` | Times when autoscale adds and removes hosts, and the share of hosts that always runs |
| `profiles.*` | Size of the profile share and of one profile |
| `allow_destroy` | Whether the Destroy workflow may delete the environment |

## Secrets

GitHub stores no Azure password. The hosts' local administrator password is in Terraform state and in the environment's Key Vault. State is protected by Entra ID, and each environment has its own container. The identity that plans pull requests can read that state, so let only trusted people push branches.
