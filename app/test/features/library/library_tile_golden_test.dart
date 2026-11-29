// T-062: tiles that have no thumbnail yet, in both themes.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/ui/ui.dart';

import '../../ui/golden_helpers.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final b in Brightness.values) {
    testWidgets('thumbnail placeholders golden (${b.name})', (t) async {
      await t.binding.setSurfaceSize(const Size(400, 260));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: b == Brightness.light
              ? StorizeTheme.light()
              : StorizeTheme.dark(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  for (final w in [
                    const StoryThumb(semanticLabel: 'photo story'),
                    const StoryThumb(
                      semanticLabel: 'video story',
                      isVideo: true,
                      duration: Duration(seconds: 12),
                    ),
                    const PostThumb(
                      semanticLabel: 'carousel',
                      carouselCount: 3,
                    ),
                    const PostThumb(
                      semanticLabel: 'video post',
                      isVideo: true,
                    ),
                  ])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Center(child: w),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/tile_placeholders_${b.name}.png'),
      );
    });
  }
}
