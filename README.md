<div align="center">

<img src="assets/icon/icon.svg" width="112" alt="FOSScanner app icon">

# FOSScanner

**Turn paper into PDFs on your phone.**

FOSScanner is a free, open-source document scanner for Android. Scan a receipt, import photos of a contract or combine several pages into one PDF.

**No account. No tracking.** FOSScanner works offline and processes your scans on your device.

[![Latest release](https://img.shields.io/github/v/release/FOSScanner/fosscanner-app?label=Latest%20release&color=6750A4)](https://github.com/FOSScanner/fosscanner-app/releases/latest)
[![GPL-3.0-only license](https://img.shields.io/badge/License-GPL--3.0--only-49454F)](LICENSE)

[![Download for Android (ARM64)](https://img.shields.io/badge/Download%20for%20Android%20%28ARM64%29-673AB7?style=for-the-badge&logo=android&logoColor=white)](https://github.com/FOSScanner/fosscanner-app/releases/latest/download/app-arm64-v8a-release.apk)
[![Add FOSScanner to Obtainium](https://img.shields.io/badge/Add%20to%20Obtainium-00796B?style=for-the-badge&logo=obtainium&logoColor=white)](https://apps.obtainium.imranr.dev/redirect?r=obtainium%3A%2F%2Fadd%2Fhttps%3A%2F%2Fgithub.com%2FFOSScanner%2Ffosscanner-app)

The APK is for 64-bit ARM phones. Use Obtainium to get updates directly from GitHub.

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

**Search inside a PDF.** Turn on **Searchable text** in **PDF export options** to find and select words in Latin-script documents. FOSScanner exports image-only PDFs by default.

You can also scan QR codes and barcodes, copy the result and check a link’s destination before opening it.

## Your documents

After importing photos, FOSScanner tries to remove the temporary copies it received. The photo picker may keep its own copies.

FOSScanner leaves your original photos untouched. You choose where to send each PDF. The receiving app may upload its copy.

FOSScanner keeps a **temporary draft** in its private cache after sharing. Your phone can clear that cache, so save a PDF outside the app for safekeeping. Tap **Clear all** and confirm to remove the draft. Exported PDFs can remain. FOSScanner tries to remove its temporary PDF after sharing. The sharing service keeps a separate copy for the recipient.

## License

FOSScanner is licensed under the [GNU General Public License version 3](LICENSE) (GPL-3.0-only).

## Get involved

Found a bug or have an idea? [Open an issue](https://github.com/FOSScanner/fosscanner-app/issues/new/choose) and tell us what happened or what you’d like to see.

Want to improve FOSScanner? Read the [contribution guide](CONTRIBUTING.md) to get started.
