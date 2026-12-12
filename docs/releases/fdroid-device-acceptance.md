# F-Droid candidate: partial Android device acceptance

This is partial acceptance evidence, not release or publication approval.

## Candidate and device

- Source: `d6b11d09611ed5ee94ad7932a5c588e018e67778`.
- Installed test APK: version 1.6.0 (2011), ARM64, throwaway test signature.
- APK SHA-256: `84cf8c7cb9d33cb31cdbe96e9180d579013faf5ddba763596c222d1d6c4ddd33`.
- Device: Redmi Note 13 Pro 5G (2312DRA50G), Android 16 / API 36.
- Page size: 4096 bytes; does not establish 16 KiB runtime compatibility.
- Main profile installation was explicitly authorized. APK was copied to Downloads,
  hash-verified on the phone and installed manually after ADB installs were blocked.

## Evidence and results

Permission state was inspected through ADB. After denial, CAMERA was ungranted
with USER_SET and USER_FIXED flags. The operator reported a Camera unavailable
message, then successful camera access after manually granting permission in
Settings. No permission was granted through ADB.

The operator supplied a 62.15-second screen recording. Its SHA-256 is
`24e324bba8239b7fa5e1d9bf696ed6c3c2f31c3184de38db2574362ebba5c0c0`.
Sampled frames were reviewed locally, with denser sampling of the opening flow.
The recording and extracted frames are not committed: recordings may contain
incidental personal information. Visual review is not crash-log analysis.

| Check | Result / scope |
| --- | --- |
| Camera permission denial | Operator reports error dialog rather than crash; ADB confirms denied permission. |
| Recovery through Settings | Operator confirms camera opens after manual permission grant. |
| Camera cancellation | Recording shows camera/confirmation dismissal and return to empty home screen without a page. |
| Capture acceptance | Recording shows accepted photo progressing to Adjust corners. |
| Corner adjustment | Recording shows corner handles moved and preview generated; geometric accuracy not independently measured. |
| Appearance controls | Recording shows brightness/contrast changes and black-and-white preview. Not every filter was tested. |
| Add page | Recording shows exactly one Page 1 card and Export PDF (1 page). |
| Clear all | Recording shows confirmation dialog followed by empty Ready to Scan screen. Preservation of existing exports was not tested. |

## Operator-reported PDF export follow-up

After receiving the image-only PDF checklist, the operator reported that it
works correctly. This covers the requested sequence: OCR disabled, share-sheet
dismissal with the single-page draft retained, repeated export/save, and opening
the one-page PDF in a separate viewer with the expected crop/appearance.
These are operator-reported passes, not independently inspected PDF/video
results. No exported file was retrieved or parsed.

## Offline OCR follow-up: acceptance failed

The operator supplied a second recording (85.53 seconds), SHA-256
`cfab35f981cbb775a13a1c46ae0195817a5316b7b2125e4588b56d16896bb9`.
Sampled frames show airplane mode enabled and Wi-Fi off, searchable export
selected, PDF generation/save completed, and an external viewer opening the
single-page image. The visible page reads “FOSScanner offline OCR test”,
“Invoice number 48273”, and “Total amount 125 euros”. The viewer search shown
in the sampled frames is `48283`, not the printed `48273`; that mismatch alone
would not establish an OCR defect.

However, the exact synthetic exported PDF was retrieved from Downloads for
independent inspection. SHA-256:
`b8202c07b0906630e9f916aea7673d15c10a7e84da4ddbb15c49bc71d27dbf0c`.
`pdfinfo` reports one page and Producer Tesseract 5.5.1. `pdftotext -layout`
extracts largely nonsensical text and none of the three expected lines or the
invoice number. Thus a text layer exists, but useful recognition failed on
this input. Offline file generation passed; searchable OCR acceptance failed.
The root cause is not yet determined: model compatibility/selection, image
preprocessing and native integration remain hypotheses, not findings. The
recording and synthetic PDF remain outside the repository. Treat this as a
release-readiness issue requiring investigation and a repeated device test.

## OCR investigation: image-specific failure reproduced outside Android

