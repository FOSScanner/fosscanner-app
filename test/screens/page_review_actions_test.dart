import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'package:fosscanner/models/scanned_page.dart';
import 'package:fosscanner/screens/corner_adjust_screen.dart';
import 'package:fosscanner/screens/scanner_home_page.dart';
import 'package:fosscanner/services/draft_store.dart';
import 'package:fosscanner/widgets/corner_overlay.dart';

import '../support/worker_isolates.dart';

const _skipNotice =
    'Skip this image only. Any remaining images will still be reviewed.';
const _corners = [Offset(5, 5), Offset(95, 5), Offset(95, 95), Offset(5, 95)];

class _JournalStore implements DraftReviewJournal {
  bool pending = false;
  final saved = <ScannedPage>[];
  Completer<void>? saving;

  @override
  Future<bool> hasPendingReview() async => pending;

  @override
  Future<void> setReviewPending(bool value) async => pending = value;

  @override
  Future<List<ScannedPage>> load() async => List.of(saved);

  @override
  Future<void> save(List<ScannedPage> pages) async {
    await saving?.future;
    saved
      ..clear()
      ..addAll(pages);
  }

  @override
  Future<void> clear() async {
    saved.clear();
    pending = false;
  }
}

class _Picker extends ImagePickerPlatform {
  XFile? cameraPhoto;
  List<XFile> galleryPhotos = [];
  List<XFile> recoveredPhotos = [];
  var cameraCalls = 0;
  var galleryCalls = 0;

  @override
  bool supportsImageSource(ImageSource source) => true;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    cameraCalls++;
    return cameraPhoto;
  }

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    galleryCalls++;
    return galleryPhotos;
  }

  @override
  Future<LostDataResponse> getLostData() async => recoveredPhotos.isEmpty
      ? LostDataResponse.empty()
      : LostDataResponse(files: recoveredPhotos);
}

class _Operations implements CornerAdjustOperations {
  var exports = 0;

  @override
  Future<Size> decodeSize(Uint8List bytes) async => const Size(100, 100);

  @override
  Future<List<Offset>?> detectCorners(Uint8List bytes) async => _corners;

  @override
  Future<Map<PageFilter, Uint8List>> buildPreviews(
    Uint8List bytes,
    List<Offset> corners,
  ) async => {for (final filter in PageFilter.values) filter: bytes};

  @override
  Future<Uint8List> buildFinalPreview(
    Uint8List bytes, {
    required int rotationQuarterTurns,
    required double brightness,
    required double contrast,
  }) async => bytes;

  @override
  Future<Uint8List> processForExport(
    Uint8List bytes,
    List<Offset> corners, {
    required PageFilter filter,
    required int rotationQuarterTurns,
    required double brightness,
    required double contrast,
  }) async {
    exports++;
    return bytes;
  }
}

