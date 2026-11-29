import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/admin/vendor_application_repository.dart';
import 'package:what2eat_starter/features/authentication/vendor_application_status_page.dart';

import 'support/vendor_application_fixture.dart';

final _rejectedApplication = sampleApplication(
  'mine',
  business: 'Roti Corner',
  status: ApplicationReviewStatus.rejected,
  rejectionReason: 'IC back photo is blurry.',
  documents: [
    for (final d in verifiedRequiredDocuments)
      d.type == 'ic_back'
          ? VendorApplicationDocument(
              id: 'bad-ic',
              type: 'ic_back',
              path: 'u/ic_back.jpg',
              status: DocumentReviewStatus.rejected,
              reviewNote: 'Too blurry to read',
            )
          : d,
  ],
  history: [
    VendorStatusEvent(event: 'submitted', at: DateTime(2026, 11, 20)),
    VendorStatusEvent(
      event: 'rejected',
      at: DateTime(2026, 11, 21),
      note: 'IC back photo is blurry.',
    ),
  ],
);

/// A real PNG, so picked photos decode like on a phone.
final _photo = File('test/fixtures/profile-test.png').readAsBytesSync();

/// Picks one photo, or three when several are allowed.
Future<List<Uint8List>> _pickPhotos({required bool multiple}) async =>
    multiple ? [_photo, _photo, _photo] : [_photo];

