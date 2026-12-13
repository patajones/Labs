import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:whisper_cpp_flutter_plus/whisper_cpp_flutter_plus.dart';

/// Modelos Whisper multilíngues disponíveis no app.
class ModeloWhisper {
  const ModeloWhisper(
    this.arquivo,
    this.nome,
    this.tamanho, {
    this.feixe = true,
  });

  final String arquivo;
  final String nome;
  final String tamanho;

  /// Usa busca em feixe (mais precisa, mais lenta).
  final bool feixe;

  Uri get url => Uri.parse(
    'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$arquivo',
  );
}

const _modelos = [
  ModeloWhisper('ggml-base.bin', 'Base', '148 MB'),
  ModeloWhisper('ggml-small-q5_1.bin', 'Small compacto', '190 MB'),
  ModeloWhisper('ggml-small.bin', 'Small', '488 MB'),
  ModeloWhisper(
    'ggml-large-v3-turbo-q5_0.bin',
    'Large v3 Turbo',
    '574 MB',
    feixe: false,
  ),
];

const _promptBase = 'Transcrição em português do Brasil, com pontuação.';
const _taxa = 16000;

void main() => runApp(const SimplesTranscreverApp());

class SimplesTranscreverApp extends StatelessWidget {
  const SimplesTranscreverApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'simples-transcrever',
      debugShowCheckedModeBanner: false,
      locale: const Locale('pt'),
      supportedLocales: const [Locale('pt')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: const TranscreverPage(),
    );
  }
}

class TranscreverPage extends StatefulWidget {
  const TranscreverPage({super.key});

  @override
  State<TranscreverPage> createState() => _TranscreverPageState();
}

class _TranscreverPageState extends State<TranscreverPage> {
  final _recorder = AudioRecorder();
  final _scroll = ScrollController();
  final _fila = Queue<Float32List>();
  final _segmentador = _Segmentador();

  WhisperEngine? _engine;
  ModeloWhisper? _modelo;
  StreamSubscription<Uint8List>? _audioSub;
  String _status = 'Preparando…';
  double? _progresso;
  String _texto = '';
  bool _ouvindo = false;
  bool _transcrevendo = false;
  bool _preparando = false;

  @override
  void initState() {
    super.initState();
    _iniciar();
  }

  @override
  void dispose() {
    _audioSub?.cancel();
    _recorder.dispose();
    _scroll.dispose();
    try {
      _engine?.dispose();
    } catch (_) {}
    super.dispose();
  }

  void _setStatus(String status, {double? progresso}) {
    if (!mounted) return;
    setState(() {
      _status = status;
      _progresso = progresso;
    });
  }

  // ---------- Escolha e carga do modelo ----------

  Future<File> _arquivoPreferencia() async =>
      File('${(await getApplicationSupportDirectory()).path}/modelo.txt');

  /// Escolhe o modelo pela RAM do aparelho (lida de /proc/meminfo).
  ModeloWhisper _modeloAutomatico() {
    try {
      final linha = File('/proc/meminfo')
          .readAsLinesSync()
          .firstWhere((l) => l.startsWith('MemTotal:'));
      final kb = int.parse(RegExp(r'\d+').firstMatch(linha)!.group(0)!);
      final gb = kb / 1048576;
      if (gb >= 6.5) return _modelos[2]; // ex.: Galaxy S22 (8 GB)
      if (gb >= 3.5) return _modelos[1];
    } catch (_) {}
    return _modelos[0];
  }

  Future<void> _iniciar() async {
    ModeloWhisper modelo;
    try {
      final pref = await _arquivoPreferencia();
      final salvo = await pref.exists()
          ? (await pref.readAsString()).trim()
          : '';
      modelo = _modelos.firstWhere(
        (m) => m.arquivo == salvo,
        orElse: _modeloAutomatico,
      );
    } catch (_) {
      modelo = _modeloAutomatico();
    }
    await _carregarModelo(modelo);
  }

