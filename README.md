<div align="center">

<img src="assets/icon/icon.png" width="88" alt="">

# FOSScanner

**Turn paper into PDFs on your phone.**

FOSScanner is a free, open-source document scanner for Android and iOS. Scan a receipt, import photos of a contract or combine several pages into one PDF.

**No account. No tracking.** FOSScanner works offline and processes your scans on your device.

[**Download for Android**](https://github.com/FOSScanner/fosscanner-app/releases/latest) · [**Add to Obtainium**](https://apps.obtainium.imranr.dev/redirect?r=obtainium%3A%2F%2Fadd%2Fhttps%3A%2F%2Fgithub.com%2FFOSScanner%2Ffosscanner-app)

</div>

## From photo to PDF

1. **Capture or import.** Take a photo or select images from your gallery.
2. **Check the page.** FOSScanner detects the edges and straightens the image. Drag the corners to fine-tune the crop and increase contrast to make faint text easier to read.
3. **Export.** Press and hold a page, then drag it into place. Tap **Export PDF** to save or share the file.

<p align="center">
  <img src="docs/screenshots/ui-adjust-appearance.png" width="220" alt="Adjusting brightness and contrast before adding a page">
  <img src="docs/screenshots/ui-home-pages.png" width="220" alt="Three pages ready to export as one PDF">
  <img src="docs/screenshots/ui-export-options.png" width="220" alt="Optional searchable text in the Android PDF export settings">
</p>

**Search inside a PDF on Android.** Turn on **Searchable text** in **PDF export options** to find and select words in Latin-script documents. Both platforms export image-only PDFs by default.

You can also scan QR codes and barcodes, copy the result and check a link’s destination before opening it.

## Your documents

FOSScanner leaves your original photos untouched. You choose where to send each PDF. The receiving app may upload its copy.

FOSScanner keeps a **temporary draft** in its private cache after sharing. Your phone can clear that cache, so save a PDF outside the app for safekeeping. Tap **Clear all** and confirm to remove the draft. Exported PDFs and temporary sharing copies can remain.

## Install

- **Android** — Open the [latest release](https://github.com/FOSScanner/fosscanner-app/releases/latest) and choose `app-arm64-v8a-release.apk` under **Assets** for most phones. For a 32-bit ARM device, choose `app-armeabi-v7a-release.apk`. With [Obtainium](https://github.com/ImranR98/Obtainium) installed, use the link above to get updates from GitHub.
- **iOS** — [Build from source](CONTRIBUTING.md#build-from-source) on a Mac with Xcode and Apple signing.

[Report a problem](https://github.com/FOSScanner/fosscanner-app/issues/new/choose) · [Release notes](https://github.com/FOSScanner/fosscanner-app/releases) · [Contribute](CONTRIBUTING.md) · [GPLv3 license](LICENSE)
