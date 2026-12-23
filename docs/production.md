# Set up test and production

Do this after the lab has passed. Test and production have every feature on.

## 1. One-time setup

1. Fill in `environments/images`, `environments/test` and `environments/prod`: location, network ranges, and the object ID of the Entra group whose members get a desktop.
2. Run the setup for each. For `test` and `prod` you also need to be able to grant Microsoft Graph permissions, which are used for the Intune checks and for deleting the records of old hosts.

   ```powershell
   ./bootstrap/Initialize-Environment.ps1 -Environment images -Repository <owner>/<repository> -SubscriptionId <id>
   ./bootstrap/Initialize-Environment.ps1 -Environment test   -Repository <owner>/<repository> -SubscriptionId <id>
   ./bootstrap/Initialize-Environment.ps1 -Environment prod   -Repository <owner>/<repository> -SubscriptionId <id>
   ```

3. If the gallery is in another subscription, set `image.gallery_subscription` in `test` and `prod`, and list their deploy identities' object IDs in `image.reader_principal_ids` in `images`.
4. In GitHub, set these repository variables:

   | Variable | Value |
   | --- | --- |
   | `AVD_ENVIRONMENTS` | `["test","prod"]`, or with `"lab"` as well |
   | `AVD_USE_GALLERY` | `true` |

5. Add required reviewers to the `prod` environment. In a private repository this needs GitHub Enterprise. Without it, the pull request is the only approval, so protect `main` with a required review.
6. Leave `prod-operations` without reviewers, because scheduled work runs there. Restrict it to the `main` branch, as well as `prod` and `images`. The same Azure identity is used in `prod` and `prod-operations`.

GitHub does not run checks on pull requests that a workflow opened with its built-in token. If your branch rules require checks, store a token of a GitHub App or a machine user as the `AVD_BOT_TOKEN` secret.

## 2. After the first infrastructure run

These steps cannot be done by Terraform:

1. **Profile storage sign-in.** Follow Microsoft's [Entra ID profile guide](https://learn.microsoft.com/azure/virtual-desktop/create-profile-container-azure-ad) for the new storage account: grant admin consent to its app, exclude that app from multifactor policies, and for cloud-only groups add the `kdc_enable_cloud_group_sids` tag.
2. **Private endpoint name.** Add the storage account's `privatelink` name to the same app, as described in [Microsoft's troubleshooting guide](https://learn.microsoft.com/azure/storage/files/files-troubleshoot-smb-authentication).
3. **Profile folder permissions.** In the portal, open the share's **Manage access** tab and set the FSLogix permissions, so users can open only their own profile. Do this before real users sign in.
4. **Single sign-on.** Turn on Entra ID authentication for remote desktop, as described in [Microsoft's single sign-on guide](https://learn.microsoft.com/azure/virtual-desktop/configure-single-sign-on).
5. **Intune.** Create a dynamic device group for the hosts, for example `(device.displayName -startsWith "avd")`, and assign your policies to it. Windows multi-session supports only [some settings](https://learn.microsoft.com/intune/solutions/azure-virtual-desktop-multi-session). Do not assign Windows Update rings. List the policies a host must have in `validation.required_policies`.

## 3. First image and hosts

1. Add your applications to `image/scripts/Install-Applications.ps1`, and list them in `validation.applications`.
2. Run **Image build**. It opens a pull request for `test`.
3. Merge it. When every check passes, a pull request for `prod` opens.
4. Sign in to test as a test user before you merge the one for production.

## Size and quota

Production starts with 8 hosts for 50 users at 10 users per host. If a zone fails, at least 5 hosts remain, which still fits 50 users. During a rollout you need quota for twice the hosts: 16 × 4 = 64 vCPUs.
