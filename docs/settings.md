# Settings

The settings of an environment are in `config/<environment>.tfvars`. Settings for all environments are in `config/common.tfvars`, and the environment's own file wins. Leave out anything you do not want to change. The defaults are in `terraform/infrastructure/variables.tf`, and `terraform/session-hosts` has the same file.

To plan by hand, use the same script as the pipeline: `./scripts/New-EnvironmentPlan.ps1 -Environment test -Preview`.

## Feature switches

Set these to `true` or `false` under `features`. In test they are all off. In nonprod and production they are all on, except `shared_storage`.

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
| `shared_storage` | No shared drives | The profile storage steps 1 to 3 in the same guide, for this storage account too |
| `entra_join` | Hosts join no directory, and **users cannot connect**. See below | A directory where hosts may be added as devices |

After you turn `intune` on, run the setup script again to grant the extra permissions.

**Without a directory join.** Azure Virtual Desktop needs joined hosts, so it shows a host that is not joined as `Unavailable`. With `entra_join = false` the pipeline accepts that, and still runs every other check. Use it to test building, checking, replacing and rolling back hosts where you may not add devices to the directory. It cannot test sign-in, or that users keep working during a rollout.

- `intune`, `fslogix`, `single_sign_on` and `shared_storage` must be off too, and production refuses it.
- Choose before the first hosts are created. To change it later, run **Destroy environment** and deploy again. Otherwise, turning it on also joins the hosts that are already there, and the pipeline refuses to turn it off while joined hosts are open.

These checks always run, whatever the switches say: VM extensions, patch level, pending restart, Entra ID join (or no join, when `entra_join` is off), Defender, required addresses, applications and AVD health.

## Other settings

| Setting | Meaning |
| --- | --- |
| `image.source` | `gallery` for images from the Image build workflow, `marketplace` for a Microsoft image |
| `hosts.vm_size`, `hosts.max_sessions` | Size of a host, and users per host |
| `hosts.data_disks` | Extra drives on every host. See below |
| `shared_storage.shares` | Shared drives. See below |
| `users_group_object_id` | The Entra group whose members get a desktop |
| `users_object_ids` | Single users who get a desktop too. Meant for a lab |
| `existing.*`, `role_assignments.*` | See [Use what you already have](existing.md) |
| `hosts.disconnected_timeout` | Hours before a disconnected session is signed out |
| `rollout.validation_timeout_minutes` | How long new hosts may take to pass. Allow at least 30: Windows may ask for up to 3 more restarts, at least 8 minutes apart |
| `rollout.canary_watch_minutes` | How long the first new host is watched |
| `rollout.rollback_window_hours` | How long old hosts are kept after they are empty |
| `rollout.warn_every_hours` | How often users on old hosts are reminded |
| `rollout.active_session_limit_hours` | When you are told that old hosts still have users |
| `validation.required_policies` | Intune policies a host must have, by name |
| `validation.applications` | Applications a host must have: `name`, `path`, and optionally `test_command` |
| `validation.scripts` | Your own checks. See [Add your own validation scripts](validation.md) |
| `enabled` | Whether the pipeline deploys the environment. The setup script turns it on |
| `approvers` | Who approves production: GitHub users, or teams as `organisation/team`. Run the setup script again after a change |
| `scaling.*` | Times when autoscale adds and removes hosts, and the share of hosts that always runs |
| `profiles.*` | Size of the profile share and of one profile |
| `allow_destroy` | Whether the Destroy workflow may delete the environment |

## Extra drives and shared storage

| | `hosts.data_disks` | `shared_storage` |
| --- | --- | --- |
| Where the data is | On a disk of one host | In a storage account outside the hosts |
| Who sees it | Everyone on that host | Everyone, on every host |
| When a host is replaced | **Deleted with the host, so at least every month** | Stays |
| Use it for | Caches and temporary files | Files that people work with |

**Data disks.** Add a line per drive to `hosts.data_disks`:

```hcl
data_disks = [
  { drive_letter = "F", size_gb = 128, label = "Cache" },
  { drive_letter = "G", size_gb = 256, type = "StandardSSD_LRS", label = "Scratch" },
]
```

**Shared storage.** Set `shared_storage = true` under `features`, and name the shares in the `shared_storage` block. New hosts connect each share as a drive when a user signs in. Every member of the users group can read and change the files, unless you set folder permissions on the share. Deleted shares can be restored for 14 days, but there is no backup.

Drive letters go from F to Z, and each one can be used once. Azure limits the number of data disks by VM size.

A change to disks, shares, VM size or subnet applies to new hosts only. Hosts that are already there stay as they are, so run **Propose rollout** afterwards.

## Host administrator passwords

Each host has its own local administrator password. It is stored in the environment's Key Vault before the host is created, as `<host name>-admin-password`. When the host is deleted, the secret gets a new, disabled version without the password.

To let a group read the passwords, add it to `password_readers` under `role_assignments`. The user name is in `hosts.admin_username`, and is `avdlocaladmin` by default.

## Secrets

GitHub stores no Azure password. Terraform state also contains the hosts' administrator passwords. State is protected by Entra ID, and each environment has its own container. The identity that plans pull requests can read that state, so let only trusted people push branches.

## Keep IDs out of a public repository

The tenant, subscription and client IDs are not passwords, but they show whose Azure you use. In a public repository, run the setup script with `-HideIds`:

- The IDs go to `config/<environment>.private.tfvars` on your computer. Git ignores that file. `config/<environment>.tfvars` keeps `CHANGE-ME`.
- The script stores the file as the secret `AVD_PRIVATE_SETTINGS` in the GitHub environments, and the pipeline reads it from there.
- The logs, run summaries and check reports show `***` instead. That also covers the names of the Key Vault and storage accounts, because Azure tells anyone who asks which tenant those belong to.

Every other setting may be in the private file too, such as `users_object_ids` or the IDs under `existing`. A setting there replaces the whole setting of the same name in the other file. After a change, run the setup script again to update the secret. Before you add your own output to a script, use `Write-Summary` or `Hide-PrivateText`.

Use `-HideIds` from the first run. IDs that were pushed once stay in the Git history. Resource names, host names, network ranges and your GitHub name remain visible.