  Future<void> _carregarModelo(ModeloWhisper modelo) async {
    if (_preparando || _ouvindo || _transcrevendo) return;
    _preparando = true;
    final antigo = _engine;
    setState(() {
      _engine = null;
      _modelo = modelo;
    });
    try {
      antigo?.dispose();
    } catch (_) {}

    final gerenciador = WhisperModelManager();
    try {
      var arquivo = await gerenciador.find(modelo.arquivo);
      if (arquivo == null) {
        _setStatus('Baixando modelo ${modelo.nome}…', progresso: 0);
        await for (final p in gerenciador.download(
          modelo.url,
          modelo.arquivo,
        )) {
          final f = p.fraction;
          _setStatus(
            f == null
                ? 'Baixando modelo ${modelo.nome}… '
                      '${(p.received / 1048576).toStringAsFixed(0)} MB'
                : 'Baixando modelo ${modelo.nome}… '
                      '${(f * 100).toStringAsFixed(0)}%',
            progresso: f,
          );
        }
        arquivo = await gerenciador.find(modelo.arquivo);
        if (arquivo == null) throw StateError('download incompleto');
      }
      _setStatus('Carregando modelo ${modelo.nome}…');
      final engine = await WhisperEngine.load(arquivo.path);
      if (!mounted) {
        engine.dispose();
        return;
      }
      setState(() => _engine = engine);
      try {
        await (await _arquivoPreferencia()).writeAsString(modelo.arquivo);
      } catch (_) {}
      _setStatus('Pronto');
    } catch (e) {
      _setStatus('Erro ao preparar modelo: $e');
    } finally {
      gerenciador.close();
      _preparando = false;
    }
  }

