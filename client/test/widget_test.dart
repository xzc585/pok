import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/main.dart';

void main() {
  testWidgets('App loads lobby', (tester) async {
    await tester.pumpWidget(const PokApp());
    expect(find.text('POK'), findsOneWidget);
  });
}
