# LocalFlow

A fully offline dictation app for macOS (Apple Silicon). Press a hotkey, speak,
and polished text appears at your cursor in whatever app is focused — like
Wispr Flow, but no audio or text ever leaves your machine, no account, no
subscription, no network needed at runtime.

## How it works

```
hotkey (Right ⌥)      AVAudioEngine        whisper-server           llama-server            ⌘V paste
   hold / 2×tap   →   16 kHz mono WAV  →   Whisper large-v3-turbo → Qwen2.5-3B cleanup   →  text at cursor
                                           (localhost:8752)         (localhost:8753)
```

- **LocalFlow.app** — Swift/SwiftUI menu-bar app (no Dock icon). Owns the
  global hotkey, mic capture, and text injection.
- **whisper-server** (whisper.cpp, Metal) — speech-to-text with
  Whisper large-v3-turbo, running as a child process on `127.0.0.1:8752`.
- **llama-server** (llama.cpp, Metal) — Qwen2.5-3B-Instruct removes filler
  words ("um", "uh", "you know"), false starts, and stutters, and fixes
  punctuation/capitalization, on `127.0.0.1:8753`.

Both servers bind to localhost only, are bundled inside the .app, and are
started/supervised/stopped by the app. If the LLM is down or returns something
suspicious (validated by length/refusal guards), the raw transcript is
inserted instead — your words are never lost. Expect ~3.5 GB of RAM while
running (both models stay warm for low latency).

## Requirements

- Apple Silicon Mac, macOS 14+
- Xcode (or Command Line Tools) with Swift 5.10+
- `cmake` (`brew install cmake`)
- ~3 GB disk for models (one-time download — the only step needing network)

## Setup

```bash
make vendor    # clone + build whisper.cpp and llama.cpp (static, Metal) ~5 min
make models    # download the two models (~3 GB) into ~/Library/Application Support/LocalFlow/models
make sign      # OPTIONAL but recommended: create a stable signing identity (see below)
make install   # build + install to /Applications/LocalFlow.app (recommended)
make run       # launch it
```

`make app` alone just builds `build/LocalFlow.app` without installing. Use
`make install` for the real setup: it places the app in `/Applications` (so it
shows up in Spotlight and Launchpad).

### Stable signing (so you grant permissions only once)

By default the app is **ad-hoc signed**, and macOS ties Accessibility/Microphone
grants to the exact code signature — so every rebuild revokes them and you
re-approve. Running `make sign` once fixes this permanently:

```bash
make sign      # scripts/setup_signing.sh — run once, ever
make install   # rebuild + reinstall; re-grant permissions ONE last time
```

