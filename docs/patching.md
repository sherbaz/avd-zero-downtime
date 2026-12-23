# Monthly patching

## The normal month

1. **The day after Patch Tuesday**, the image is built and tested, and a pull request opens with the new version for every environment.
2. **Merge it.** The pipeline adds, checks and opens new hosts in test, and then in nonprod.
3. **Sign in to nonprod** and try the main applications. Then approve production in the same pipeline run. See [how to approve](production.md), step 5.
4. **Wait.** New hosts are added and checked, which can take up to 2 hours because Intune policies need time. One host opens and is watched for 30 minutes, then the rest open, then the old ones drain.
5. **A day or more later**, a pull request opens for each environment that deletes its old hosts. In production it appears 48 hours after the last host became empty. Merge it, and approve it for production.

In step 5 the pull request changes the old generation's `count` to 0. Merge it before the next month's rollout, because a new rollout needs that generation to be free. If nonprod is not ready for a new image, production does not get it either.

## What users notice

Nothing during the rollout. They get a patched desktop the next time they sign in. Someone who stays signed in on an old host gets a message every 12 hours asking them to sign out when it suits them. A session that has been disconnected for 8 hours is signed out.

## When something is wrong

| What you see | What it means | What to do |
| --- | --- | --- |
| Rollout failed: hosts "did not pass and stay closed" | Users are still on the old hosts | Open the run's summary to see which check failed. Fix it and re-run the failed jobs, or run **Propose rollback** |
| Rollout failed: "would interrupt users" | The change would have touched a host in use | Undo the edit. Do not change the image or lower the count of the active generation |
| The run shows **Waiting** | Production needs an approval | See [how to approve](production.md), step 5 |
| The **Approve** job failed: "no required reviewers" | GitHub did not ask anyone, so the pipeline stopped | Add `approvers` in `config/prod.tfvars` and run the setup script for `prod` again |
| "Nothing was changed" | The plan is no longer the one that was approved | Run **Deploy** again and approve the new plan |
| "A newer change ... has been merged" | A later run includes this change | Use the newest run |
| Users report problems after a rollout | The new image has a fault | Run **Propose rollback** and merge it. This works until the old hosts are deleted |
| Retire warns about hosts with users after 72 hours | Those hosts are not patched yet | Contact the users, or run **Sign out remaining users**. It gives a final warning first |
| "The previous rollout is not finished" | The old generation still has hosts | Merge the deletion pull request first |

## Changing the number or size of hosts

- **More hosts now:** raise `count` of the active generation in `config/<environment>.hosts.tfvars.json`. The new ones are checked before they open.
- **Fewer hosts, another size or other drives:** change `hosts.vm_size` or `hosts.data_disks` in `config/<environment>.tfvars` if needed, then run **Propose rollout** with the new image and the number of hosts you want. Hosts in use are never resized.

## An urgent patch

Run **Image build** by hand and continue as in a normal month. It still goes through test and nonprod first.
