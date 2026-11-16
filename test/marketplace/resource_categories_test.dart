import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skilltrack/core/constants/content_options.dart';
import 'package:skilltrack/features/educational_content/views/resource_editor.dart';
import 'package:skilltrack/features/educational_content/views/content_screen.dart';
import 'package:skilltrack/features/educational_content/models/learning_resource.dart';
import 'content_test.dart' show FakeContentRepository, sample;

class CategoryContent extends FakeContentRepository {
  String? filteredCategory;
  @override
  Future<List<LearningResource>> list({
    required bool mine,
    required String search,
    String? category,
    String? level,
    String? kind,
    required int offset,
  }) async {
    filteredCategory = category;
    return [sample];
  }
}

void main() {
  test(
    'categories are unique and retain supported values and exclude retired categories',
    () {
      expect(contentCategories.toSet().length, contentCategories.length);
      for (final value in [
        'Programming',
        'Cyber Security',
        'Cloud Computing',
        'Data Science',
        'Mobile Application Design',
        'Design',
        'Other',
      ]) {
        expect(contentCategories, contains(value));
      }
      for (final duplicate in [
        'Business',
        'Languages',
        'Music',
        'Lifestyle',
        'Cybersecurity',
        'DevOps & Cloud',
        'Data Science & AI',
        'Mobile App Development',
      ]) {
        expect(contentCategories, isNot(contains(duplicate)));
      }
    },
  );
  testWidgets(
    'retired resource category requires replacement and retains inputs',
    (tester) async {
      final repo = CategoryContent();
      final legacy = LearningResource.fromJson({
        'id': sample.id,
        'author_id': sample.authorId,
        'author_name': sample.authorName,
        'title': sample.title,
        'summary': sample.summary,
        'category': 'Business',
        'difficulty': sample.level,
        'kind': sample.kind,
        'body': sample.body,
        'external_url': sample.link,
        'tags': sample.tags,
        'status': sample.status,
      });
      await tester.pumpWidget(
        MaterialApp(
          home: ResourceEditor(
            repository: repo,
            resource: legacy,
            canPublish: true,
          ),
        ),
      );
      expect(
        find.text('Previous category: Business. Select a supported category.'),
        findsOneWidget,
      );
      final dropdown = tester
          .widgetList<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .firstWhere((w) => w.decoration.labelText == 'Skill category');
      final button = tester
          .widgetList<DropdownButton<String>>(
            find.byType(DropdownButton<String>),
          )
          .first;
      expect(button.items!.any((item) => item.value == 'Business'), isFalse);
      await tester.ensureVisible(find.text('Save resource'));
      await tester.tap(find.text('Save resource'));
      await tester.pumpAndSettle();
      expect(repo.saved, isNull);
      expect(
        find.text('Choose one of the updated skill categories.'),
        findsOneWidget,
      );
      expect(find.text(sample.title), findsOneWidget);
      dropdown.onChanged!('Other');
      await tester.pump();
      await tester.ensureVisible(find.text('Save resource'));
      await tester.tap(find.text('Save resource'));
      await tester.pumpAndSettle();
      expect(repo.saved?['category'], 'Other');
      expect(repo.saved?['title'], sample.title);
      expect(tester.takeException(), isNull);
    },
  );
  for (final category in contentCategories) {
    testWidgets('editor saves and Library filters $category', (tester) async {
      final repo = CategoryContent();
      await tester.pumpWidget(
        MaterialApp(
          home: ResourceEditor(
            repository: repo,
            resource: sample,
            canPublish: true,
          ),
        ),
      );
      final dropdown = tester
          .widgetList<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .firstWhere((w) => w.decoration.labelText == 'Skill category');
      dropdown.onChanged!(category);
      await tester.pump();
      await tester.ensureVisible(find.text('Save resource'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save resource'));
      await tester.pumpAndSettle();
      expect(repo.saved?['category'], category);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: ContentScreen(repository: repo, initialCategory: category),
        ),
      );
      await tester.pumpAndSettle();
      expect(repo.filteredCategory, category);
      expect(tester.takeException(), isNull);
    });
  }
}
