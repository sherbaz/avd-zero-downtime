# Use what you already have

In `config/<environment>.tfvars`, each line under `existing` has a `use` flag:

- `use = false`: the code creates its own.
- `use = true`: the code uses yours, found by `name` or `id`. It never changes or deletes it.

Decide before the first deployment. Switching an item to `true` later would delete the one that the code made, so the pipeline refuses it for the network, the storage, the Key Vault and other resources that hold data.

To find an ID, open the resource in the Azure portal, choose **JSON View**, and copy the resource ID as it is.

## What each one needs

| Item | Give | Make sure that |
| --- | --- | --- |
| `platform_resource_group`, `avd_resource_group` | Name | It is in the environment's subscription. You can give the same group for both |
| `hosts_resource_group` | Name | The same. It may hold other machines: the pipeline only touches hosts of its own host pool |
| `virtual_network` | ID | It is in the same region as the hosts, and can reach the internet addresses that AVD needs |
| `hosts_subnet` | Name | It is in `virtual_network`, is not delegated, and has room for twice the hosts. It keeps its own security group and routes |
| `private_endpoint_subnet` | Name | It is in `virtual_network` |
| `network_security_group`, `nat_gateway`, `route_table` | ID | You let the code create the hosts subnet. They are attached to that subnet |
| `private_dns_zone` | ID | It is `privatelink.file.core.windows.net`, and your network already uses it |
| `log_analytics_workspace` | ID | The pipeline can read its logs |
| `key_vault` | ID | It uses Azure RBAC. If its firewall is on, it lets trusted Microsoft services through |
| `profile_storage`, `shared_storage` | ID | The account and its shares exist, Entra ID Kerberos sign-in is set up, and the hosts can reach it |
| `avd_workspace` | ID | The desktop may appear in it |

With an existing network but no existing subnets, the code adds subnets to your network. Set their address ranges in `network`, inside the range of that network.

A host pool cannot be an existing one. The rollout decides when each host in the pool opens and closes, so the pool must be its own.

The image gallery has the same flags in `config/images.tfvars`. Its names are in `config/common.tfvars`. For the storage of the Terraform state, set the two `use_existing` flags under `state`.

## Resources in another subscription

Resource groups must be in the environment's own subscription. Anything given by ID can be in another one. There, assign these roles yourself, because the setup script works in one subscription:

| Resource | Deploy identity | Plan identity |
| --- | --- | --- |
| Virtual network | Network Contributor | Reader |
| Security group, NAT gateway, route table | Network Contributor | None |
| Private DNS zone | Private DNS Zone Contributor | None |
| Log Analytics workspace | Log Analytics Contributor | Reader |
| Key Vault | Key Vault Contributor | None |
| AVD workspace | Desktop Virtualization Contributor | Reader |

To let the code assign roles there too, also give the deploy identity a role that may do that. Otherwise set `create = false` for `password_readers`, `profile_users` and similar roles on those resources.

## Role assignments

Each line under `role_assignments` is one role:

- `create = false` leaves the role to you.
- `group_ids` lists the Entra groups that get it, by object ID.

| Item | Role | On | Who gets it when `group_ids` is empty |
| --- | --- | --- | --- |
| `desktop_users` | Desktop Virtualization User | Application group | `users_group_object_id` |
| `vm_user_login` | Virtual Machine User Login | Hosts | `users_group_object_id` |
| `profile_users` | Storage File Data SMB Share Contributor | Profile storage | `users_group_object_id` |
| `shared_storage_users` | Storage File Data SMB Share Contributor | Shared storage | `users_group_object_id` |
| `vm_admin_login` | Virtual Machine Administrator Login | Hosts | Nobody |
| `profile_admins` | Storage File Data SMB Share Elevated Contributor | Profile storage | Nobody |
| `shared_storage_admins` | Storage File Data SMB Share Elevated Contributor | Shared storage | Nobody |
| `session_operators` | Desktop Virtualization User Session Operator | Host pool | Nobody |
| `password_readers` | Key Vault Secrets User | Key Vault | Nobody |

The users in `users_object_ids` get the four roles for users too, unless `create` is `false`.

A user needs `desktop_users` and `vm_user_login` to get a desktop, plus `profile_users` when FSLogix is on.

If a role is already assigned to the same group, set `create = false`. Azure refuses the same assignment twice.

In an existing Key Vault, `password_readers` can read **every** secret in that vault, not only the host passwords.

`pipeline_identities` covers the roles that the pipeline itself needs. With `create = false`, the setup script assigns nothing and prints the list for your administrator. If the code must not assign any role at all, set `create = false` everywhere before you run the setup. The pipeline then does not ask for the right to assign roles.
