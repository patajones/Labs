# simples-transcrever

App Android (Flutter) que transcreve fala em português **offline**, no próprio celular, usando Whisper ([whisper.cpp](https://github.com/ggerganov/whisper.cpp) via `whisper_cpp_flutter_plus`).

**Download da última versão (APK):**
https://github.com/patajones/Labs/releases/download/simples-transcrever-latest/simples-transcrever.apk

Versões anteriores: [Releases](https://github.com/patajones/Labs/releases).

## Como usar

| Botão | Modo | Comportamento |
|---|---|---|
| 🎤 | **Segure para falar** | Grava enquanto o botão está pressionado; ao soltar, transcreve tudo de uma vez. |
| 〰️ | **Ouvir direto** | Toque para começar; o app corta o áudio nas pausas da fala e transcreve cada trecho em paralelo. Toque em ⏹ para parar. |

- Cada gravação termina com quebra de linha.
- O texto acumulado é rolável e selecionável (para copiar).
- A **linha do tempo** mostra o volume ao vivo (colorido = fala detectada), os pontos de corte nas pausas (linhas tracejadas) e o estado de cada trecho: na fila (cinza), transcrevendo (amarelo), transcrito (verde).
- Após parar, o status informa quantos trechos ainda faltam transcrever.
- A versão instalada aparece no canto superior direito.

## Modelos

Na primeira abertura o app baixa um modelo multilíngue do Hugging Face para o armazenamento interno (internet só nesse momento; prefira Wi-Fi). A escolha automática usa a RAM do aparelho:

| RAM | Modelo | Tamanho |
|---|---|---|
| < 3,5 GB | Base (`ggml-base.bin`) | 148 MB |
| 3,5–6,5 GB | Small compacto (`ggml-small-q5_1.bin`) | 190 MB |
| ≥ 6,5 GB | Small (`ggml-small.bin`) | 488 MB |

Para trocar, toque no status (com o app parado). Também há o **Large v3 Turbo** (574 MB), mais preciso e mais lento. A escolha fica salva.

Detalhes de transcrição: idioma fixo `pt`, busca em feixe (exceto no Turbo), prompt inicial em português com o texto anterior como contexto e supressão de marcações de não-fala (ex.: `[Música]`).

## Áudio

PCM 16 bits, mono, 16 kHz, capturado em stream com a fonte de **reconhecimento de voz** do Android e ganho automático. No modo contínuo, o corte acontece após ~0,7 s de silêncio (mínimo de 2 s e máximo de 20 s por trecho); trechos sem fala são descartados.

## Requisitos

- Android 7.0+ (API 24) **64 bits (arm64)**.
- Para desenvolver: Flutter SDK (stable), Android SDK e JDK 17.

## Desenvolvimento

```sh
cd simples-transcrever
flutter pub get
flutter analyze
flutter test
flutter run --release
```

Gerar APK localmente: `flutter build apk --release` (saída em `build/app/outputs/flutter-apk/app-release.apk`). Localmente a versão exibida é `dev`.

### Estrutura

| Arquivo | Conteúdo |
|---|---|
| `lib/main.dart` | Tela, modos de gravação, fila de transcrição e escolha de modelo |
| `lib/segmentador.dart` | Corte do áudio nas pausas (energia RMS com piso de ruído adaptativo) |
| `lib/linha_do_tempo.dart` | Gráfico de volume, cortes e estado dos trechos |
| `test/` | Testes do segmentador e da tela |

## Build e versões (CI)

O workflow `.github/workflows/simples-transcrever-apk.yml` roda a cada push que altera esta pasta:

- `analyze` e `test` em paralelo com o build do APK (só arm64, com cache do Gradle e ccache).
- Versão = `MAIOR.MENOR` do `pubspec.yaml` + número da execução (ex.: `1.0.12`). Para mudanças grandes, altere `version:` no `pubspec.yaml`.
- Em qualquer branch: APK disponível como artefato da execução.
- **Só no `master`**: publica a release `simples-transcrever-vX.Y.N` e atualiza a release `simples-transcrever-latest` (link fixo acima).

O APK é assinado com a chave de debug do Flutter: serve para instalar diretamente, não para a Play Store.
