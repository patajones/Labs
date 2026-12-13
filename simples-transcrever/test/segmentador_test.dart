import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simples_transcrever/segmentador.dart';

/// Gera PCM 16 bits: tom de 220 Hz com amplitude [amp] (0 = silêncio).
Uint8List pcm(double segundos, double amp) {
  final n = (segundos * taxaAmostragem).round();
  final b = ByteData(n * 2);
  final r = math.Random(1);
  for (var i = 0; i < n; i++) {
    final v =
        amp * math.sin(i * 2 * math.pi * 220 / taxaAmostragem) +
        (r.nextDouble() - 0.5) * 0.004;
    b.setInt16(i * 2, (v * 32767).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

List<TrechoCortado> processar(Segmentador s, List<Uint8List> partes) {
  final out = <TrechoCortado>[];
  for (final p in partes) {
    // Pedaços de tamanho ímpar para testar a junção de bytes.
    for (var i = 0; i < p.length; i += 3201) {
      out.addAll(
        s.adicionar(Uint8List.sublistView(p, i, math.min(i + 3201, p.length))),
      );
    }
  }
  final resto = s.finalizar();
  if (resto != null) out.add(resto);
  return out;
}

void main() {
  test('corta nas pausas e limita trechos a 20 s', () {
    var quadros = 0;
    final s = Segmentador(aoQuadro: (_, _) => quadros++);
    final trechos = processar(s, [
      pcm(1, 0),
      pcm(3, 0.3),
      pcm(1, 0),
      pcm(4, 0.3),
      pcm(1.5, 0),
      pcm(25, 0.3),
    ]);
    expect(trechos.length, 4);
    expect(
      trechos[2].audio.length,
      lessThanOrEqualTo(20 * taxaAmostragem + Segmentador.quadro),
    );
    for (final t in trechos) {
      expect(t.fim - t.inicio, t.audio.length);
    }
    for (var i = 1; i < trechos.length; i++) {
      expect(trechos[i].inicio, greaterThanOrEqualTo(trechos[i - 1].fim));
    }
    expect(quadros, s.posicao ~/ Segmentador.quadro);
  });

  test('silêncio puro não gera trechos', () {
    expect(processar(Segmentador(), [pcm(10, 0)]), isEmpty);
  });
}
