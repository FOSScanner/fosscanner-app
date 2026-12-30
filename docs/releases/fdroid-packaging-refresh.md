# F-Droid packaging refresh after device testing

Preparation only: no upstream merge, commit/tag creation, hosted pipeline,
inclusion submission or publication was performed.

## Exact review inputs

- Preparation PR #217 head: `212378d739f0a2a90f621be2e6cf157e04cffb9f`.
- Tested app source remains `d6b11d09611ed5ee94ad7932a5c588e018e67778`.
- Current fdroiddata fetched master: `f3679d6c48f90b4d297b6319f4718914cdd26199`.
- Current fdroidserver fetched master: `4fec67d28e7a2517f1ee594181ec5635bd809273`.
  Verified descendant of the current fdroiddata CI trust anchor
  `a35fdfddd9c66823987a410566a6101186e39c84`.
- Metadata tools ran in the locally available F-Droid buildserver-trixie image.
  This is not a hosted CI run or a fresh image/toolchain compatibility build.

A separate disposable fdroiddata worktree preserved the previous packaging
workspace. The app ID and proposed KleidiCV/Tesseract4Android srclib names were
still absent upstream. Public GitLab API searches for `fosscanner` returned no
matching fdroiddata merge requests/issues or RFP issues. These name searches
are not proof that no packaging effort exists under another name.

## Checks actually performed

- `fdroid rewritemeta` followed by `rewritemeta --list`: canonical, no files listed.
- `fdroid lint com.fosscanner.app`: passed.
- `yamllint` on app metadata and the two proposed srclibs: passed.
- Current upstream `tools/rewrite-git-redirects.py com.fosscanner.app`: no changes,
  empty code-quality report, including referenced srclibs.
- Recipe patch applies to a fresh archive of the pinned candidate's Android tree.
- Compared candidate versus preparation head: no differences in `lib/`, Android
  sources, native/model assets, lockfile, Flutter pin or Fastlane metadata.
  `pubspec.yaml` differs only in the intentional release/dev version line.
- Refreshed binary scan using `fdroid scanner --exit-code --refresh` on the
  existing unsigned APK: exit 0, dexdump and extra-signing-block checks completed.
  APK SHA-256:
  `c4f52ebac3f3cff8969aa36648f5e12dc5ce4c70fabd99774db8e68ab59b289b`.
  SUSS SHA-256:
  `574558594a0160fe8d86316636acdbdf73e55c840e72e8d5320c6cdcb381c4b7`.
- `fdroid checkupdates --allow-dirty --auto --verbose com.fosscanner.app`:
  passed in a disposable copy of the app checkout, found v1.6.0 and transformed
  build number 11 to 2011; metadata SHA-256 remained unchanged. Automatic recipe
  updates remain disabled; no generated build or commit resulted. The first
  container attempt failed because
  the worktree Git directory was not mounted; the retry mounted it read-only.
- Added two permanent cleanup regression tests: audited package versions must
  match the lockfile; actual Bash cleanup preserves runtime/unlisted fixtures,
  handles a cache path with spaces and is idempotent. All 26 Python tool tests
  passed; shell syntax and whitespace checks passed.

The first scan invocation used the build command's `--refresh-scanner` option,
which scanner rejected before scanning. The successful scanner retry used
`--refresh`. No full source scan/build, Flutter suite or new APK build was performed in
this refresh.

## Minimal recipe correction

The current formatter wanted to wrap the long nine-package example-cleanup
brace expression in a way that introduced trailing whitespace. Replaced that
single command with a loop explicitly listing exactly the same nine versions.
No dependency revision, source-selection, native patch or build flag changed.

Both old and new cleanup commands were run against isolated fake pub caches:
each removed the same nine example Gradle scripts and preserved all fixture
runtime files and the unlisted package's example. Parsed metadata comparison
confirmed no other semantic recipe changes. The previous successful complete
build used the old equivalent command; do not describe the refreshed recipe
as having a new complete build result.

## Local handoff bundle

Prepared an unsubmitted archive containing only the four fdroiddata inputs:
app metadata, native patch, and two srclib definitions. The listing contains no
APKs, model assets, keys, device recordings or unrelated upstream documents.
A separate SHA256SUMS file, submission draft and check logs accompany it in a
user-local cache directory; no GitLab fork, branch or MR was created.

Recipe SHA-256:
`d552239c945e390c53f53ddbad766ea8a511611d5f0646f389f15f3ffd0adcbd`.
Native patch SHA-256:
`657e8deac3bfdf4e7d98b18a251e65d232db3df978fc74b15011864727684b83`.

The previous builder remains stopped with roughly 12 GB of cached writable
state. It was not restarted, modified or snapshotted for this equivalent
cleanup refactor. The historical complete build and new fixture checks remain
separate evidence; a hosted build of the final recipe is still required.

## Review status and remaining decisions

PR #217 remains open/draft and mergeable. Its current hosted quality, Android,
Android-signing and iOS checks pass; no submitted PR review was present. New
local documentation/recipe changes are not covered by those historical checks.

The [device record](fdroid-device-acceptance.md) distinguishes reviewed artifacts
from operator-reported results and retains the failed monitor-photo OCR sample.
The failure is reproduced outside Android, and another input is reported to
work offline; this is not proof of a code fix. Release review must explicitly
accept the limitation or request further remediation. The missing direct
Open settings action is a recovery usability improvement, not a demonstrated
inability to recover permission.

Before submission:

1. Review/approve the preparation PR and the tested immutable packaging commit.
   The project readiness issue asks for a tagged revision, while the actual
   tested recipe uses a public commit based on v1.6.0 with fixes. Resolve that
   project checklist decision explicitly. Do not silently use the uncorrected
   v1.6.0 tag or create a tag without release approval. If source changes,
   rebuild/revalidate the selected candidate.
2. Disposition the recorded OCR limitation and outstanding device coverage,
   notably API 28 and 16 KiB runtime checks. F-Droid metadata lint does not
   establish device acceptance or make every optional coverage case a policy
   requirement.
3. Obtain dependency/asset and signing-strategy review. The live new-app
   checklist asks for tagged releases/automatic updates, source submodules and
   reproducible upstream signing; the draft explains manual native updates,
   pinned srclibs and F-Droid signing, but reviewer acceptance is still pending.
4. With maintainer approval, prepare a public fdroiddata fork/branch, get hosted
   pipeline evidence and submit the inclusion MR. Inspect its actual output.
5. After official signing/publication, verify the artifact and listing, then
   perform official-channel install/update acceptance as applicable.

No existing release tag, candidate source or phone installation was modified
by this packaging refresh.