void main() {
  late ImagePickerPlatform originalPicker;
  late _Picker picker;
  late _Operations operations;
  late Directory directory;
  late Uint8List bytes;

  setUp(() async {
    originalPicker = ImagePickerPlatform.instance;
    picker = _Picker();
    ImagePickerPlatform.instance = picker;
    operations = _Operations();
    directory = Directory.systemTemp.createTempSync('page-review-actions-');
    final data = await rootBundle.load('assets/icon/icon.png');
    bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  });

  tearDown(() {
    ImagePickerPlatform.instance = originalPicker;
    directory.deleteSync(recursive: true);
  });

  File photo(String name) =>
      File('${directory.path}/$name.png')..writeAsBytesSync(bytes);

  Future<void> pumpHome(
    WidgetTester tester, {
    List<ScannedPage> pages = const [],
    DraftStore store = const NoOpDraftStore(),
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ScannerHomePage(
          initialPages: pages,
          draftStore: store,
          searchablePdfEnabled: false,
          cornerAdjustOperations: operations,
          sourceImageSizeReader: (_) async => const Size(100, 100),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> waitForEditor(
    WidgetTester tester, {
    Uint8List? previousBytes,
  }) async {
    // File IO and image metadata decoding require real event-loop turns.
    for (var i = 0; i < 100; i++) {
      final editors = find.byType(CornerAdjustScreen);
      if (editors.evaluate().length == 1 &&
          !identical(
            tester.widget<CornerAdjustScreen>(editors).originalBytes,
            previousBytes,
          ) &&
          find.text('Preview page').evaluate().isNotEmpty) {
        await tester.pumpAndSettle();
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    fail('Expected the next image review route');
  }

  Future<void> accept(WidgetTester tester) async {
    await tester.tap(find.text('Preview page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add page'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a pending review warns once on relaunch and keeps saved pages',
    (tester) async {
      final store = _JournalStore()..pending = true;
      store.saved.add(
        ScannedPage(
          originalBytes: bytes,
          processedBytes: bytes,
          corners: const [],
        ),
      );
      await pumpHome(tester, store: store);
      expect(find.text('Review interrupted'), findsOneWidget);
      expect(store.pending, isTrue);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(store.pending, isFalse);
      expect(find.byType(Card), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pumpHome(tester, store: store);
      expect(find.text('Review interrupted'), findsNothing);
      expect(find.byType(Card), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'camera review stays pending until the accepted page is saved',
    (tester) async {
      final store = _JournalStore()..saving = Completer<void>();
      picker.cameraPhoto = XFile(photo('capture').path);
      await pumpHome(tester, store: store);
      await tester.tap(find.byTooltip('Capture Image'));
      await waitForEditor(tester);
      expect(store.pending, isTrue);
      await accept(tester);
      expect(store.pending, isTrue);
      store.saving!.complete();
      await tester.pumpAndSettle();
      expect(store.pending, isFalse);
      expect(store.saved, hasLength(1));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'stopping a gallery review clears the marker',
    (tester) async {
      final store = _JournalStore();
      picker.galleryPhotos = [
        XFile(photo('one').path),
        XFile(photo('two').path),
      ];
      await pumpHome(tester, store: store);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      expect(store.pending, isTrue);
      await tester.tap(find.byTooltip('Stop importing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop importing'));
      await tester.pumpAndSettle();
      expect(store.pending, isFalse);
      expect(store.saved, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'canceling the system camera adds nothing and releases the picker lock',
    (tester) async {
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Capture Image'));
      await tester.pumpAndSettle();
      expect(picker.cameraCalls, 1);
      expect(find.byType(CornerAdjustScreen), findsNothing);
      expect(find.byType(Card), findsNothing);
      await tester.tap(find.byTooltip('Capture Image'));
      await tester.pumpAndSettle();
      expect(picker.cameraCalls, 2);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'camera review says Cancel, cleans its temp file, and does not reopen capture',
    (tester) async {
      final file = photo('capture');
      picker.cameraPhoto = XFile(file.path);
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Capture Image'));
      await waitForEditor(tester);
      final editor = tester.widget<CornerAdjustScreen>(
        find.byType(CornerAdjustScreen),
      );
      expect(editor.source, PageReviewSource.camera);
      expect(editor.isBatchImport, isFalse);
      expect(find.text('Retake'), findsNothing);
      expect(find.text('Skip image'), findsNothing);
      expect(file.existsSync(), isFalse);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Discard this scan?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byType(CornerAdjustScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard this scan?'), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byType(Card), findsNothing);
      expect(operations.exports, 0);
      expect(picker.cameraCalls, 1);
      picker.cameraPhoto = null;
      await tester.tap(find.byTooltip('Capture Image'));
      await tester.pumpAndSettle();
      expect(picker.cameraCalls, 2);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'single gallery review cancels without deleting the original',
    (tester) async {
      final file = photo('gallery');
      picker.galleryPhotos = [XFile(file.path)];
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      final editor = tester.widget<CornerAdjustScreen>(
        find.byType(CornerAdjustScreen),
      );
      expect(editor.source, PageReviewSource.gallery);
      expect(editor.isBatchImport, isFalse);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Skip image'), findsNothing);
      expect(find.text(_skipNotice), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(Card), findsNothing);
      expect(file.existsSync(), isTrue);
      expect(picker.galleryCalls, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Skip omits only this image and stale taps cannot dismiss the next review',
    (tester) async {
      final files = [for (var i = 0; i < 3; i++) photo('gallery-$i')];
      picker.galleryPhotos = files.map((file) => XFile(file.path)).toList();
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      final first = tester.widget<CornerAdjustScreen>(
        find.byType(CornerAdjustScreen),
      );
      expect(first.source, PageReviewSource.gallery);
      expect(first.isBatchImport, isTrue);
      expect(find.text(_skipNotice), findsOneWidget);
      final skip = tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Skip image'),
          )
          .onPressed!;
      final next = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Preview page'),
          )
          .onPressed!;
      skip();
      skip();
      next();
      await waitForEditor(tester, previousBytes: first.originalBytes);
      expect(find.text('Image 2 of 3'), findsOneWidget);
      expect(find.byType(CornerAdjustScreen), findsOneWidget);
      await accept(tester);
      await waitForEditor(tester);
      expect(find.text('Skip image'), findsOneWidget);
      await tester.tap(find.text('Skip image'));
      await tester.pumpAndSettle();
      expect(find.byType(CornerAdjustScreen), findsNothing);
      expect(find.byType(Card), findsOneWidget);
      expect(operations.exports, 1);
      expect(picker.galleryCalls, 1);
      expect(files.every((file) => file.existsSync()), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'mixed gallery intake reports each failure once and excludes skipped pages',
    (tester) async {
      final tiny = File('${directory.path}/tiny.png')
        ..writeAsBytesSync(img.encodePng(img.Image(width: 2, height: 2)));
      final invalid = File('${directory.path}/invalid.txt')
        ..writeAsStringSync('not an image');
      final original = photo('valid');
      picker.galleryPhotos = [
        XFile(tiny.path),
        XFile(invalid.path),
        XFile(tiny.path),
        XFile(original.path),
      ];
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      expect(find.text('Image 4 of 4'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.tap(find.text('Skip image'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.text(
          "3 images couldn't be added: 2 unsupported size, 1 unreadable.",
        ),
        findsOneWidget,
      );
      expect(find.byType(Card), findsNothing);
      expect(
        [tiny, invalid, original].every((file) => file.existsSync()),
        isTrue,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'a single unreadable image keeps its specific message',
    (tester) async {
      final invalid = File('${directory.path}/invalid.txt')
        ..writeAsStringSync('not an image');
      picker.galleryPhotos = [XFile(invalid.path)];
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await pumpUntilFound(tester, find.text('Could not read this photo.'));
      expect(invalid.existsSync(), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'skipping every selected image adds no pages and releases intake',
    (tester) async {
      picker.galleryPhotos = [
        XFile(photo('first').path),
        XFile(photo('last').path),
      ];
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      final first = tester.widget<CornerAdjustScreen>(
        find.byType(CornerAdjustScreen),
      );
      await tester.tap(find.text('Skip image'));
      await waitForEditor(tester, previousBytes: first.originalBytes);
      await tester.tap(find.text('Skip image'));
      await tester.pumpAndSettle();
      expect(find.byType(Card), findsNothing);
      expect(operations.exports, 0);
      picker.galleryPhotos = [];
      await tester.tap(find.byTooltip('Import from gallery'));
      await tester.pumpAndSettle();
      expect(picker.galleryCalls, 2);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'canceling an existing edit preserves the saved page and its settings',
    (tester) async {
      final page = ScannedPage(
        originalBytes: bytes,
        corners: _corners,
        processedBytes: bytes,
        filter: PageFilter.grayscale,
        brightness: 20,
        contrast: 1.2,
        rotationQuarterTurns: 1,
      );
      await pumpHome(tester, pages: [page]);
      await tester.tap(find.byType(Card));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit page'));
      await tester.pumpAndSettle();
      expect(find.text('Adjust appearance'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Edit page'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Skip image'), findsNothing);
      final cancel = tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Cancel'))
          .onPressed!;
      cancel();
      cancel();
      await tester.pumpAndSettle();
      expect(find.byType(Card), findsOneWidget);
      expect(operations.exports, 0);
      await tester.tap(find.byType(Card));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit page'));
      await tester.pumpAndSettle();
      final editor = tester.widget<CornerAdjustScreen>(
        find.byType(CornerAdjustScreen),
      );
      expect(editor.originalBytes, same(page.originalBytes));
      expect(editor.initialFilter, page.filter);
      expect(editor.initialBrightness, page.brightness);
      expect(editor.initialContrast, page.contrast);
      expect(editor.initialRotationQuarterTurns, page.rotationQuarterTurns);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final count in [1, 2]) {
    testWidgets(
      'recovered selection of $count images uses accurate actions and cleans owned files',
      (tester) async {
        final files = [for (var i = 0; i < count; i++) photo('recovered-$i')];
        picker.recoveredPhotos = files.map((file) => XFile(file.path)).toList();
        await pumpHome(tester);
        Uint8List? previousBytes;
        for (var i = 0; i < count; i++) {
          await waitForEditor(tester, previousBytes: previousBytes);
          final editor = tester.widget<CornerAdjustScreen>(
            find.byType(CornerAdjustScreen),
          );
          expect(editor.source, PageReviewSource.recovered);
          previousBytes = editor.originalBytes;
          expect(files[i].existsSync(), isFalse);
          await tester.tap(find.text(count > 1 ? 'Skip image' : 'Cancel'));
        }
        await tester.pumpAndSettle();
        expect(find.byType(CornerAdjustScreen), findsNothing);
        expect(find.byType(Card), findsNothing);
        expect(picker.cameraCalls + picker.galleryCalls, 0);
        expect(files.every((file) => !file.existsSync()), isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'recovered batch reports unreadable files and removes their cached copies',
    (tester) async {
      final files = [
        for (final name in ['first', 'second'])
          File('${directory.path}/$name.txt')
            ..writeAsStringSync('not an image'),
      ];
      picker.recoveredPhotos = files.map((file) => XFile(file.path)).toList();
      await pumpHome(tester);
      await pumpUntilFound(
        tester,
        find.text("2 images couldn't be added: 2 unreadable."),
      );
      expect(find.byType(SnackBar), findsOneWidget);
      expect(files.every((file) => !file.existsSync()), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  IconButton stopButton(WidgetTester tester) => tester.widget<IconButton>(
    find.widgetWithIcon(IconButton, Icons.stop_circle_outlined),
  );

  testWidgets(
    'batch review shows its position and Stop keeps accepted pages only',
    (tester) async {
      final files = [for (var i = 0; i < 4; i++) photo('stop-$i')];
      picker.galleryPhotos = files.map((file) => XFile(file.path)).toList();
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      expect(find.text('Image 1 of 4'), findsOneWidget);
      final first = tester.widget<CornerAdjustScreen>(
        find.byType(CornerAdjustScreen),
      );
      await accept(tester);

      await waitForEditor(tester, previousBytes: first.originalBytes);
      expect(find.text('Image 2 of 4'), findsOneWidget);
      final stop = stopButton(tester).onPressed!;
      stop();
      stop();
      await tester.pumpAndSettle();
      expect(find.text('Stop importing?'), findsOneWidget);
      await tester.tap(find.text('Stop importing'));
      await tester.pumpAndSettle();

      expect(find.byType(CornerAdjustScreen), findsNothing);
      expect(find.byType(Card), findsOneWidget);
      expect(operations.exports, 1);
      expect(
        find.text(
          'Import stopped. Pages already added were kept; the remaining '
          'images were not added.',
        ),
        findsOneWidget,
      );
      // Gallery originals belong to the user and must never be deleted.
      expect(files.every((file) => file.existsSync()), isTrue);

      picker.galleryPhotos = [];
      await tester.tap(find.byTooltip('Import from gallery'));
      await tester.pumpAndSettle();
      expect(picker.galleryCalls, 2);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Back during batch review stops the import instead of skipping',
    (tester) async {
      final files = [for (var i = 0; i < 3; i++) photo('back-$i')];
      picker.galleryPhotos = files.map((file) => XFile(file.path)).toList();
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      final first = tester.widget<CornerAdjustScreen>(
        find.byType(CornerAdjustScreen),
      );
      await accept(tester);
      await waitForEditor(tester, previousBytes: first.originalBytes);
      expect(find.text('Image 2 of 3'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Stop importing?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('Image 2 of 3'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop importing'));
      await tester.pumpAndSettle();

      expect(find.byType(CornerAdjustScreen), findsNothing);
      expect(find.byType(Card), findsOneWidget);
      expect(find.textContaining('Import stopped.'), findsOneWidget);
      expect(picker.galleryCalls, 1);
      expect(files.every((file) => file.existsSync()), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'the last batch image keeps Stop in place but disabled',
    (tester) async {
      picker.galleryPhotos = [
        XFile(photo('only-first').path),
        XFile(photo('only-last').path),
      ];
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      expect(stopButton(tester).onPressed, isNotNull);
      final stopRect = tester.getRect(find.byTooltip('Stop importing'));
      final canvasRect = tester.getRect(find.byType(CornerOverlay));
      final first = tester.widget<CornerAdjustScreen>(
        find.byType(CornerAdjustScreen),
      );
      await tester.tap(find.text('Skip image'));
      await waitForEditor(tester, previousBytes: first.originalBytes);
      expect(find.text('Image 2 of 2'), findsOneWidget);
      // Disabled rather than removed, so the app bar does not change on the
      // last image; Skip image still ends the batch.
      expect(stopButton(tester).onPressed, isNull);
      expect(tester.getRect(find.byTooltip('Stop importing')), stopRect);
      expect(tester.getRect(find.byType(CornerOverlay)), canvasRect);
      expect(find.text('Skip image'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Android gallery cleans returned copies on read and stop, preserving originals',
    (tester) async {
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final folder = Directory(
        '${directory.path}/3ced438e-f09e-4e8a-aec6-1f24eee347e1',
      )..createSync();
      final first = File('${folder.path}/copy.png')..writeAsBytesSync(bytes);
      final remaining = photo('scaled_unused');
      final original = photo('original');
      picker.galleryPhotos = [
        XFile(first.path),
        XFile(remaining.path),
        XFile(original.path),
      ];
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      expect(first.existsSync(), isFalse);
      expect(remaining.existsSync(), isTrue);
      await tester.tap(find.byTooltip('Stop importing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop importing'));
      for (var i = 0; i < 50 && remaining.existsSync(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(remaining.existsSync(), isFalse);
      expect(original.readAsBytesSync(), bytes);
      expect(find.byType(Card), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'stopping a recovered batch deletes the remaining app-owned files',
    (tester) async {
      final files = [for (var i = 0; i < 3; i++) photo('recovered-stop-$i')];
      picker.recoveredPhotos = files.map((file) => XFile(file.path)).toList();
      await pumpHome(tester);
      await waitForEditor(tester);
      expect(find.text('Image 1 of 3'), findsOneWidget);
      await tester.tap(find.byTooltip('Stop importing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop importing'));
      // Cleanup is real file IO, which needs real event-loop turns.
      for (var i = 0; i < 50 && files.any((file) => file.existsSync()); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.byType(CornerAdjustScreen), findsNothing);
      expect(find.byType(Card), findsNothing);
      expect(files.every((file) => !file.existsSync()), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'batch position is visible in appearance and Back returns to the same image',
    (tester) async {
      picker.galleryPhotos = [
        XFile(photo('appearance-first').path),
        XFile(photo('appearance-next').path),
      ];
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      await tester.tap(find.text('Preview page'));
      await tester.pumpAndSettle();
      expect(find.text('Image 1 of 2'), findsOneWidget);
      expect(find.text('Add page'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Image 1 of 2'), findsOneWidget);
      expect(find.text('Skip image'), findsOneWidget);
      await tester.tap(find.byTooltip('Stop importing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop importing'));
      await tester.pumpAndSettle();
      expect(find.byType(CornerAdjustScreen), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'large batch counts stay legible without scaling down on a narrow window',
    (tester) async {
      tester.view.physicalSize = const Size(240, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: CornerAdjustScreen(
            originalBytes: bytes,
            source: PageReviewSource.gallery,
            isBatchImport: true,
            batchPosition: 99,
            batchCount: 100,
            onStopImport: () {},
            operations: operations,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final title = find.byKey(const Key('batch_progress'));
      final paragraph = tester.renderObject<RenderParagraph>(title);
      expect(paragraph.didExceedMaxLines, isFalse);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: tester.widget<Text>(title).data!.length,
        ),
      );
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        expect(box.bottom, lessThanOrEqualTo(paragraph.size.height + 0.01));
        expect(box.right, lessThanOrEqualTo(paragraph.size.width + 0.01));
      }
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(FittedBox),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'single-image review shows no batch progress or Stop',
    (tester) async {
      picker.galleryPhotos = [XFile(photo('single').path)];
      await pumpHome(tester);
      await tester.tap(find.byTooltip('Import from gallery'));
      await waitForEditor(tester);
      expect(find.byKey(const Key('batch_progress')), findsNothing);
      expect(find.byTooltip('Stop importing'), findsNothing);
      expect(find.text('Adjust corners'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final size in [const Size(320, 568), const Size(640, 300)]) {
    testWidgets('batch guidance fits $size at 200% text', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: CornerAdjustScreen(
            originalBytes: bytes,
            source: PageReviewSource.gallery,
            isBatchImport: true,
            batchPosition: 2,
            batchCount: 5,
            onStopImport: () {},
            operations: operations,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(_skipNotice), findsOneWidget);
      // The title wraps with the requested text scaling instead of shrinking.
      expect(find.text('Image 2 of 5').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Stop importing').hitTestable(), findsOneWidget);
      expect(find.text('Skip image'), findsOneWidget);
      await tester.ensureVisible(find.text('Skip image'));
      await tester.pumpAndSettle();
      expect(find.text('Skip image').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
