import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:whisper_cpp_flutter_plus/whisper_cpp_flutter_plus.dart';

const _modelName = 'ggml-base.bin';
const _modelUrl =
    'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin';
const _chunkDuration = Duration(seconds: 5);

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
  final _pending = Queue<File>();

  WhisperEngine? _engine;
  String _status = 'Preparando…';
  double? _progress;
  String _text = '';
  bool _listening = false;
  bool _transcribing = false;
  Completer<void>? _stopSignal;

  @override
  void initState() {
    super.initState();
    _prepareModel();
  }

  @override
  void dispose() {
    _stopSignal?.complete();
    _recorder.dispose();
    _scroll.dispose();
    try {
      _engine?.dispose();
    } catch (_) {}
    super.dispose();
  }

  void _setStatus(String status, {double? progress}) {
    if (!mounted) return;
    setState(() {
      _status = status;
      _progress = progress;
    });
  }

  Future<void> _prepareModel() async {
    final models = WhisperModelManager();
    try {
      var model = await models.find(_modelName);
      if (model == null) {
        _setStatus('Baixando modelo…', progress: 0);
        await for (final p in models.download(
          Uri.parse(_modelUrl),
          _modelName,
        )) {
          final f = p.fraction;
          _setStatus(
            f == null
                ? 'Baixando modelo… ${(p.received / 1048576).toStringAsFixed(0)} MB'
                : 'Baixando modelo… ${(f * 100).toStringAsFixed(0)}%',
            progress: f,
          );
        }
        model = await models.find(_modelName);
        if (model == null) throw StateError('download incompleto');
      }
      _setStatus('Carregando modelo…');
      _engine = await WhisperEngine.load(model.path);
      _setStatus('Pronto');
    } catch (e) {
      _setStatus('Erro ao preparar modelo: $e');
    } finally {
      models.close();
    }
  }

  Future<void> _start() async {
    if (_engine == null || _listening) return;
    if (!await _recorder.hasPermission()) {
      _setStatus('Permissão de microfone negada');
      return;
    }
    setState(() => _listening = true);
    _setStatus('Ouvindo…');
    unawaited(_recordLoop());
  }

  Future<void> _stop() async {
    if (!_listening) return;
    setState(() => _listening = false);
    _stopSignal?.complete();
  }

  Future<void> _recordLoop() async {
    final tmp = await getTemporaryDirectory();
    var i = 0;
    while (_listening && mounted) {
      final path = '${tmp.path}/bloco_${i++ % 1000}.wav';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: path,
      );
      _stopSignal = Completer<void>();
      await Future.any([
        Future<void>.delayed(_chunkDuration),
        _stopSignal!.future,
      ]);
      final saved = await _recorder.stop();
      if (saved != null) {
        _pending.add(File(saved));
        unawaited(_drainQueue());
      }
    }
    if (!_transcribing) _setStatus('Parado');
  }

  Future<void> _drainQueue() async {
    if (_transcribing) return;
    _transcribing = true;
    try {
      while (_pending.isNotEmpty && mounted) {
        final file = _pending.removeFirst();
        try {
          final pcm = await WhisperAudio.readWav(file);
          final result = await _engine!
              .transcribe(pcm, options: const TranscribeOptions(language: 'pt'))
              .result;
          _append(result.text);
        } catch (e) {
          _setStatus('Erro na transcrição: $e');
        } finally {
          if (await file.exists()) await file.delete();
        }
      }
    } finally {
      _transcribing = false;
      if (!_listening) _setStatus('Parado');
    }
  }

  void _append(String raw) {
    final t = raw.trim();
    // Ignora blocos vazios e marcações de silêncio/ruído, ex.: "[Música]".
    if (t.isEmpty || RegExp(r'^[\[\(].*[\]\)]$').hasMatch(t)) return;
    if (!mounted) return;
    setState(() => _text = _text.isEmpty ? t : '$_text $t');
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

  @override
  Widget build(BuildContext context) {
    final ready = _engine != null;
    return Scaffold(
      appBar: AppBar(title: const Text('simples-transcrever')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    _listening ? Icons.mic : Icons.circle,
                    size: 14,
                    color: _listening
                        ? Colors.red
                        : (ready ? Colors.green : Colors.orange),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_status)),
                  if (_transcribing)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
              if (!ready && _status.startsWith('Baixando'))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: LinearProgressIndicator(value: _progress),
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
                        _text.isEmpty ? 'A transcrição aparecerá aqui.' : _text,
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
                      onPressed: ready && !_listening ? _start : null,
                      child: const Text('Começar a ouvir'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _listening ? _stop : null,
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
