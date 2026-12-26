import 'package:chess_ascendra/shared/widgets/ascendra_backdrop.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'AscendraLaunch selects one image per orientation and honors reduced motion',
    (tester) async {
      for (final portrait in [true, false]) {
        final size = portrait ? const Size(360, 800) : const Size(1280, 720);
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: size, disableAnimations: true),
            child: const AscendraLaunch(),
          ),
        );
        final image = tester.widget<Image>(find.byType(Image));
        final asset = (image.image as AssetImage).assetName;
        expect(
          asset,
          endsWith(portrait ? 'ascendra-launch-mobile.webp' : 'ascendra-launch-desktop.webp'),
        );
        final loader = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        expect(loader.value, 1);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
