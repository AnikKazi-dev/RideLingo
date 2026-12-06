# RideLingo

RideLingo is a hands-free Android app for practicing spoken translation while
you ride. Listen to a sentence, translate it aloud to yourself during a
countdown, hear the answer, and move on to the next fresh prompt.

> Set up the app before you ride. Keep your phone put away and use it only in a
> safe place where riding is not in progress.

## What it does

- Generates fresh sentence pairs on demand through the Gemini REST API.
- Practices Bangla (`bn-BD`), German (`de-DE`), and English (`en-US`) in any
  direction.
- Offers three CEFR difficulty ranges: A1–A2, B1–B2, and C1–C2.
- Lets you configure the translation timer (10–45 seconds) and rest break
  (10–30 seconds).
- Reads the prompt and answer twice, with a short pause between readings.
- Prefetches sentence batches and retries temporary network failures.
- Provides playback controls through the Android media notification and
  compatible headphone buttons.
- Uses text-to-speech only. **RideLingo does not access the microphone, record
  speech, use speech recognition, or grade pronunciation.**

## Getting started

### Requirements

- Android device with Google Text-to-Speech installed.
- Internet access for API-key verification and sentence generation.
- A Gemini API key.
- Flutter SDK matching the Dart SDK constraint in `pubspec.yaml` to build from
  source.

### Run from source

1. Clone this repository and open its directory.
2. Fetch dependencies:

   ```sh
   flutter pub get
   ```

3. Run the app on a connected Android device:

   ```sh
   flutter run
   ```

4. On first launch, paste your Gemini API key and tap **Verify & save**.
5. Choose the languages, difficulty, and timers, then connect headphones and
   tap **Start ride**.

Create a Gemini API key in [Google AI Studio](https://aistudio.google.com/app/apikey).
The app sends the key to Google's Gemini API for verification and content
generation. It saves the key locally using `shared_preferences`; do not commit
or share your key.

### Build an Android APK

```sh
flutter build apk --release
```

The APK is written to `build/app/outputs/flutter-apk/`.

## Controls

The media notification and compatible headset controls use the Android media
session:

| Action | Result |
| --- | --- |
| Play / pause | Pause or resume practice |
| Next | Skip the current translation or rest countdown |
| Previous | Replay the current sentence from the first prompt |
| Stop | End the ride |

Headphone button gestures can vary by device and manufacturer.

## Text-to-speech voices

RideLingo selects Google's Text-to-Speech engine on Android and checks that
voices are available for Bangla, German, and English. If a voice is missing,
follow the app's prompt to open Android's TTS voice-data settings and install
it. Available voices and pronunciation quality depend on the Android device
and installed Google TTS voice data.

## Development checks

```sh
flutter analyze
flutter test
```

## Privacy and safety

- No microphone permission or speech recording is used.
- Sentence generation requires sending the selected languages, difficulty,
  recent source prompts, and API key to Google's Gemini API.
- The API key and ride settings are stored on the device. Replace the API key
  from the key icon on the ride screen if needed.
- Configure and start a ride before moving. Never look at or operate the phone
  while cycling.