  Future<void> _escolherModelo() async {
    if (_ouvindo || _transcrevendo || _preparando) return;
    final escolhido = await showModalBottomSheet<ModeloWhisper>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Modelo de transcrição'),
              subtitle: Text('Maior = mais preciso e mais lento'),
            ),
            for (final m in _modelos)
              ListTile(
                leading: Icon(
                  m == _modelo
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                title: Text(m.nome),
                subtitle: Text(m.tamanho),
                onTap: () => Navigator.pop(context, m),
              ),
          ],
        ),
      ),
    );
    if (escolhido != null && escolhido != _modelo) {
      await _carregarModelo(escolhido);
    }
  }

  // ---------- Captura de áudio ----------

  Future<void> _comecar() async {
    if (_engine == null || _ouvindo) return;
    if (!await _recorder.hasPermission()) {
      _setStatus('Permissão de microfone negada');
      return;
    }
    _segmentador.reiniciar();
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _taxa,
        numChannels: 1,
        autoGain: true,
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceRecognition,
        ),
      ),
    );
    _audioSub = stream.listen((bytes) {
      for (final bloco in _segmentador.adicionar(bytes)) {
        _enfileirar(bloco);
      }
    });
    setState(() => _ouvindo = true);
    _atualizarStatusOuvindo();
  }

  Future<void> _parar() async {
    if (!_ouvindo) return;
    await _recorder.stop();
    await _audioSub?.cancel();
    _audioSub = null;
    final resto = _segmentador.finalizar();
    if (resto != null) _enfileirar(resto);
    setState(() => _ouvindo = false);
    if (!_transcrevendo) _setStatus('Parado');
  }

  void _atualizarStatusOuvindo() {
    if (!_ouvindo) return;
    final n = _fila.length + (_transcrevendo ? 1 : 0);
    _setStatus(n == 0 ? 'Ouvindo…' : 'Ouvindo… ($n trecho(s) em transcrição)');
  }

  // ---------- Transcrição ----------

  void _enfileirar(Float32List bloco) {
    _fila.add(bloco);
    _atualizarStatusOuvindo();
    unawaited(_processarFila());
  }

  Future<void> _processarFila() async {
    if (_transcrevendo) return;
    _transcrevendo = true;
    try {
      while (_fila.isNotEmpty && mounted && _engine != null) {
        final bloco = _fila.removeFirst();
        if (!_ouvindo) {
          _setStatus('Transcrevendo o final… (${_fila.length + 1})');
        }
        try {
          final modelo = _modelo!;
          final contexto = _texto.length > 200
              ? _texto.substring(_texto.length - 200)
              : _texto;
          final result = await _engine!
              .transcribe(
                bloco,
                options: TranscribeOptions(
                  language: 'pt',
                  threads: math.min(4, Platform.numberOfProcessors),
                  strategy: modelo.feixe
                      ? WhisperSamplingStrategy.beamSearch
                      : WhisperSamplingStrategy.greedy,
                  beamSize: 5,
                  suppressNonSpeechTokens: true,
                  initialPrompt: contexto.isEmpty
                      ? _promptBase
                      : '$_promptBase $contexto',
                ),
              )
              .result;
          _anexar(result.text);
        } catch (e) {
          _setStatus('Erro na transcrição: $e');
        }
        _atualizarStatusOuvindo();
      }
    } finally {
      _transcrevendo = false;
      if (!_ouvindo && !_preparando && _engine != null) _setStatus('Parado');
    }
  }

  void _anexar(String bruto) {
    final t = bruto.trim();
    // Ignora blocos vazios e marcações de silêncio/ruído, ex.: "[Música]".
    if (t.isEmpty || RegExp(r'^[\[\(].*[\]\)]$').hasMatch(t)) return;
    if (!mounted) return;
    setState(() => _texto = _texto.isEmpty ? t : '$_texto $t');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ---------- Interface ----------

  @override
  Widget build(BuildContext context) {
    final pronto = _engine != null;
    final podeTrocar = pronto && !_ouvindo && !_transcrevendo;
    return Scaffold(
      appBar: AppBar(title: const Text('simples-transcrever')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: podeTrocar ? _escolherModelo : null,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(
                        _ouvindo ? Icons.mic : Icons.circle,
                        size: 14,
                        color: _ouvindo
                            ? Colors.red
                            : (pronto ? Colors.green : Colors.orange),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_status),
                            if (_modelo != null)
                              Text(
                                'Modelo: ${_modelo!.nome}'
                                '${podeTrocar ? ' · toque para trocar' : ''}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                      if (_transcrevendo)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                    ],
                  ),
                ),
              ),
              if (!pronto && _status.startsWith('Baixando'))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: LinearProgressIndicator(value: _progresso),
                ),
              const SizedBox(height: 12),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: Theme.of(context).dividerColor),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Scrollbar(
                    controller: _scroll,
                    child: SingleChildScrollView(
                      controller: _scroll,
                      padding: const EdgeInsets.all(12),
                      child: SelectableText(
                        _texto.isEmpty
                            ? 'A transcrição aparecerá aqui.'
                            : _texto,
                        style: const TextStyle(fontSize: 18, height: 1.4),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: pronto && !_ouvindo ? _comecar : null,
                      child: const Text('Começar a ouvir'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _ouvindo ? _parar : null,
                      child: const Text('Parar de ouvir'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Corta o áudio PCM 16 bits / 16 kHz em trechos nas pausas da fala,
/// usando a energia (RMS) de quadros de 30 ms com piso de ruído adaptativo.
class _Segmentador {
  static const _quadro = 480; // 30 ms
  static const _minimo = 2 * _taxa; // 2 s
  static const _maximo = 20 * _taxa; // 20 s
  static const _silencioParaCortar = 700 ~/ 30; // ~700 ms
  static const _quadrosDeFalaMinimos = 10; // ~300 ms

  final _amostras = <double>[];
  final _quadroAtual = <double>[];
  int? _byteSobrando;
  double _ruido = 0.003;
  int _silencioSeguido = 0;
  int _quadrosDeFala = 0;

  void reiniciar() {
    _amostras.clear();
    _quadroAtual.clear();
    _byteSobrando = null;
    _silencioSeguido = 0;
    _quadrosDeFala = 0;
  }

  /// Recebe bytes PCM e devolve os trechos completos já cortados.
  List<Float32List> adicionar(Uint8List bytes) {
    final prontos = <Float32List>[];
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
  Float32List? finalizar() {
    final bloco = _quadrosDeFala >= _quadrosDeFalaMinimos
        ? Float32List.fromList(_amostras)
        : null;
    reiniciar();
    return bloco;
  }

  static double _int16(int lo, int hi) {
    var v = lo | (hi << 8);
    if (v >= 0x8000) v -= 0x10000;
    return v / 32768.0;
  }

  void _amostra(double s, List<Float32List> prontos) {
    _amostras.add(s);
    _quadroAtual.add(s);
    if (_quadroAtual.length < _quadro) return;

    var soma = 0.0;
    for (final x in _quadroAtual) {
      soma += x * x;
    }
    _quadroAtual.clear();
    final rms = math.sqrt(soma / _quadro);
    final fala = rms > math.max(0.01, _ruido * 3);
    if (fala) {
      _quadrosDeFala++;
      _silencioSeguido = 0;
    } else {
      _silencioSeguido++;
      _ruido = _ruido * 0.95 + rms * 0.05;
    }

    final pausa =
        _amostras.length >= _minimo && _silencioSeguido >= _silencioParaCortar;
    if (pausa || _amostras.length >= _maximo) {
      if (_quadrosDeFala >= _quadrosDeFalaMinimos) {
        prontos.add(Float32List.fromList(_amostras));
      }
      _amostras.clear();
      _quadrosDeFala = 0;
      _silencioSeguido = 0;
    } else if (_quadrosDeFala == 0 && _amostras.length > _taxa) {
      // Só silêncio: mantém apenas o último 0,5 s como margem.
      _amostras.removeRange(0, _amostras.length - _taxa ~/ 2);
    }
  }
}
