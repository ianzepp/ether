# Ether

**A macOS terrain map and audio lab for the Uniden SDS100.** Follow the receiver across western North Carolina, rewind to an unmute event, and compare what a speech recognizer hears before and after filtering. SwiftUI presents the controls. Faber and Metal handle signal processing and visualization.

![Ether terrain view with signal columns over the Blue Ridge, the White Fawn site inspector and five minutes of receiver history](Screenshots/terrain.png)

*The screenshots use synthetic scanner readings and synthesized speech. The terrain is built from USGS elevation and Census road data.*

[Build](#build-and-try-it) · [Connect a scanner](#connect-a-scanner) · [Field guide](Guide.md) · [Speech evaluation](Evaluation/README.md)

## Build and try it

Use an Apple Silicon Mac with Metal, macOS 15 or later, and Xcode selected as the active developer directory. Build with a recent Xcode that includes the macOS 26 Speech APIs. Local transcription requires macOS 26 or later and installed US English speech models.

```sh
git clone https://github.com/ianzepp/ether.git
cd ether
./build.sh
open dist/Ether.app --args --disconnected
```

SwiftPM fetches a pinned revision of [FaberRuntime](https://github.com/faberlang/apple). Generated Swift and Metal sources are checked in. The build creates a locally signed app. The launch flag keeps the SSH connection paused.

**No scanner handy?** Rotate the terrain, scroll to zoom, or turn on contours in the layers menu. The timeline fills as a connected receiver supplies readings. To try the speech comparison without a receiver, generate a local test clip on a Mac with speech support.

```sh
fixtures="$(mktemp -d)"
python3 Tools/speech-fixtures.py "$fixtures"
open "$fixtures"
```

Choose **Speech → Analyze audio file…**, select `reference.wav`, then open **Audio Lab**. Hold the phrase and toggle the band-pass filter to compare the results on identical audio.

## Read the receiver

**Terrain** shows catalog sites in blue, recently scanned sites in teal and unmuted activity in amber. Column height reflects signal strength. Width and glow reflect recent time unmuted. Drag the timeline to revisit a reading while new samples continue to arrive. **Go live** returns to the present.

A marker locates a known site or an approximate area associated with the channel. It cannot locate a person or a mobile transmitter. Unmatched readings remain searchable. [Map coverage and data sources](Guide.md#geographic-sources)

![Ether Monitor showing tuned frequency, signal history, site activity and receiver settings](Screenshots/monitor.png)

**Monitor** shows the current frequency, signal history in dBm, site, talkgroup and mute state. A stationary frequency with an advancing **Feed** time means the scanner is still replying. Replaying history changes only the display.

## Inspect the audio

![Audio Lab holding a synthesized weather phrase with original and filtered waveforms, spectra and three recognition results](Screenshots/audio-lab.png)

The two live plots share a five-second time window. New spectra arrive every 16 ms. A short display buffer absorbs packet jitter, and the GPU scrolls the plots independently of phrase completion. **Hold A/B** pins the latest complete phrase for tuning. **Follow** returns to the current signal.

- **Audio** compares the original and filtered transcripts. Controls cover mains hum, speech-band filtering, noise reduction and gain.
- **Context** compares the same filtered audio with and without vocabulary hints. The default filter and context choices are documented in the [field guide](Guide.md#contextual-recognition).
- **Possible static** flags sustained noise for review. Ether never advances the scanner automatically.

On [96 synthetic weather clips](Evaluation/README.md), ranking Speech alternatives with a weather vocabulary reduced word errors from 182 to 174. The clips reuse 24 sentences. Results on live radio can differ.

## Connect a scanner

| What you want | What you need |
| --- | --- |
| Terrain and saved history | The bundled map and a local archive for historical readings |
| Live telemetry | SDS100 in serial mode, Mini-USB cable, Linux host with Python 3, and a trusted SSH alias named `hub` |
| Speech from files | A local WAV, AIFF, M4A or MP3 up to ten minutes long |
| Live scanner audio | A separate analog connection to an audio interface on the Mac or the [supported Linux line input](Guide.md#hub-line-input) |

Follow the [USB and SSH setup](Guide.md#read-only-scanner-connection) before pressing **Connect**. The Linux helper only queries model, firmware and scanner status. The optional Hub audio helper is specific to the onboard ALC1220 capture path and temporarily changes mixer routing. USB supplies telemetry only. The app can start an independent line-in session with USB paused.

**Privacy.** Ether stores telemetry in `~/Library/Application Support/Ether/Telemetry.sqlite` without automatic expiration. Live audio capture requires an explicit start. Audio stays in memory. Transcript storage is off by default. The timeline replays metadata, so there is no recorded audio to rewind. [Storage and limits](Guide.md#archive-and-limits)

## How it works

| Source | Role |
| --- | --- |
| [Radio.fab](Faber/Radio.fab) | Receiver state, event boundaries, activity decay, phrase timing and vocabulary selection |
| [Relief.fab](Faber/Relief.fab) and [Map.metal](Resources/Map.metal) | Generate terrain vertices and normals, then draw roads, contours and shaded relief |
| [Audio.fab](Faber/Audio.fab) and [Spectrum.fab](Faber/Spectrum.fab) | FFT, noise tracking, filtering and optional Metal spectral gains |
| [Scope.fab](Faber/Scope.fab) and [LiveScope.swift](Sources/Ether/LiveScope.swift) | Write decibel values to a circular GPU buffer and synchronize both live plots |
| [Bridge](Bridge) | Send read-only serial queries and optionally stream mono audio over SSH |

## Development

```sh
swift test -c release
python3 -B Bridge/test_reader.py
python3 -B Bridge/test_linein.py
```

The default suite leaves physical devices alone. See the [build and test guide](Guide.md#source-and-build) for opt-in hardware checks, synthetic fixtures and Faber regeneration. Run `./build.sh --regenerate` after editing a Faber file.
