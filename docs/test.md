# Set up test

Test is the first environment to get every change. It starts as a small lab: one small host, without Intune, FSLogix, private networking, the NAT gateway, zones, autoscale, monitoring, single sign-on and the directory join. It uses a Windows image from the Azure Marketplace, so you do not need to build one. Nonprod and production stay off until you set them up.

## You need

- An Azure subscription where you are Owner, with quota for 4 vCPUs of `Standard_B2as_v2` (two hosts exist during a rollout). To use another size, change `hosts.vm_size` in `config/test.tfvars`.
- A Microsoft Entra group with your test user in it, or only the test user if you cannot create a group. To sign in to the desktop, the user needs a licence that covers Windows 11 multi-session.
- A GitHub repository where you are an administrator. The secrets of GitHub environments need a paid plan in a private repository, and the production approval needs GitHub Enterprise.
- On your computer: [PowerShell 7](https://learn.microsoft.com/powershell/), [Terraform](https://developer.hashicorp.com/terraform/install) 1.17, [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli), [GitHub CLI](https://cli.github.com/) and Git.

## Steps

1. Push this folder to your repository's `main` branch. The pipeline runs its checks and skips every environment, because they are all off.
2. Set `location` in `config/common.tfvars`, and put the object ID of your Entra group in `users_group_object_id` in `config/test.tfvars`. Without a group, put the object ID of the user in `users_object_ids` instead.
   Test starts with `entra_join = false`, so its hosts stay outside your directory and nobody can sign in to a desktop. For step 8 and the first two zero-downtime tests, set it to `true` before the first host is created. The hosts then appear as devices in the directory. See [Settings](settings.md#feature-switches).
   To use a network or resource group that you already have, fill in `existing` too. See [Use what you already have](existing.md).
3. Check that the image exists in your region. If the list is empty, pick another `sku` and change it in `config/test.tfvars`.

   ```powershell
   az vm image list --all --location australiaeast --publisher MicrosoftWindowsDesktop --offer windows-11 --sku win11-25h2-avd --output table
   ```

4. Sign in with `az login` and `gh auth login`, then run the one-time setup. It fills in `config/test.tfvars` and switches test on.

   ```powershell
   ./bootstrap/Initialize-Environment.ps1 -Environment test -Repository <owner>/<repository> -SubscriptionId <id>
   ```

   In a public repository, add `-HideIds`. See [Keep IDs out of a public repository](settings.md#keep-ids-out-of-a-public-repository).

5. In GitHub, open Settings > Actions > General and allow GitHub Actions to create pull requests.
6. Commit the changes in `config`, and push them. The **Deploy** workflow creates everything except the hosts.
7. Run **Propose rollout** with version `latest`, then merge the pull request it opens. **Deploy** creates, checks and opens the host.
8. With `entra_join = true`, sign in at <https://windows.cloud.microsoft> as your test user.

## Prove the zero-downtime part

The offline tests cannot show how AVD itself behaves, so do these once. The first two need `entra_join = true`:

1. **A new host stays closed.** Set an older marketplace version first, then roll out `latest`. While the new host is being created, keep signing in with a second test user. That user must never land on the new host before the workflow reports that it is open.
2. **A user is not cut off.** Stay signed in on the old host during the rollout. Your session must keep working. Disconnect and connect again, and note whether you return to the same session.
3. **A bad host never opens.** Add an application that does not exist to `validation.applications` in `config/test.tfvars`, then roll out again. The rollout must stop and the current host must keep working.
4. **Rollback works.** Run **Propose rollback** and merge it before the old host is deleted.

If the first test fails, stop and do not go on to nonprod or production. It relies on AVD marking a host with remote desktop switched off as unavailable, which Microsoft does not state directly.

To test a second rollout, wait until the old host is gone. Test's rollback window is 1 hour, and you can run **Retire old hosts** by hand.

Also try the approval before production has users. [Step 5 of the production guide](production.md) explains it.

## Add features one at a time

Switch features on in `config/test.tfvars`, one per pull request. [Settings](settings.md) lists what each one needs. Existing hosts are not changed, so roll out new hosts afterwards.

## Clean up

Run **Destroy environment** for `test`. The state storage and the pipeline identities stay, so you can deploy again.
