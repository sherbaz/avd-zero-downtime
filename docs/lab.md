# Set up the lab

The lab has one small host and leaves out Intune, FSLogix, private networking, the NAT gateway, zones, autoscale, monitoring and single sign-on. It uses a Windows image from the Azure Marketplace, so you do not need to build one.

## You need

- An Azure subscription where you are Owner, with quota for 4 vCPUs of `Standard_D2as_v5` (two hosts exist during a rollout).
- A Microsoft Entra group with your test user in it, and a licence that covers Windows 11 multi-session.
- A GitHub repository. GitHub environments in private repositories need a paid GitHub plan.
- On your computer: [PowerShell 7](https://learn.microsoft.com/powershell/), [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli), [GitHub CLI](https://cli.github.com/) and Git.

## Steps

1. Push this folder to your repository's `main` branch. The workflows stay idle until the setup in step 4 creates the `AVD_ENVIRONMENTS` variable.
2. In `environments/lab/environment.json`, set `location` and put the object ID of your Entra group in `users_group_object_id`.
3. Check that the image exists in your region. If the list is empty, pick another `sku` and change it in `environment.json`.

   ```powershell
   az vm image list --all --location australiaeast --publisher MicrosoftWindowsDesktop --offer windows-11 --sku win11-25h2-avd --output table
   ```

4. Sign in with `az login` and `gh auth login`, then run the one-time setup:

   ```powershell
   ./bootstrap/Initialize-Environment.ps1 -Environment lab -Repository <owner>/<repository> -SubscriptionId <id>
   ```

5. In GitHub, open Settings > Actions > General and allow GitHub Actions to create pull requests.
6. Commit the change that the script made to `environment.json`, and push it. The Infrastructure workflow starts. If it does not, run it by hand.
7. Run **Propose rollout** for `lab` with version `latest`, then merge the pull request it opens. The Rollout workflow creates, checks and opens the host.
8. Sign in at <https://windows.cloud.microsoft> as your test user.

## Prove the zero-downtime part

The offline tests cannot show how AVD itself behaves, so do these once:

1. **A new host stays closed.** Set an older marketplace version first, then roll out `latest`. While the new host is being created, keep signing in with a second test user. That user must never land on the new host before the workflow reports that it is open.
2. **A user is not cut off.** Stay signed in on the old host during the rollout. Your session must keep working. Disconnect and connect again, and note whether you return to the same session.
3. **A bad host never opens.** Add an application that does not exist to `validation.applications`, then roll out again. The rollout must stop and the current host must keep working.
4. **Rollback works.** Run **Propose rollback** and merge it before the old host is deleted.

If the first test fails, stop and do not go on to production. It relies on AVD marking a host with remote desktop switched off as unavailable, which Microsoft does not state directly.

To test a second rollout, wait until the old host is gone. The lab's rollback window is 1 hour, and you can run **Retire old hosts** by hand.

## Add features one at a time

Switch features on in `environments/lab/environment.json`, one per pull request. [Settings](settings.md) lists what each one needs. Existing hosts are not changed, so roll out new hosts afterwards.

## Clean up

Run **Destroy environment** for `lab`. The state storage and the pipeline identities stay, so you can deploy again.
