import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/components/common/setting_widgets.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'settings tracks fill their row and accept drag in $brightness',
      (tester) async {
        for (final volume in [true, false]) {
          final maximum = volume ? 1.0 : 100.0;
          var value = volume ? maximum : 0.0;
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 300,
                    child: StatefulBuilder(
                      builder: (context, update) => AppSettingSlider(
                        key: ValueKey(volume),
                        title: volume ? '应用音量' : '面板透明度',
                        min: 0,
                        max: maximum,
                        divisions: volume ? 20 : 100,
                        value: value,
                        valueText: '${(100 * value / maximum).round()}%',
                        onChanged: (next) => update(() => value = next),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final track = find.descendant(
            of: find.byType(MiuixSlider),
            matching: find.byType(CustomPaint),
          );
          final bounds = tester.getRect(track);
          expect(bounds.width, greaterThan(250));
          final start = Offset(
            volume ? bounds.right - 16 : bounds.left + 16,
            bounds.center.dy,
          );
          await tester.dragFrom(start, bounds.center - start);
          await tester.pumpAndSettle();
          expect(value / maximum, closeTo(.5, .12));
        }
      },
    );
  }
}
