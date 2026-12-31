# Publish ShiftHeal Forever

Use [Actions](https://github.com/GiribaldiTTV/ShiftHeal-Forever/actions) on `main`. A merge alone cannot publish a build. Both workflows share a queue. Leave releases untouched while a run is in progress. GitHub allows manual edits even during a run.

- **[Create playtest](https://github.com/GiribaldiTTV/ShiftHeal-Forever/actions/workflows/playtest.yml)** lets the owner or a maintainer with repository write access publish a test ZIP. Share the download with testers and the review code with the owner.
- **[Release stable](https://github.com/GiribaldiTTV/ShiftHeal-Forever/actions/workflows/stable.yml)** lets only the owner approve the newest tested ZIP for CurseForge and GitHub Latest. After checking the build and files, it can restore the playtest title, notes and prerelease flag from the original verified record.
- A conflicting manual release, an unverified draft for the same version or a changed ZIP stops promotion before submission. Leave the files and tags in place and check the run summary.

## One-time setup

After the workflows reach `main`, check [Settings → Environments](https://github.com/GiribaldiTTV/ShiftHeal-Forever/settings/environments). Both environments must allow only the **main branch**. Keep tag creation restricted to the owner and existing tags locked.

1. As the owner, [create a fine-grained GitHub token](https://github.com/settings/personal-access-tokens/new). Choose **Only select repositories**, select **ShiftHeal-Forever**, set **Contents** to **Read and write** and choose an expiration. The owner token creates protected tags and publishes releases.
2. Open **playtest → Add environment secret**. Save the token as `RELEASE_TOKEN`. Repeat in **stable**. Renew both entries before expiration.
3. In the [CurseForge author dashboard](https://authors.curseforge.com/), create a dedicated [upload API token](https://support.curseforge.com/support/solutions/articles/9000197321-curseforge-upload-api). Add it as `CURSEFORGE_TOKEN` in **stable** only. Confirm automatic packaging is off for [ShiftHeal Forever](https://www.curseforge.com/wow/addons/shiftheal-forever), project `1906568`.

Keep the values in environment secrets. Never put them in a workflow input, issue, message or file. Keep release code under owner review. Revisit publisher isolation before granting other people write access.

## 1. Create a playtest

1. Check the [addon version on main](../src/ShiftHeal/ShiftHeal.toc) and the [reviewed package inventory](../qa/reviewed-sources.json). Finish other merges first. Keep `main` unchanged through promotion.
2. Choose **Create playtest → Run workflow**. Leave **main** selected. Choose **Beta** for general testing or **RC** for a release candidate. Select the WoW Forever version you intend to test.
3. Write one short line for players. These public notes carry forward to stable. Confirm the addon version, such as `1.2.3`, then choose **Run workflow**.
4. Open the successful run’s **Summary**. Try the **direct ZIP download** signed out. Check for one `ShiftHeal` folder with `ShiftHeal.toc` directly inside it. Send testers the link and full tag, such as `v1.2.3-beta.1`. Save the **review code** for approval.

GitHub numbers each test. The ZIP keeps a plain version number. A changed commit or changed ZIP needs a new reviewed version. A newer playtest of the same version replaces the previous approval code. The person who started the playtest must still have write access when the owner approves it.

## 2. Approve stable

1. Test the downloaded ZIP on the selected WoW Forever version. Check the exact file, in-game results, original notes in the playtest **Summary** and CurseForge listing. To change the notes, run a new playtest. Wait if any check is incomplete.
2. Open **Release stable → Run workflow** on **main**. Paste the review code from the newest successful playtest. Tick the approval box and choose **Run workflow** once.
3. Check **Summary** for the CurseForge file ID and **GitHub Latest**. CurseForge may still be reviewing the file. Verify public access before approving any announcement.

The code identifies the reviewed build. Only an owner dispatch can approve it. Stable reads back the tested ZIP, its checksum and the protected release record. Both workflows reserve and verify the version tag before creating a draft. A tag may appear before the release. GitHub Latest changes only after CurseForge returns a file ID.

## If a run stops

- **Before submission** — Check the run, environment secrets and version. Check for an existing draft or tag before starting a new run. Use **Run workflow** for a fresh decision. The **Re-run jobs** button cannot publish.
- **After reservation or a timeout** — Stop. Check the CurseForge dashboard and the GitHub draft. Never repeat an uncertain upload or move a tag.
- **CurseForge received the file but GitHub stopped** — Only after independently confirming the project, file ID, accepted status, version and identical ZIP hash, run **Release stable** with the original code followed immediately by `+verified-file-123456`, replacing `123456` with the confirmed file ID. This recovery can only finish GitHub publication for an existing reservation and matching draft. It cannot send another file. If anything differs, stop and investigate.
