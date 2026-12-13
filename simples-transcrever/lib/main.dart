import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:whisper_cpp_flutter_plus/whisper_cpp_flutter_plus.dart';

import 'linha_do_tempo.dart';
import 'segmentador.dart';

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
  final _fila = Queue<(TrechoCortado, TrechoVisual)>();
  late final _segmentador = Segmentador(aoQuadro: _aoQuadro);

  // Linha do tempo.
  final _barras = <BarraVolume>[];
  final _trechos = <TrechoVisual>[];
  double _rmsAcumulado = 0;
  bool _falaAcumulada = false;
  int _quadrosAcumulados = 0;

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
    setState(() {
      _barras.clear();
      _trechos.clear();
    });
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: taxaAmostragem,
        numChannels: 1,
        autoGain: true,
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceRecognition,
        ),
      ),
    );
    _audioSub = stream.listen((bytes) {
      for (final trecho in _segmentador.adicionar(bytes)) {
        _enfileirar(trecho);
      }
    });
    setState(() => _ouvindo = true);
    _atualizarStatus();
  }

  Future<void> _parar() async {
    if (!_ouvindo) return;
    await _recorder.stop();
    await _audioSub?.cancel();
    _audioSub = null;
    final resto = _segmentador.finalizar();
    setState(() => _ouvindo = false);
    if (resto != null) _enfileirar(resto);
    _atualizarStatus();
  }

  /// Agrupa 3 quadros de 30 ms em uma barra de ~90 ms do gráfico.
  void _aoQuadro(double rms, bool fala) {
    _rmsAcumulado = math.max(_rmsAcumulado, rms);
    _falaAcumulada |= fala;
    if (++_quadrosAcumulados < 3) return;
    final inicio = _segmentador.posicao - Segmentador.quadro * 3;
    final limite = _segmentador.posicao - LinhaDoTempo.janela;
    setState(() {
      _barras.add(BarraVolume(inicio, _rmsAcumulado, _falaAcumulada));
      _barras.removeWhere((b) => b.inicio < limite);
      _trechos.removeWhere(
        (t) => t.fim < limite && t.estado != EstadoTrecho.naFila,
      );
    });
    _rmsAcumulado = 0;
    _falaAcumulada = false;
    _quadrosAcumulados = 0;
  }

  int get _pendentes => _fila.length + (_transcrevendo ? 1 : 0);

  void _atualizarStatus() {
    if (_preparando || _engine == null) return;
    final n = _pendentes;
    final pend = n == 1 ? '1 trecho' : '$n trechos';
    if (_ouvindo) {
      _setStatus(n == 0 ? 'Ouvindo…' : 'Ouvindo… · $pend aguardando texto');
    } else {
      _setStatus(
        n == 0
            ? (_trechos.isEmpty ? 'Pronto' : 'Parado')
            : 'Parado · transcrevendo $pend restante(s)',
      );
    }
  }

  // ---------- Transcrição ----------

  void _enfileirar(TrechoCortado trecho) {
    final visual = TrechoVisual(trecho.inicio, trecho.fim);
    setState(() => _trechos.add(visual));
    _fila.add((trecho, visual));
    _atualizarStatus();
    unawaited(_processarFila());
  }

  Future<void> _processarFila() async {
    if (_transcrevendo) return;
    _transcrevendo = true;
    try {
      while (_fila.isNotEmpty && mounted && _engine != null) {
        final (trecho, visual) = _fila.removeFirst();
        setState(() => visual.estado = EstadoTrecho.transcrevendo);
        _atualizarStatus();
        var teveTexto = false;
        try {
          final modelo = _modelo!;
          final contexto = _texto.length > 200
              ? _texto.substring(_texto.length - 200)
              : _texto;
          final result = await _engine!
              .transcribe(
                trecho.audio,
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
          teveTexto = _anexar(result.text);
        } catch (e) {
          _setStatus('Erro na transcrição: $e');
        }
        if (mounted) {
          setState(
            () => visual.estado = teveTexto
                ? EstadoTrecho.transcrito
                : EstadoTrecho.semTexto,
          );
        }
      }
    } finally {
      _transcrevendo = false;
      _atualizarStatus();
    }
  }

  /// Anexa o texto à tela; devolve se havia texto útil.
  bool _anexar(String bruto) {
    final t = bruto.trim();
    // Ignora blocos vazios e marcações de silêncio/ruído, ex.: "[Música]".
    if (t.isEmpty || RegExp(r'^[\[\(].*[\]\)]$').hasMatch(t)) return false;
    if (!mounted) return false;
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
    return true;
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
              LinhaDoTempo(
                barras: _barras,
                trechos: _trechos,
                posicaoAtual: _segmentador.posicao,
                inicioGravando: _segmentador.trechoAtualTemFala
                    ? _segmentador.inicioDoTrechoAtual
                    : null,
                ouvindo: _ouvindo,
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
