import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/admin/admin_universities_page.dart';
import 'package:what2eat_starter/features/admin/vendor_application_repository.dart';

import 'support/vendor_application_fixture.dart';

Future<FakeAdminUniversitiesRepository> openUniversities(
  WidgetTester tester, {
  FakeAdminUniversitiesRepository? repository,
  double width = 411,
  double scale = 1,
}) async {
  final repo = repository ?? FakeAdminUniversitiesRepository();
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
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: AdminUniversitiesPage(repository: repo),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Future<void> openMenu(WidgetTester tester, String code) async {
  final menu = find.byKey(ValueKey('university-menu-$code'));
  await tester.ensureVisible(menu);
  await tester.tap(menu);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Lists real universities with usage and status, Other last', (
    tester,
  ) async {
    await openUniversities(tester);
    expect(find.text('4 universities · 3 offered'), findsOneWidget);
    expect(find.text('2 students · 3 vendors'), findsOneWidget);
    expect(find.text('UTM · Johor'), findsOneWidget);
    expect(find.text('Turned off'), findsOneWidget);
    final names = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .where(
          (d) => const [
            'Old Campus College',
            'Universiti Sains Malaysia',
            'Universiti Teknologi Malaysia',
            'Other university',
          ].contains(d),
        )
        .toList();
    expect(names.last, 'Other university');
  });

  testWidgets('Adding validates the name and code, then saves', (tester) async {
    final repo = await openUniversities(tester);
    await tester.tap(find.byKey(const ValueKey('add-university')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-add-university')));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a university name with at least 3 characters.'),
      findsOneWidget,
    );
    // Duplicate name (any case) and duplicate / reserved code.
    await tester.enterText(
      find.byKey(const ValueKey('university-name')),
      'universiti sains malaysia',
    );
    await tester.enterText(
      find.byKey(const ValueKey('university-code')),
      'UTM',
    );
    await tester.pumpAndSettle();
    expect(
      find.text('This university is already in the list.'),
      findsOneWidget,
    );
    expect(
      find.text('Another university already uses this code.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('university-code')),
      'other',
    );
    await tester.pumpAndSettle();
    expect(find.text('This code is reserved.'), findsOneWidget);
    expect(repo.added, isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('university-name')),
      '  Universiti   Teknologi MARA ',
    );
    await tester.enterText(
      find.byKey(const ValueKey('university-code')),
      'UiTM',
    );
    await tester.enterText(
      find.byKey(const ValueKey('university-state')),
      'Selangor',
    );
    await tester.tap(find.byKey(const ValueKey('confirm-add-university')));
    await tester.pumpAndSettle();
    expect(repo.added.single, (
      name: 'Universiti Teknologi MARA',
      code: 'uitm',
      state: 'Selangor',
    ));
    expect(find.text('Universiti Teknologi MARA was added.'), findsOneWidget);
    expect(find.text('5 universities · 4 offered'), findsOneWidget);
  });

  testWidgets('Tapping a university edits it; Other keeps its code', (
    tester,
  ) async {
    final repo = await openUniversities(tester);
    await tester.tap(find.text('Universiti Sains Malaysia'));
    await tester.pumpAndSettle();
    expect(find.text('Edit university'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('university-state')),
      'Pulau Pinang',
    );
    await tester.tap(find.byKey(const ValueKey('confirm-add-university')));
    await tester.pumpAndSettle();
    expect(repo.updated.single.$1, 'u-usm');
    expect(repo.updated.single.$2.state, 'Pulau Pinang');
    final other = find.text('Other university');
    await tester.ensureVisible(other);
    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('university-code')))
          .enabled,
      isFalse,
    );
  });

  testWidgets('Turning off and on asks first and updates the badge', (
    tester,
  ) async {
    final repo = await openUniversities(tester);
    await openMenu(tester, 'utm');
    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect(find.textContaining('keep it'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-toggle-university')));
    await tester.pumpAndSettle();
    expect(repo.toggled.single, ('u-utm', false));
    expect(
      find.text('Universiti Teknologi Malaysia was turned off.'),
      findsOneWidget,
    );
    expect(find.text('Turned off'), findsNWidgets(2));
    await openMenu(tester, 'old');
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-toggle-university')));
    await tester.pumpAndSettle();
    expect(repo.toggled.last, ('u-old', true));
  });

  testWidgets('Only unused universities can be deleted; Other is protected', (
    tester,
  ) async {
    final repo = await openUniversities(tester);
    // In use: no delete.
    await openMenu(tester, 'utm');
    expect(find.text('Delete'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    // Other: no turn off, no delete.
    await openMenu(tester, 'other');
    expect(find.text('Turn off'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    // Unused: can be deleted after confirming.
    await openMenu(tester, 'usm');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-remove-university')));
    await tester.pumpAndSettle();
    expect(repo.deleted, ['u-usm']);
    expect(find.text('Universiti Sains Malaysia'), findsNothing);
  });

  testWidgets('Save errors stay in the dialog; load errors can be retried', (
    tester,
  ) async {
    final repo = FakeAdminUniversitiesRepository()
      ..saveFailure = const VendorApplicationFailure(
        'Another university already uses this short code.',
      );
    await openUniversities(tester, repository: repo);
    await tester.tap(find.byKey(const ValueKey('add-university')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('university-name')),
      'New Campus',
    );
    await tester.enterText(find.byKey(const ValueKey('university-code')), 'nc');
    await tester.tap(find.byKey(const ValueKey('confirm-add-university')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('university-error')), findsOneWidget);
    expect(find.text('Add university'), findsOneWidget);
  });

  testWidgets('A failed load shows a retry', (tester) async {
    final repo = FakeAdminUniversitiesRepository()
      ..failure = const VendorApplicationFailure('Offline.');
    await openUniversities(tester, repository: repo);
    expect(find.text('Offline.'), findsOneWidget);
    repo.failure = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('4 universities · 3 offered'), findsOneWidget);
  });

  for (final size in [(320.0, 2.0), (411.0, 1.4)]) {
    testWidgets('Fits ${size.$1} wide at ${size.$2}x text', (tester) async {
      await openUniversities(tester, width: size.$1, scale: size.$2);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('add-university')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-add-university')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
