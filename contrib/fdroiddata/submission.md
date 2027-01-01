# Draft MR: New app: FOSScanner

**Review draft only.** Copy the recipe files into `fdroiddata`; do not add this
note to its metadata directory. Complete the live new-app checklist at submission.

FOSScanner scans and straightens document pages on-device. Users can adjust
corners and filters, collect multiple pages and share an image-only PDF. On
Android, searchable text is opt-in and uses a bundled Latin OCR model; documents
do not need to leave the device for recognition. The large model is one reason
the recipe produces an ARM64 split rather than a universal APK.

**Public maintenance.** Development began on August 4, 2026.
[The first submission](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/61941)
was closed under the [six-month policy](https://f-droid.org/docs/Inclusion_Policy/).
The six-month point is February 4, 2027. Verify the policy and the project's
maintenance history before submitting a fresh request.

**Build reference.** Use the latest validated release and its matching
`fdroid-metadata` artifact. For example, [v1.6.3](https://github.com/FOSScanner/fosscanner-app/releases/tag/v1.6.3)
uses `com.fosscanner.app:2014`, ARM64, and commit
`606ecd21e371c5e79f238a5f477b2eeda219b10b`. Its
[release workflow](https://github.com/FOSScanner/fosscanner-app/actions/runs/52954226635)
generated the recipe with `Binaries` and `AllowedAPKSigningKeys`. F-Droid
can use the upstream signature after independently reproducing the APK.
GitHub and Obtainium distribute the same signed files.

**Native sources.** The patch replaces the JitPack OCR binary with a source
build. The recipe pins Flutter, OpenCV, KleidiCV and Tesseract4Android using
srclibs. Review the library pins and scanner cleanup paths on each update.
Tag checks are enabled and recipe updates are manual.

**Before submitting**

- [ ] Replace the example revision, version and APK details with those of the
  selected release. Confirm the certificate against the ARM64 download.
- [ ] Copy the generated YAML and the matching patch and srclibs from that
  tag. Check the current template for ABI and source requirements.
- [ ] Run metadata lint, source and binary scans, and the fork build. Link
  the new pipeline and record its APK hash and signature verification.
- [ ] Check the store text, screenshots, icon, license notices and changelog
  for the selected version. Record device results for the actual APK.
- [ ] Complete the live checklist and request review of any unresolved
  packaging choices.

The [device report](../../docs/releases/fdroid-device-acceptance.md) covers
the earlier 1.6.0 candidate with a temporary signature. It records an OCR
failure on a monitor photo and remaining device coverage gaps. Keep that
evidence separate from tests of the selected release.

Upstream coordination: [readiness #213](https://github.com/FOSScanner/fosscanner-app/issues/213),
[packaging #210](https://github.com/FOSScanner/fosscanner-app/issues/210),
[artifact acceptance #211](https://github.com/FOSScanner/fosscanner-app/issues/211).