In a disposable container, desktop Tesseract 5.3.4 (not Android's 5.5.1)
was run on the image extracted from the failed PDF, using the repository's
Latin and English models with LSTM-only mode. Both produced unusable recognition
with default automatic page segmentation; changing page segmentation alone did
not resolve it. Grayscale downscaling/blur with automatic segmentation did not
recover useful text either.

A clean 1600×1000 synthetic image containing the same three lines was recognized
correctly by both models. Cropping the photographed image to its text region,
downscaling and using segmentation mode 6 or 11 recovered the invoice number
and most text. The experimental crop clipped leading characters, so this is
not a production-ready correction. Strong display-pattern interference is
visible in the source photograph. These results support an input/segmentation
problem but do not rule out Android-specific differences or establish a fix.

No production code/model changes were made. A clean control image was copied
to the phone as `Download/FOSScanner-OCR-control.png` for operator import and
Android offline OCR testing. SHA-256:
`197924000b36a6ae0fd0216445873af3da5cdeb4921ca491bf6acd6ea5ffb9aa`.
The operator subsequently confirmed that offline OCR works on another document,
including the requested searchable/selectable-text check. Record this as an
operator-reported pass on a second input, not an independently inspected PDF.
Whether that input was the supplied control PNG or a different photographed
document was not specified. Exact control-image provenance and a documented
printed-document camera test remain pending. The original monitor-photo
failure remains open as an input-specific recognition-quality limitation;
its cause is not conclusively established. No production fix is claimed.

## Operator-reported multipage/gallery follow-up

The operator confirmed the complete requested two-image sequence works:
batch gallery import adds both synthetic pages exactly once; reordering and
rotation can be applied and restored; image-only PDF export opens in an external
viewer with exactly two pages in the intended order/orientation; gallery
originals remain unchanged. These are operator-reported passes, not independent
video/PDF or original-file comparisons. Import failure handling, single-image
gallery import and larger batches were not separately verified.

## Operator-reported draft recovery and Delete/Undo follow-up

The operator confirmed the complete requested sequence: dismissing FOSScanner
from recent apps and reopening restores both synthetic draft pages in order;
deleting a page and using Undo restores it exactly once; deleting again and
letting Undo expire leaves only the intended page; the previously saved
two-page PDF still contains both pages. These are operator-reported passes,
not independently observed lifecycle events or file comparisons. Swiping from
recents is not a controlled force-stop, low-memory process kill or reboot test.

## Operator-reported barcode follow-up

The operator explicitly confirmed the barcode checklist passed: scanning the
synthetic value `FOSScanner barcode test 48273` returns the expected text;
the requested copy/paste check (where available) succeeds; closing/reopening
the scanner restores the camera preview; the document draft remains unchanged.
These are operator-reported results, not an independently reviewed recording.
Barcode-specific permission denial/error recovery was not exercised here.

## Operator-reported licenses, large-text and landscape follow-up

The operator confirmed the requested checklist works: all four native notice
entries open and scroll; at Android's largest font setting, essential controls
on the home, export-options and license-detail screens remain readable and
reachable; landscape checks showed no reported clipped/unreachable controls.
These are operator-reported passes, not independent screenshots or measured
font-scale checks. TalkBack was tested separately in the subsequent operator-reported session;
large-text results alone do not establish screen-reader accessibility.

## Operator-reported export cancellation follow-up

The operator confirmed the requested searchable-export cancellation checklist
passed: cancellation during generation returns to a usable document screen
with all draft pages intact; no late share sheet or export-failure fallback
appears for the canceled job; a subsequent export completes successfully.
These are operator-reported results, not independently timed cancellation or
native-resource/temporary-file cleanup measurements.

## Operator-reported TalkBack follow-up

The operator explicitly reported the requested TalkBack checklist passed:
home-screen camera/import/barcode/export controls have meaningful spoken
labels; export options and dialog buttons can be reached and activated;
license entries/text are accessible; navigation does not trap the user on the
checked screens. These are operator-reported results, not an independently
observed accessibility session or a comprehensive accessibility audit.

## Finding

The document-camera permission-denial dialog explains manual Settings recovery
but provides no direct Open settings action. Recovery works according to the
operator; a direct action would improve usability. No implementation change has
been made for this finding.

## Still untested

- Gallery single-image import, import failure paths and larger batches (two-image batch import/original preservation is operator-reported passed).
- Barcode-specific permission denial/error recovery (synthetic scan, requested copy/paste, scanner reopen and draft preservation are operator-reported passed).
- Broader multipage PDF cases (two-page image-only export/order/orientation is operator-reported passed).
- Offline Latin OCR: failed on the recorded monitor photo; operator reports offline searchable/selectable text works on another input. Independently inspect that successful PDF and retain both results; exact control-input verification remains pending.
- Broader share-target success and independent cancellation/cleanup verification (OCR export cancellation, draft preservation and subsequent successful export are operator-reported passed; share-sheet dismissal/single-page draft retention is also operator-reported passed).
- Controlled process-death/reboot recovery and broader lifecycle cases (recents-dismiss/reopen, Delete/Undo including expiry, and saved-PDF preservation are operator-reported passed).
- Broader landscape coverage beyond the operator-reported home/export/license checks.
- Targeted cutout/inset checks and broader accessibility coverage (TalkBack checklist, native license entries, largest-font checklist and landscape checks are operator-reported passed).
- API 28 and 16 KiB-page runtime testing.
- Official F-Droid signing, installation and same-channel updates.
