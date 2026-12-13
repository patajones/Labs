import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simples_transcrever/main.dart';

void main() {
  testWidgets('exibe os botões dos dois modos', (tester) async {
    await tester.pumpWidget(const SimplesTranscreverApp());
    expect(find.byKey(const Key('botao-segurar')), findsOneWidget);
    expect(find.byKey(const Key('botao-continuo')), findsOneWidget);
    expect(find.text('Segure para falar'), findsOneWidget);
    expect(find.text('Ouvir direto'), findsOneWidget);
    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.byIcon(Icons.graphic_eq), findsOneWidget);
  });
}