Future<void> openStatus(
  WidgetTester tester,
  FakeVendorSelfRepository repository, {
  PhotoPicker? pickPhoto,
  double width = 411,
  double scale = 1,
}) async {
  tester.view.physicalSize = Size(width, 891);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: VendorApplicationStatusPage(
        repository: repository,
        pickPhoto: pickPhoto ?? _pickPhotos,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> scrollTo(WidgetTester tester, Finder target, String list) async {
  await tester.scrollUntilVisible(
    target,
    300,
    scrollable: find
        .descendant(
          of: find.byKey(ValueKey(list)),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> tapIn(WidgetTester tester, String key, String list) async {
  final target = find.byKey(ValueKey(key));
  await scrollTo(tester, target, list);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> openResubmit(WidgetTester tester) =>
    tapIn(tester, 'fix-and-resubmit', 'status-list');

Future<void> submit(WidgetTester tester) =>
    tapIn(tester, 'resubmit-application', 'resubmit-list');

void main() {
  testWidgets('A pending application shows that it is waiting for review', (
    tester,
  ) async {
    await openStatus(
      tester,
      FakeVendorSelfRepository(
        sampleApplication(
          'mine',
          business: 'Roti Corner',
          history: [
            VendorStatusEvent(event: 'submitted', at: DateTime(2026, 11, 20)),
          ],
        ),
      ),
    );
    expect(find.text('Waiting for review'), findsOneWidget);
    expect(find.text('Roti Corner'), findsOneWidget);
    expect(find.byKey(const ValueKey('fix-and-resubmit')), findsNothing);
    expect(find.text('Application submitted'), findsOneWidget);
  });

  testWidgets('A rejected application shows the reason and document notes', (
    tester,
  ) async {
    await openStatus(tester, FakeVendorSelfRepository(_rejectedApplication));
    expect(find.text('Application not approved'), findsOneWidget);
    expect(find.byKey(const ValueKey('rejection-reason-text')), findsOneWidget);
    expect(find.text('• IC Photo — Back: Too blurry to read'), findsOneWidget);
    expect(find.byKey(const ValueKey('fix-and-resubmit')), findsOneWidget);
  });

  testWidgets('Every document type can be replaced, not only rejected ones', (
    tester,
  ) async {
    await openStatus(tester, FakeVendorSelfRepository(_rejectedApplication));
    await openResubmit(tester);
    for (final type in vendorDocumentTypes) {
      final slot = find.byKey(ValueKey('choose-photo-${type.type}'));
      await scrollTo(tester, slot, 'resubmit-list');
      expect(slot, findsOneWidget, reason: type.type);
    }
    expect(find.text('Rejected: Too blurry to read'), findsOneWidget);
    expect(find.text('Verified'), findsNWidgets(4));
    expect(find.text('Not provided · Optional'), findsNWidgets(2));
  });

  testWidgets('The rejected document must be replaced before resubmitting', (
    tester,
  ) async {
    final repo = FakeVendorSelfRepository(_rejectedApplication);
    await openStatus(tester, repo);
    await openResubmit(tester);
    await submit(tester);
    expect(
      find.text('Choose new photos for: IC Photo — Back.'),
      findsOneWidget,
    );
    expect(repo.resubmissions, isEmpty);
    expect(repo.replaced, isEmpty);
  });

  testWidgets('Resubmit can change documents, logo, details and universities', (
    tester,
  ) async {
    final repo = FakeVendorSelfRepository(_rejectedApplication);
    await openStatus(tester, repo);
    await openResubmit(tester);
    // The rejected IC, a verified selfie, an optional SSM, 3 kitchen photos.
    await tapIn(tester, 'choose-photo-ic_back', 'resubmit-list');
    await tapIn(tester, 'choose-photo-selfie', 'resubmit-list');
    await tapIn(tester, 'choose-photo-ssm', 'resubmit-list');
    await tapIn(tester, 'choose-photo-kitchen', 'resubmit-list');
    expect(find.text('3 new photos chosen'), findsOneWidget);
    await tapIn(tester, 'choose-logo', 'resubmit-list');
    await tester.enterText(
      find.byKey(const ValueKey('business-description')),
      'Fresh roti canai and teh tarik for the morning crowd.',
    );
    await tapIn(tester, 'university-uni-um', 'resubmit-list');
    await submit(tester);
    expect(repo.replaced, {'ic_back': 1, 'selfie': 1, 'ssm': 1, 'kitchen': 3});
    expect(repo.logoUploads, 1);
    final sent = repo.resubmissions.single;
    expect(sent.name, 'Roti Corner');
    expect(
      sent.description,
      'Fresh roti canai and teh tarik for the morning crowd.',
    );
    expect(sent.logoUrl, 'https://example.test/vendor-logos/new-logo.jpg');
    expect(sent.universityIds, unorderedEquals(['uni-utm', 'uni-um']));
    expect(
      find.text('Application resubmitted. We emailed you a receipt.'),
      findsOneWidget,
    );
    expect(find.text('Resubmitted, waiting for review'), findsOneWidget);
  });

  testWidgets('Unchanged logo and universities are kept as they are', (
    tester,
  ) async {
    final repo = FakeVendorSelfRepository(_rejectedApplication);
    await openStatus(tester, repo);
    await openResubmit(tester);
    await tapIn(tester, 'choose-photo-ic_back', 'resubmit-list');
    await submit(tester);
    expect(repo.replaced, {'ic_back': 1});
    expect(repo.logoUploads, 0);
    expect(repo.resubmissions.single.logoUrl, isNull);
    expect(repo.resubmissions.single.universityIds, isNull);
  });

  testWidgets('At least one university must stay selected', (tester) async {
    final repo = FakeVendorSelfRepository(_rejectedApplication);
    await openStatus(tester, repo);
    await openResubmit(tester);
    await tapIn(tester, 'choose-photo-ic_back', 'resubmit-list');
    await tapIn(tester, 'university-uni-utm', 'resubmit-list');
    await submit(tester);
    expect(find.text('Select at least one university.'), findsOneWidget);
    expect(repo.resubmissions, isEmpty);
  });

  testWidgets('A failed resubmit keeps already uploaded photos', (
    tester,
  ) async {
    final repo = FakeVendorSelfRepository(_rejectedApplication)
      ..resubmitFailure = const VendorApplicationFailure(
        'Replace every rejected document before resubmitting.',
      );
    await openStatus(tester, repo);
    await openResubmit(tester);
    await tapIn(tester, 'choose-photo-ic_back', 'resubmit-list');
    await submit(tester);
    expect(find.byKey(const ValueKey('resubmit-error')), findsOneWidget);
    expect(repo.replaced, {'ic_back': 1});
    // Retrying does not upload the same photo again.
    repo
      ..resubmitFailure = null
      ..replaced.clear();
    await submit(tester);
    expect(repo.replaced, isEmpty);
    expect(repo.resubmissions, hasLength(1));
  });

  testWidgets('A missing required document must be added', (tester) async {
    final repo = FakeVendorSelfRepository(
      sampleApplication(
        'mine',
        status: ApplicationReviewStatus.rejected,
        rejectionReason: 'Selfie missing.',
        documents: [
          for (final d in verifiedRequiredDocuments)
            if (d.type != 'selfie') d,
        ],
      ),
    );
    await openStatus(tester, repo);
    await openResubmit(tester);
    expect(find.text('Missing · Required'), findsOneWidget);
    await submit(tester);
    expect(find.text('Choose new photos for: Selfie with IC.'), findsOneWidget);
    await tapIn(tester, 'choose-photo-selfie', 'resubmit-list');
    await submit(tester);
    expect(repo.replaced, {'selfie': 1});
    expect(repo.resubmissions, hasLength(1));
  });

  testWidgets('A photo the picker refuses shows an error', (tester) async {
    await openStatus(
      tester,
      FakeVendorSelfRepository(_rejectedApplication),
      pickPhoto: ({required bool multiple}) async =>
          throw const VendorApplicationFailure(
            'Select images smaller than 10 MB.',
          ),
    );
    await openResubmit(tester);
    await tapIn(tester, 'choose-photo-ic_back', 'resubmit-list');
    expect(find.text('Select images smaller than 10 MB.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Business details are validated before resubmitting', (
    tester,
  ) async {
    final repo = FakeVendorSelfRepository(
      sampleApplication(
        'mine',
        status: ApplicationReviewStatus.rejected,
        documents: verifiedRequiredDocuments,
      ),
    );
    await openStatus(tester, repo);
    await openResubmit(tester);
    await tester.enterText(
      find.byKey(const ValueKey('business-description')),
      'Too short',
    );
    await submit(tester);
    expect(
      find.text('Description needs at least 20 characters.'),
      findsOneWidget,
    );
    expect(repo.resubmissions, isEmpty);
  });

  testWidgets('A field scrolled out of view is still validated', (
    tester,
  ) async {
    final repo = FakeVendorSelfRepository(
      sampleApplication(
        'mine',
        status: ApplicationReviewStatus.rejected,
        documents: verifiedRequiredDocuments,
      ),
    );
    await openStatus(tester, repo, width: 411, scale: 2);
    await openResubmit(tester);
    final name = find.byKey(const ValueKey('business-name'));
    await scrollTo(tester, name, 'resubmit-list');
    await tester.enterText(name, 'X');
    await submit(tester);
    expect(repo.resubmissions, isEmpty);
    expect(
      find.text('Business name needs at least 2 characters.'),
      findsOneWidget,
    );
  });

  testWidgets('Load errors can be retried', (tester) async {
    final repo = FakeVendorSelfRepository(_rejectedApplication)
      ..loadFailure = const VendorApplicationFailure('Offline.');
    await openStatus(tester, repo);
    expect(find.text('Offline.'), findsOneWidget);
    repo.loadFailure = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Application not approved'), findsOneWidget);
    expect(repo.loads, 2);
  });

  for (final size in [(320.0, 1.6), (411.0, 2.0)]) {
    testWidgets('Status and resubmit screens fit ${size.$1} at ${size.$2}x', (
      tester,
    ) async {
      await openStatus(
        tester,
        FakeVendorSelfRepository(_rejectedApplication),
        width: size.$1,
        scale: size.$2,
      );
      expect(tester.takeException(), isNull);
      await openResubmit(tester);
      await tapIn(tester, 'choose-photo-kitchen', 'resubmit-list');
      await tapIn(tester, 'choose-logo', 'resubmit-list');
      await scrollTo(
        tester,
        find.byKey(const ValueKey('resubmit-application')),
        'resubmit-list',
      );
      expect(tester.takeException(), isNull);
    });
  }
}
