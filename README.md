# RideLingo

RideLingo is a hands-free Android app for practicing spoken translation while
you ride. Listen to a sentence, translate it aloud to yourself during a
countdown, hear the answer, and move on to the next fresh prompt.

> Set up the app before you ride. Keep your phone put away and use it only in a
> safe place where riding is not in progress.

## Download

Download and install the latest Android APK:

[**Download RideLingo for Android**](https://github.com/AnikKazi-dev/RideLingo/releases/latest/download/RideLingo.apk)

The current release is [v1.0.0](https://github.com/AnikKazi-dev/RideLingo/releases/tag/v1.0.0).
Android may ask you to allow installation from your browser or file manager.

## Screenshots

| Ride setup | Sentence bank and ride controls |
| --- | --- |
| <img src="assets/Screenshots/1.jpg" alt="RideLingo language and difficulty setup with a saved sentence bank" width="320"> | <img src="assets/Screenshots/2.jpg" alt="RideLingo sentence bank, timers, and start ride controls" width="320"> |

## What it does

- Requests 50 fresh sentence pairs in each Gemini REST API call and saves them
  to a local SQLite sentence bank.
- Practices Bangla (`bn-BD`), German (`de-DE`), and English (`en-US`) in any
  direction.
- Keeps each ordered language direction and CEFR level in its own bank.
- Shows the selected bank's pair count; loading again adds another 50 pairs,
  while **Clear bank** removes only the currently selected bank.
- Shuffles the selected bank for a ride and cycles through it without needing
  a network connection during playback.
- Offers three CEFR difficulty ranges: A1–A2, B1–B2, and C1–C2.
- Lets you configure the translation timer (10–45 seconds) and rest break
  (10–30 seconds).
- Reads the prompt and answer twice, with a short pause between readings.
- Provides playback controls through the Android media notification and
  compatible headphone buttons.
- Uses text-to-speech only. **RideLingo does not access the microphone, record
  speech, use speech recognition, or grade pronunciation.**

## Getting started

### Requirements

- Android device with Google Text-to-Speech installed.
- Internet access for API-key verification and loading sentence pairs.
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
5. Choose a language direction and difficulty, then tap **Load 50 pairs**.
   The app requests all 50 pairs in one Gemini call and saves them to that bank.
6. Choose the timers, connect headphones, and tap **Start ride**.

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

## Sentence banks

Sentence pairs are stored locally in SQLite. A bank is identified by its
ordered source language, target language, and difficulty; for example,
English → German at A1–A2 is separate from German → English at A1–A2.
Selecting a different direction or level displays that bank's saved pair count.
**Load 50 pairs** requests and appends 50 new pairs in one Gemini call, and
**Clear bank** deletes only that selected combination. Rides shuffle the
selected bank and repeat it in a new order. Gemini is used while loading a
bank, not while riding.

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
- Loading sentence pairs sends the selected languages, difficulty, recent
  source prompts, and API key to Google's Gemini API.
- The API key and ride settings are stored on the device. Replace the API key
  from the key icon on the ride screen if needed.
- Saved sentence pairs are stored locally in the app's SQLite database.
- Configure and start a ride before moving. Never look at or operate the phone
  while cycling.
