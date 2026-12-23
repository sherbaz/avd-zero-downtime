# Set up nonprod and production

Do this after test has passed. Nonprod and production have every feature on, and use images that you build.

## 1. One-time setup

1. Fill in `config/images.tfvars`, `config/nonprod.tfvars` and `config/prod.tfvars`: network ranges, and the object ID of the Entra group whose members get a desktop. To use a network, resource group or other resource that you already have, see [Use what you already have](existing.md). In `config/prod.tfvars`, also list who approves production in `approvers`, as GitHub users (`"alex"`) or teams (`"contoso/avd-approvers"`). They need read access to the repository.
2. Run the setup for each. You need to be an administrator of the repository. For `nonprod` and `prod` you also need to be able to grant Microsoft Graph permissions, which are used for the Intune checks and for deleting the records of old hosts.

   ```powershell
   ./bootstrap/Initialize-Environment.ps1 -Environment images  -Repository <owner>/<repository> -SubscriptionId <id>
   ./bootstrap/Initialize-Environment.ps1 -Environment nonprod -Repository <owner>/<repository> -SubscriptionId <id>
   ./bootstrap/Initialize-Environment.ps1 -Environment prod    -Repository <owner>/<repository> -SubscriptionId <id>
   ```

   Add `-TokenIssuer` if your enterprise does not use GitHub's standard sign-in address:

   | Your enterprise | Issuer |
   | --- | --- |
   | Has switched on its own issuer | `https://token.actions.githubusercontent.com/<enterprise>` |
   | Has its data on `<name>.ghe.com` | `https://token.actions.<name>.ghe.com` |

3. If the gallery is in another subscription, set `gallery.subscription_id` in `config/common.tfvars`, and list the object IDs of the deploy identities in `role_assignments.gallery_readers` in `config/images.tfvars`. The setup prints those IDs.
4. Commit the changes in `config` and push them. The pipeline creates the gallery, then nonprod, then waits for approval before production.
5. **Approve production.** The run shows **Waiting**. Read the production plan on the run's page, then choose **Review deployments**, select `prod-approval`, and approve or reject. One approval is enough, and it counts only for that plan.
6. In GitHub, open Settings > Environments > `prod-approval` and check these two options, which the setup leaves as they are:
   - Turn off **Allow administrators to bypass configured protection rules**.
   - Turn on **Prevent self-review** if whoever starts a change must not approve it. You then need at least two approvers. Running the setup for `prod` again turns it off.
7. Do not add reviewers to `prod`, `prod-plan` or `prod-operations`. The first two run before the approval, and scheduled work runs in the last.
8. Protect `main` with a required review, because the pipeline deploys whatever is merged there.

Required reviewers in a private or internal repository need GitHub Enterprise. In a public repository they work on every plan. If `prod-approval` has no reviewers, the pipeline stops before it changes production.

The code is written for GitHub Enterprise Cloud. GitHub Enterprise Server needs your own runners in place of `ubuntu-latest`, access to the actions that the workflows use, and a sign-in address that Azure can reach.

GitHub does not run checks on pull requests that a workflow opened with its built-in token. If your branch rules require checks, store a token of a GitHub App or a machine user as the `AVD_BOT_TOKEN` secret.

## 2. After the first infrastructure run

These steps cannot be done by Terraform:

1. **Profile storage sign-in.** Follow Microsoft's [Entra ID profile guide](https://learn.microsoft.com/azure/virtual-desktop/create-profile-container-azure-ad) for the new storage account: grant admin consent to its app, exclude that app from multifactor policies, and for cloud-only groups add the `kdc_enable_cloud_group_sids` tag.
2. **Private endpoint name.** Add the storage account's `privatelink` name to the same app, as described in [Microsoft's troubleshooting guide](https://learn.microsoft.com/azure/storage/files/files-troubleshoot-smb-authentication).
3. **Profile folder permissions.** In the portal, open the share's **Manage access** tab and set the FSLogix permissions, so users can open only their own profile. Do this before real users sign in.
4. **Single sign-on.** Turn on Entra ID authentication for remote desktop, as described in [Microsoft's single sign-on guide](https://learn.microsoft.com/azure/virtual-desktop/configure-single-sign-on).
5. **Intune.** Create a dynamic device group for the hosts, for example `(device.displayName -startsWith "avd")`, and assign your policies to it. Windows multi-session supports only [some settings](https://learn.microsoft.com/intune/solutions/azure-virtual-desktop-multi-session). Do not assign Windows Update rings. List the policies a host must have in `validation.required_policies`.

## 3. First image and hosts

1. Add your applications to `image/scripts/Install-Applications.ps1`, and list them in `validation.applications` for nonprod and production.
2. Run **Image build**. It opens one pull request that sets the image for every environment that is on.
3. Merge it. The hosts are created and checked in test, then in nonprod.
4. Sign in to nonprod as a test user, then approve production.

## Size and quota

Production starts with 8 hosts for 50 users at 10 users per host. If a zone fails, at least 5 hosts remain, which still fits 50 users. During a rollout you need quota for twice the hosts: 16 × 4 = 64 vCPUs. Nonprod needs 2 × 2 × 4 = 16.