`make sign` creates a self-signed code-signing certificate in a dedicated
keychain (stored under `~/Library/Application Support/LocalFlow/signing/`, never
leaves your Mac, not trusted system-wide — it doesn't need to be). The app is
then signed so its *designated requirement* is pinned to the certificate name,
which stays identical across rebuilds. After the one transition re-grant, macOS
keeps your permissions through every future `make install`.

### Always-on / launch at login

The app runs as a menu-bar item (no Dock icon) and, on first launch after
`make install`, registers itself to **start automatically when you log in**.
Toggle this any time from the menu-bar **Launch at Login** item, or see it under
System Settings → General → Login Items. To start it right now without logging
out: `make run` (or double-click LocalFlow in Launchpad).

## macOS permissions (one-time, requires you)

LocalFlow needs exactly two grants:

1. **Microphone** — on first launch macOS shows
   *"LocalFlow would like to access the microphone"* → click **Allow**.
   If you missed it: System Settings → Privacy & Security → **Microphone** →
   enable **LocalFlow**.
2. **Accessibility** (for the global hotkey and for typing text at your
   cursor) — on first launch macOS points you to settings. Go to
   System Settings → Privacy & Security → **Accessibility** → enable
   **LocalFlow**. No restart needed; the app detects the grant within
   a couple of seconds.

The menu-bar mic icon is disabled (mic with slash) until both are granted and
the speech model is loaded; the menu shows exactly what's missing.

> **After rebuilding or reinstalling** (`make app` / `make install`): the
> ad-hoc code signature and/or path change, so macOS revokes the grants.
> `make install` clears them for you; just re-approve when prompted (or in
> System Settings → Privacy & Security → Accessibility / Microphone). Once the
> app is installed and you stop rebuilding, the grants persist across reboots.

## Usage

| Gesture (Right ⌥ by default)   | Effect                                     |
|--------------------------------|--------------------------------------------|
| **Hold** and speak, release    | Transcribe + clean + insert at cursor      |
| **Double-tap**                 | Lock hands-free recording                  |
| **Tap** while locked           | Stop, transcribe + clean + insert          |
| Single short tap               | Ignored (recording discarded)              |

Menu-bar icon: `mic` idle · `mic.fill` recording · `waveform` processing.
A few seconds of speech inserts in roughly 1–3 s after you release.

### On-screen recording indicator

While you dictate, a black island slides out from under the notch (on
notchless displays: a floating pill below the menu bar) showing a **live
waveform driven by your actual mic level**, plus a pulsing red dot. While
transcribing it switches to a violet shimmer, then slides away when the text
is inserted. It's click-through, appears on every Space including full-screen
apps, and never steals focus. Disable it with `"overlayEnabled": false` in
config.json.

Preview the animation without dictating (fake audio levels, ~10 s):

```bash
/Applications/LocalFlow.app/Contents/MacOS/LocalFlow overlay-demo
```

## Verifying without the GUI

```bash
make test            # 20 unit tests: hotkey state machine, WAV encoder,
                     # cleanup guards, prompt shape, config parsing
make test-pipeline   # end-to-end proof: starts both servers, runs sample WAVs
                     # through the EXACT production pipeline (same code path
                     # the app uses), asserts fillers removed & content kept
```

`scripts/test_pipeline.sh` uses `LocalFlow pipeline --wav <file>` — a headless
CLI mode of the same binary — so the audio → transcript → cleanup loop is
provable with no microphone or permissions involved. You can run it against
the app's live servers too:

```bash
build/LocalFlow.app/Contents/MacOS/LocalFlow pipeline --wav assets/sample/fillers.wav
```

## Configuration

`~/Library/Application Support/LocalFlow/config.json` (created on first run;
edit, then quit + relaunch the app):

| Key                   | Default        | Notes                                        |
|-----------------------|----------------|----------------------------------------------|
| `hotkey`              | `rightOption`  | `rightOption` \| `rightCommand` \| `fn`      |
| `holdThresholdMs`     | `350`          | shorter press = tap, longer = hold-to-talk   |
| `doubleTapWindowMs`   | `400`          | max gap between taps to lock                 |
| `maxRecordingSeconds` | `120`          | auto-stop cap                                |
| `appendTrailingSpace` | `true`         | append one space after inserted text         |
| `cleanupEnabled`      | `true`         | `false` = insert raw Whisper output          |
| `overlayEnabled`      | `true`         | on-screen recording animation (notch island) |
| `whisperPort` / `llamaPort` | `8752` / `8753` | localhost ports                       |
| `whisperModelPath` / `llamaModelPath` | see file | swap models here (e.g. a smaller Whisper for less RAM) |
| `whisperServerPath` / `llamaServerPath` | `null` | override bundled server binaries   |

If you choose `fn` as the hotkey, also set System Settings → Keyboard →
*"Press 🌐 key to"* → **Do Nothing**, or the system will intercept it.

## Troubleshooting

- **Nothing inserts, hotkey dead** → check Accessibility grant (and re-toggle
  after any rebuild). The menu shows live permission status.
- **Accessibility is enabled but the app still says it's needed** → the
  enabled entry belongs to a previous build's signature. Deterministic fix:
  `tccutil reset Accessibility com.localflow.LocalFlow`, relaunch the app,
  and grant again when prompted.
- **"Loading speech model…" for a long time** → first launch loads ~3 GB into
  RAM; give it ~10 s. Logs: `~/Library/Application Support/LocalFlow/logs/`.
- **Port already in use by something else** → change ports in config.json.
  (Servers left over from a crashed run are fine — the app adopts them.)
- **Stop everything** → Quit from the menu (stops both servers). After a force
  kill: `pkill -f whisper-server; pkill -f llama-server`.
- **Text lands in the wrong app** → whatever owns the keyboard focus receives
  the paste; click into the target field before/while speaking.
- Injection is paste-based (⌘V with clipboard save/restore), so it won't work
  in secure password fields — that's macOS by design.

## Scope

v1 is English-only dictation with cleanup. Deliberately not built (noted for
later): multilingual, command/edit mode, snippets, personal dictionary, mobile.

## Versions used in the verified build

- whisper.cpp `6fc7c33` (static, Metal) · llama.cpp `fdb1db8` (static, Metal)
- Whisper `large-v3-turbo-q8_0` (874 MB) · `Qwen2.5-3B-Instruct` Q4_K_M (2.1 GB)

## License

LocalFlow's code is [MIT](LICENSE). It builds on:

- [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and
  [llama.cpp](https://github.com/ggml-org/llama.cpp) — MIT. Not vendored in
  this repo; `make vendor` clones and builds them locally.
- **Whisper large-v3-turbo** weights — MIT (OpenAI).
- **Qwen2.5-3B-Instruct** weights — [Qwen Research License](https://huggingface.co/Qwen/Qwen2.5-3B-Instruct/blob/main/LICENSE),
  which **does not permit commercial use**. The model is downloaded by you
  directly from Hugging Face (`make models`), not distributed with this repo.
  For commercial settings, point `llamaModelPath` in config.json at an
  Apache-2.0 alternative such as `Qwen2.5-1.5B-Instruct` (smaller/faster) or
  `Qwen2.5-7B-Instruct` (better cleanup, ~4.7 GB) — or set
  `"cleanupEnabled": false` to use raw Whisper output, which involves no LLM
  at all.

LocalFlow is not affiliated with or endorsed by Wispr Flow, OpenAI, Alibaba,
or the ggml projects.
