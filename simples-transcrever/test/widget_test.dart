import 'package:flutter_test/flutter_test.dart';
import 'package:simples_transcrever/main.dart';

void main() {
  testWidgets('exibe os dois botões', (tester) async {
    await tester.pumpWidget(const SimplesTranscreverApp());
    expect(find.text('Começar a ouvir'), findsOneWidget);
    expect(find.text('Parar de ouvir'), findsOneWidget);
  });
}
