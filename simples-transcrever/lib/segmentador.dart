import 'dart:math' as math;
import 'dart:typed_data';

/// Taxa de amostragem usada em todo o app (exigida pelo Whisper).
const taxaAmostragem = 16000;

/// Trecho de áudio cortado, com posição (em amostras) desde o início da sessão.
class TrechoCortado {
  TrechoCortado(this.audio, this.inicio, this.fim);

  final Float32List audio;
  final int inicio;
  final int fim;
}

/// Corta o áudio PCM 16 bits / 16 kHz mono em trechos nas pausas da fala,
/// usando a energia (RMS) de quadros de 30 ms com piso de ruído adaptativo.
class Segmentador {
  Segmentador({this.aoQuadro});

  /// Chamado a cada quadro de 30 ms com o volume (RMS 0..1) e se havia fala.
  final void Function(double rms, bool fala)? aoQuadro;

  /// Se falso, acumula tudo num único trecho até [finalizar]
  /// (modo "segurar para falar").
  bool cortarNasPausas = true;

  static const quadro = 480; // 30 ms
  static const _minimo = 2 * taxaAmostragem; // 2 s
  static const _maximo = 20 * taxaAmostragem; // 20 s
  static const _silencioParaCortar = 700 ~/ 30; // ~700 ms
  static const _quadrosDeFalaMinimos = 10; // ~300 ms

  final _amostras = <double>[];
  final _quadroAtual = <double>[];
  int? _byteSobrando;
  double _ruido = 0.003;
  int _silencioSeguido = 0;
  int _quadrosDeFala = 0;
  int _posicao = 0;

  /// Total de amostras recebidas (contínuo entre sessões, para o gráfico).
  int get posicao => _posicao;

  /// Início (em amostras) do trecho que está sendo gravado agora.
  int get inicioDoTrechoAtual => _posicao - _amostras.length;

  /// Se o trecho atual já contém fala.
  bool get trechoAtualTemFala => _quadrosDeFala > 0;

  void reiniciar() {
    _amostras.clear();
    _quadroAtual.clear();
    _byteSobrando = null;
    _silencioSeguido = 0;
    _quadrosDeFala = 0;
  }

  /// Recebe bytes PCM e devolve os trechos completos já cortados.
  List<TrechoCortado> adicionar(Uint8List bytes) {
    final prontos = <TrechoCortado>[];
    var i = 0;
    if (_byteSobrando != null && bytes.isNotEmpty) {
      _amostra(_int16(_byteSobrando!, bytes[0]), prontos);
      _byteSobrando = null;
      i = 1;
    }
    for (; i + 1 < bytes.length; i += 2) {
      _amostra(_int16(bytes[i], bytes[i + 1]), prontos);
    }
    if (i < bytes.length) _byteSobrando = bytes[i];
    return prontos;
  }

  /// Devolve o que sobrou ao parar, se houver fala.
  TrechoCortado? finalizar() {
    final trecho = _quadrosDeFala >= _quadrosDeFalaMinimos
        ? TrechoCortado(
            Float32List.fromList(_amostras),
            inicioDoTrechoAtual,
            _posicao,
          )
        : null;
    _amostras.clear();
    _quadroAtual.clear();
    _byteSobrando = null;
    _silencioSeguido = 0;
    _quadrosDeFala = 0;
    return trecho;
  }

  static double _int16(int lo, int hi) {
    var v = lo | (hi << 8);
    if (v >= 0x8000) v -= 0x10000;
    return v / 32768.0;
  }

  void _amostra(double s, List<TrechoCortado> prontos) {
    _amostras.add(s);
    _quadroAtual.add(s);
    _posicao++;
    if (_quadroAtual.length < quadro) return;

    var soma = 0.0;
    for (final x in _quadroAtual) {
      soma += x * x;
    }
    _quadroAtual.clear();
    final rms = math.sqrt(soma / quadro);
    final fala = rms > math.max(0.01, _ruido * 3);
    if (fala) {
      _quadrosDeFala++;
      _silencioSeguido = 0;
    } else {
      _silencioSeguido++;
      _ruido = _ruido * 0.95 + rms * 0.05;
    }
    aoQuadro?.call(rms, fala);
    if (!cortarNasPausas) return;

    final pausa =
        _amostras.length >= _minimo && _silencioSeguido >= _silencioParaCortar;
    if (pausa || _amostras.length >= _maximo) {
      if (_quadrosDeFala >= _quadrosDeFalaMinimos) {
        prontos.add(
          TrechoCortado(
            Float32List.fromList(_amostras),
            inicioDoTrechoAtual,
            _posicao,
          ),
        );
      }
      _amostras.clear();
      _quadrosDeFala = 0;
      _silencioSeguido = 0;
    } else if (_quadrosDeFala == 0 && _amostras.length > taxaAmostragem) {
      // Só silêncio: mantém apenas o último 0,5 s como margem.
      _amostras.removeRange(0, _amostras.length - taxaAmostragem ~/ 2);
    }
  }
}
