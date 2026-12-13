import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'segmentador.dart';

/// Situação de um trecho cortado.
enum EstadoTrecho { naFila, transcrevendo, transcrito, semTexto }

/// Trecho exibido na linha do tempo (posições em amostras).
class TrechoVisual {
  TrechoVisual(this.inicio, this.fim);

  final int inicio;
  final int fim;
  EstadoTrecho estado = EstadoTrecho.naFila;
}

/// Barra de volume de ~90 ms.
class BarraVolume {
  const BarraVolume(this.inicio, this.rms, this.fala);

  final int inicio;
  final double rms;
  final bool fala;
}

/// Linha do tempo: volume ao vivo, cortes nas pausas e estado de cada trecho.
class LinhaDoTempo extends StatelessWidget {
  const LinhaDoTempo({
    super.key,
    required this.barras,
    required this.trechos,
    required this.posicaoAtual,
    required this.inicioGravando,
    required this.ouvindo,
  });

  final List<BarraVolume> barras;
  final List<TrechoVisual> trechos;
  final int posicaoAtual;

  /// Início do trecho sendo gravado agora (null se não houver fala nele).
  final int? inicioGravando;
  final bool ouvindo;

  /// Janela visível.
  static const janela = 20 * taxaAmostragem;

  @override
  Widget build(BuildContext context) {
    final cores = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 92,
          decoration: BoxDecoration(
            color: cores.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: CustomPaint(
              painter: _Pintor(
                barras: barras,
                trechos: trechos,
                posicaoAtual: posicaoAtual,
                inicioGravando: inicioGravando,
                ouvindo: ouvindo,
                cores: cores,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 12,
          children: [
            _legenda(cores.primary, 'fala'),
            _legenda(Colors.grey.shade400, 'na fila'),
            _legenda(Colors.amber.shade600, 'transcrevendo'),
            _legenda(Colors.green.shade600, 'transcrito'),
          ],
        ),
      ],
    );
  }

  static Widget _legenda(Color cor, String texto) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: cor,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 4),
      Text(texto, style: const TextStyle(fontSize: 11)),
    ],
  );
}

class _Pintor extends CustomPainter {
  _Pintor({
    required this.barras,
    required this.trechos,
    required this.posicaoAtual,
    required this.inicioGravando,
    required this.ouvindo,
    required this.cores,
  });

  final List<BarraVolume> barras;
  final List<TrechoVisual> trechos;
  final int posicaoAtual;
  final int? inicioGravando;
  final bool ouvindo;
  final ColorScheme cores;

  @override
  void paint(Canvas canvas, Size size) {
    const alturaTrechos = 14.0;
    final alturaOnda = size.height - alturaTrechos - 10;
    final inicioJanela = posicaoAtual - LinhaDoTempo.janela;
    double x(int amostra) =>
        (amostra - inicioJanela) / LinhaDoTempo.janela * size.width;

    // Barras de volume (escala raiz quadrada para realçar voz baixa).
    final larguraBarra = math.max(
      1.0,
      Segmentador.quadro * 3 / LinhaDoTempo.janela * size.width - 1,
    );
    final pFala = Paint()..color = cores.primary;
    final pSilencio = Paint()..color = Colors.grey.shade400;
    final meio = 4 + alturaOnda / 2;
    for (final b in barras) {
      final bx = x(b.inicio);
      if (bx < -larguraBarra) continue;
      final h = (math.sqrt(b.rms / 0.3).clamp(0.03, 1.0)) * alturaOnda;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(bx + larguraBarra / 2, meio),
            width: larguraBarra,
            height: h,
          ),
          const Radius.circular(1),
        ),
        b.fala ? pFala : pSilencio,
      );
    }

    // Trechos e linhas de corte.
    final yTrecho = size.height - alturaTrechos - 3;
    final pCorte = Paint()
      ..color = cores.onSurface.withValues(alpha: 0.55)
      ..strokeWidth = 1.5;
    for (final t in trechos) {
      final x0 = x(t.inicio), x1 = x(t.fim);
      if (x1 < 0) continue;
      final cor = switch (t.estado) {
        EstadoTrecho.naFila => Colors.grey.shade400,
        EstadoTrecho.transcrevendo => Colors.amber.shade600,
        EstadoTrecho.transcrito => Colors.green.shade600,
        EstadoTrecho.semTexto => Colors.green.shade200,
      };
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(x0 + 1, yTrecho, x1 - 1, yTrecho + alturaTrechos),
          const Radius.circular(3),
        ),
        Paint()..color = cor,
      );
      // Linha tracejada no ponto de corte (fim do trecho).
      for (var y = 2.0; y < yTrecho; y += 6) {
        canvas.drawLine(Offset(x1, y), Offset(x1, y + 3), pCorte);
      }
    }

    // Trecho que está sendo gravado agora (contorno).
    if (ouvindo && inicioGravando != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            math.max(0, x(inicioGravando!)) + 1,
            yTrecho,
            size.width - 1,
            yTrecho + alturaTrechos,
          ),
          const Radius.circular(3),
        ),
        Paint()
          ..color = cores.primary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _Pintor old) => true;
}
