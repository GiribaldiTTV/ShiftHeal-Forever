# Checking the addon package

Run these commands from the repository root with Python 3.12 or later.

~~~powershell
python -B -m unittest discover -s qa
python -B -c "from qa.fixtures import example; from qa.package_check import check_zip; data, rows = example(); print(check_zip(data, 'SampleQA', '0.1.0', rows))"
~~~

SampleQA is fictional. Its only Lua content is a comment. All source, review, licensing and author labels in the example are test inputs. Never use the fixture generator to approve real files. The checker reads bytes in memory without extracting, installing or running the contents.

## Two checks

- Use check_zip to compare one archive with an independently reviewed inventory. It returns the archive SHA-256 or raises ValueError. It rejects the temporary Preview name and every pending row.
- Use inspect_local for the independent ShiftHeal build or the temporary SampleQA and HealLayoutPreview fixtures. Its result has a sha256 field and a pending list of paths. Only original work may await review. A reviewer can be omitted on those rows. An empty list grants no permission to publish.

## ShiftHeal Forever

The ZIP contains one `ShiftHeal/` folder, the matching TOC, the Lua modules it lists and `LICENSE.txt`. The TOC declares interface 16001, author Giribaldi_TTV and a numeric X.Y.Z version. Both builders read the repository's `LICENSE`, normalize CRLF to LF and verify the approved MIT text. They place it in the archive once. Never add the notice to the TOC or copy it into `src`. Keep the checksum, manifest, artwork and private evidence outside the addon.

With `LUA51` set to Lua 5.1, run `python -B tools/package.py`, `python -B tools/verify.py` and `python -B inspect_working.py`. The last command compares the ZIP and both sidecars to an independent rebuild. Check `strict_check` and `pending_provenance_count` even when local tests pass. Publication stays blocked until the owner separately approves a tested artifact.

The reviewed 0.2.3 package includes 16 Lua files and the TOC. The separate notice record verifies the MIT text. The [source inventory](reviewed-sources.json) binds each source review to its archive path and SHA-256 after line-ending normalization. New or changed bytes, including a version change, remain pending until reviewed. Never regenerate the list from a build. After reviewing a change against its origin and permission records, update only the reviewed entries and pin the LF inventory digest in both `tools/package.py` and `qa/package_check.py`. Keep detailed rights records private.

The prototype accepts up to 512 entries, 8 MiB per file and 32 MiB each for the ZIP and its expanded content. It expects simple ASCII paths, one extension per file and a seekable ZIP writer using stored or deflated data without comments or extra fields. These choices may reject legitimate packaging tools or assets. Review the limits before adopting them.

## Evidence to keep separately

1. Record one row per file with path from the archive root, sha256 of the uncompressed bytes, kind, source, license, reviewer and review. Review must be approved for the strict check. Keep the original contribution record and confirm the contributor has permission to supply it.
2. Classify each file as original, notice, external-art or dependency. Only the verified root MIT text qualifies as the ShiftHeal notice. Outside material needs a separate packaging change and review. Record source_ref as a SHA-256 digest of the pinned source prefixed with `sha256:`, notice as the packaged Markdown or text notice path and redistribution as approved. Compare the upstream source, modifications, terms and attribution against the exact bytes.
3. Retain the digest and reviewed inventory together. Recheck after any change. Before a real release, independently confirm identity, permissions, fresh settings, in-game behavior and approval for the exact artifact and destination.

Matching hashes demonstrate consistency with the supplied rows. They cannot establish authorship, authenticate a reviewer or prove that redistribution is permitted. Pattern checks can miss disguised credentials and player data or flag innocent text. Media signatures do not validate full files. This exercise does not follow nested XML loads, evaluate Lua, verify graphics or test the game client.
