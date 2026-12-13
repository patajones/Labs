# simples-transcrever

App Flutter (Android) que transcreve fala em português **offline** com Whisper (`whisper.cpp`).

- Na primeira abertura baixa o modelo multilíngue `ggml-base.bin` (~148 MB) do Hugging Face para o armazenamento interno do app (requer internet só nesse momento).
- "Começar a ouvir" grava blocos de ~5 s (WAV PCM mono 16 kHz) em loop e transcreve cada um com `language: 'pt'`, acumulando o texto na tela.
- "Parar de ouvir" encerra a gravação.

## Requisitos

- Flutter SDK (stable) e Android SDK
- Dispositivo Android 64 bits (ARM64) com API 24+ — o APK do CI é gerado só para arm64

## Como rodar

```sh
cd simples-transcrever
flutter pub get
flutter run --release
```

Gerar APK: `flutter build apk --release` (saída em `build/app/outputs/flutter-apk/app-release.apk`).

## Download

Última versão (APK público): https://github.com/patajones/Labs/releases/download/simples-transcrever-latest/simples-transcrever.apk
