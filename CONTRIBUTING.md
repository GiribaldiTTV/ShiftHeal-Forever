# Help improve ShiftHeal Forever

If a click went to the wrong person or a setting was lost, please tell us how to reproduce it. Choose **Issues → New issue** and describe what happened. A short report helps even if you never touch the code.

## Before you share a report

Issues, pull requests and their attachments are public. Use fictional examples and check screenshots for private information before uploading them.

Include the addon version, the WoW Forever client build and whether you were solo, in a party or in a raid. Say whether combat had started. For healing issues, tell us the gesture, spell, intended unit and result using examples like “party member 2”. Remove names, identifiers, chat and private links from screenshots and errors. Keep account folders and saved settings private.

## Make a change

1. On the public project, click **Fork**. In your fork, create a branch for one change. For a small text correction you can use GitHub’s pencil button in your browser.
2. Edit your branch. Keep the addon inside `src/ShiftHeal/`. Keep development tools, captures and tests outside it. Only include work you can share. For outside code or artwork, include its source, exact version, terms and required notices.
3. Open **Compare & pull request**. Check the destination is this project’s `main`. Explain the problem, the change and the tests you ran. Mark untested game behavior clearly. You can open a draft first.
4. Read the **Verify package** result under Checks. If you need help, ask in the PR. Push fixes to the same branch. A maintainer will review the changes, verify any new files and handle the merge.

A PR never needs a release key. The project owner handles publishing. If a change alters the ZIP, it gets a new version for testing.

## Check a change offline

Use Python 3.12 and Lua 5.1. Set the LUA51 environment variable to the full path of the Lua executable. From the repository root, run the same checks as the pull request workflow.

~~~sh
python -B -m unittest discover -s qa
python -B tools/package.py
python -B tools/preview_ui.py --compact --strict
python -B tools/verify.py
python -B inspect_working.py
~~~

The checks use synthetic players. They write local build files under dist/ and interface previews under evidence/. Keep those files out of your pull request. See [the package review guide](qa/README.md) for the source review process.

## Try a playtest

Use the download link in the playtest announcement. Under **Assets**, select the ZIP named for the addon and version. Skip GitHub’s automatic source archives. Back up the addon folder and settings before testing. The ZIP should contain one addon folder with its matching TOC. Follow the version’s install instructions, then report results with the full test tag. Keep your last stable ZIP until you finish testing.
