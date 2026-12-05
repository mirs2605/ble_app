import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mirs_ble_app/models/cleaning_zone.dart';
import 'package:mirs_ble_app/models/send_button_state.dart';
import 'package:mirs_ble_app/services/ble_connection.dart';
import 'package:mirs_ble_app/widgets/ble_tabs.dart';

Widget buildTab({
  List<MapPoint> selection = const [],
  ValueChanged<List<MapPoint>>? onSendPolygon,
  bool Function(List<MapPoint>)? canSend,
}) {
  return MaterialApp(
    home: Scaffold(
      body: BleValuesTab(
        status: BleStatus.connected,
        statusAnnouncement: null,
        notice: null,
        selectedMapPoints: selection,
        onSendPolygon: onSendPolygon ?? (_) {},
        canSendPolygon: canSend ?? (_) => true,
        onStatusPressed: () {},
        sendButtonState: SendButtonState.ready,
      ),
    ),
  );
}

void main() {
  testWidgets('地図選択の確定でフォームが同期される', (tester) async {
    await tester.pumpWidget(buildTab());

    const selection = [
      MapPoint(x: 2, y: 1),
      MapPoint(x: 3.5, y: 1.25),
      MapPoint(x: 5, y: 2.5),
      MapPoint(x: 4.75, y: 4),
      MapPoint(x: 3.25, y: 4.5),
      MapPoint(x: 1.5, y: 3),
    ];
    List<MapPoint>? sent;
    await tester.pumpWidget(
      buildTab(
        selection: selection,
        onSendPolygon: (polygon) => sent = polygon,
      ),
    );

    final fields = tester
        .widgetList<TextFormField>(find.byType(TextFormField))
        .toList();
    expect(fields, hasLength(selection.length * 2));
    for (var i = 0; i < selection.length; i++) {
      expect(double.parse(fields[i * 2].controller!.text), selection[i].x);
      expect(double.parse(fields[i * 2 + 1].controller!.text), selection[i].y);
    }
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    expect(sent, selection);
  });
}
