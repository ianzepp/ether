# Ether field guide

[Back to the project](README.md) · [Scanner setup](#read-only-scanner-connection) · [Line input](#hub-line-input) · [Terrain](#terrain-and-replay) · [Audio Lab](#audio-lab) · [Speech](#speech-and-possible-static) · [Build](#source-and-build)

Ether 0.8.0 runs on macOS 15 or later. In this guide, **Hub** means a Linux computer you administer with an SSH alias named `hub`. The app includes the terrain, geographic overlays, generated Faber code and bridge scripts. Map display and archive playback work offline. Ether remembers a paused USB connection on normal quit.

## Live speaker monitor

During Hub capture, use **Speaker off** in the top input strip to turn on live monitoring. The slider adjusts only Ether. **Hum cut** applies a continuous 220 Hz fourth-order high-pass and a narrow 375 Hz notch to the speaker copy only. Both filters keep state between packets. Toggle it to compare at the same volume. The monitor follows the Mac's current audio output. It starts off on each new input session. Use **Speaker on** to silence the monitor while transcription continues. Stopping capture also stops the monitor.

[Speaker.swift](Sources/Ether/Speaker.swift) feeds the incoming Hub PCM to an AVAudioPlayerNode. Playback starts after three 50 ms packets. It uses a dedicated monitor gain and soft limiter for the relatively low level of the scanner headphone jack. It plays the incoming audio before the optional phrase-based DSP and speech passes, independent of Hold A/B or timeline position. Mac microphones and imported files never feed this output. Ether does not change the Mac’s output device, system volume or mute state.

## Phrase timing

[PhraseBuffer.swift](Sources/Ether/PhraseBuffer.swift) measures the original signal in 20 ms frames. The [Faber phrase rules](Faber/Radio.fab) wait for a sustained drop in level relative to nearby speech. After at least 1.6 seconds of input, a 300 ms pause can close the current phrase. The wait shortens to 200 ms after six seconds and 140 ms after nine seconds. The next phrase retains 100 ms of the detected pause. Incoming packets and transcript windows are independent. Both recognition paths use identical sample ranges. Speaker monitoring is continuous.

For long passages with no detected pause, at 12 seconds the detector looks for a low-energy 100 ms interval in the last 2.4 seconds. A flat signal can still require a time limit. Quiet and steady inputs retain five-second level checks. The Speech tab and Audio Lab show each phrase’s length and why it ended. Ending a scanner event flushes its remaining audio if at least a quarter second is buffered. Audio is never joined across different scanner events. The rolling five-second graph is a preview, independent of phrase timing.

## Contextual recognition

In **Audio Lab → Context**, the left column is the existing filtered speech pass. The other two columns isolate the effect of vocabulary on the *same filtered samples*. Click the gold hint count to inspect the exact words. Choose **Audio** for the original raw-versus-filtered comparison. Disable vocabulary with **Off** to avoid all extra passes.

- **Speech** is the default comparison engine. The middle column shows the first choice returned by Apple's SpeechTranscriber with alternatives enabled. **+ Context** ranks only alternatives actually supplied by that pass, using the selected vocabulary. This can differ from the existing Filtered pass, which also uses voice detection and retry. No language model rewrites text.
- **Dictation** compares two separate runs of Apple's local DictationTranscriber. Only the right-hand run receives [contextual strings](https://developer.apple.com/documentation/speech/analysiscontext/contextualstrings). This engine requires an installed US English dictation model. Dictation may return no words on noisy audio.
- **Auto** selects Weather, Amateur, Regional or General in [Faber](Faber/Radio.fab) from the signal's metadata at capture time. Weather uses the NOAA frequencies or weather labels. Western North Carolina place names and short weather terms are local vocabulary, not verified speaker locations. Ether includes short site/channel labels without frequency digits. Audio-only input and files default to General. Choose a manual vocabulary when metadata is absent. Each comparison uses at most 100 unique terms.
- The change counter compares the middle and right text ignoring punctuation and case, per profile and engine for the current session. It excludes failures, empty pairs and edits to held phrases. It measures different wording, not correctness. The extra elapsed time is shown alongside the counter.
- **Prefer → Context** uses contextual text for future Speech results and optional saving where available and eligible. Otherwise Ether falls back to its existing filtered/raw decision. Filtered remains the initial preference. Raw acoustic checks still determine static warnings, even if a contextual result was displayed. Context candidates are held in memory and are not written separately to the archive.

See [the evaluation](Evaluation/README.md) for paired results, limitations and reproduction instructions.

## Audio Lab

Start an input or open a file under **Speech**, then choose **Audio Lab**. The Source button returns to Speech. The two plots show the original and processed peak envelopes and spectrograms for the same samples, using the same color scale. The preview scrolls over a fixed five seconds. Both live plots use Metal with a 60 fps target. The header reports the paired draw rate while the window is visible. When macOS marks the window fully obscured, drawing pauses and the buffer keeps receiving audio. The plots run about 360 ms behind the line input to allow for gain adjustment and packet jitter. This delay applies only to the display. Muted intervals scroll through as silence. The transcript comparison uses the last completed recognition window and shows its timestamp or file offset.

1. Choose **Hold A/B** to pin the last complete window. Editing an effect also holds it. The graph and the filtered recognition pass update after you finish moving a slider. The original transcript stays fixed. Live analysis continues independently with the new settings.
2. Toggle **Processing** for a sample-exact bypass. Switch stages individually to isolate DC blocking, the 50/60 Hz hum notch and its next two harmonics, the band-pass, spectral subtraction, Wiener filtering and automatic gain. **Reset** restores the defaults.
3. Choose **Prefer** in Transcript A/B. Filtered is the initial preference. If filtering loses the words or the filtered pass fails, Ether retains the raw text. Select Raw to use the original whenever it returns words. Neither choice overrides quiet, steady noise or too-short raw verdicts. The selected result goes to the Speech view for newly analyzed windows. Reprocessing a held window never rewrites saved transcripts.
4. **Follow** returns immediately to the current five seconds, including audio that arrived during Hold. CPU is the default gain engine. Choosing Metal moves the batched spectral gain calculation to the GPU. If both adaptive stages are off the CPU handles the remaining work. A GPU failure falls back to CPU.
5. The bottom row describes the last completed comparison. **DSP** measures processing latency without plotting or transcription. **CPU duty** measures the DSP thread’s CPU time divided by the input duration. **GPU duty** measures elapsed GPU command time divided by that duration. These are workload measurements, not total machine utilization. **Speech** measures recognition time for the completed comparison, including the original pass only if it was not cached.

The preview, latest analysis window and an optional held window are kept in memory. Files are decoded into memory for the active queue. **Clear** in Speech, starting another source or quitting releases the comparison cache. No audio is written to disk. Audio-only sessions never store transcripts in SQLite.

### Implementation guide

- [LiveScope.swift](Sources/Ether/LiveScope.swift) pairs incoming samples with their filtered counterparts on a serial queue. Each 16 ms hop contributes two FFT spectra and two peak values. [Scope.fab](Faber/Scope.fab) emits the [Metal kernel](Resources/Scope.metal) that converts them to dBFS in a circular GPU buffer with 512 slots. [ScopePlot.metal](Resources/ScopePlot.metal) interpolates neighboring columns at display time. The two sides share a cursor and an ordered Metal queue. Live DSP follows each unmuted event continuously. Held plots show the exact phrase used by speech recognition, which starts its own filter state. A Metal initialization failure leaves completed phrase inspection available.
- [LiveScopeTests.swift](Tests/LiveScopeTests.swift) checks packet splitting against whole-phrase processing, FFT bin alignment, muted gaps, clock jitter, rendered pixels around a ring wrap and Hold/Follow while recognition completes.

- [Audio.fab](Faber/Audio.fab) implements the in-place radix-2 FFT and inverse, DC rejection, biquad notch, band edges, noise tracking and gain laws. [Spectrum.fab](Faber/Spectrum.fab) implements the equivalent 16,384-lane gain kernel. The generated Swift lives in its own RadioDSP target. [generate.sh](generate.sh) regenerates both routes along with the original scanner and terrain code.
- [SignalProcessor.swift](Sources/Ether/SignalProcessor.swift) drives the Faber functions over 512-sample sine windows at 16 kHz with a 256-sample hop. Analysis and synthesis use complementary squared weights. Noise estimates adapt within each recognition window, capped by a low percentile over about 800 ms. Limiting and gain interpolation operate on 200 ms blocks. Filter state resets between recognition windows rather than leaking between channels. [SpectralMetal.swift](Sources/Ether/SpectralMetal.swift) owns GPU buffers and measures dispatch.
- [AudioWorkbench.swift](Sources/Ether/AudioWorkbench.swift) builds the paired measurements, plots and local transcripts. [LabView.swift](Sources/Ether/LabView.swift) supplies the controls. [Listening.swift](Sources/Ether/Listening.swift) passes raw measurements to the static detector even when the user prefers filtered text.
- [DSPTests.swift](Tests/DSPTests.swift) checks FFT reconstruction, rejection and passband probes, bypass, CPU/Metal parity, raw classification and held-window behavior. The opt-in speech fixture tests depend on English model availability. Run the speech fixture recipe below with `--filter DSPTests` as well as `--filter SpeechTests`. Timings vary with load.

## Speech and possible static

Open **Speech** and select **Hub · Rear line-in**. Connect the radio’s headphone output to the blue rear jack on Hub. Choose either audio-only operation or USB-linked monitoring. Capture is off on each launch. The Mac does not need microphone permission for the Hub path. Local US English transcription uses macOS 26 or later and an installed English speech model.

- **Audio only** works with USB unplugged. Leave telemetry paused. If Ether is trying to reconnect, choose **Pause USB for audio only**. Press **Start audio only** and confirm. Ether analyzes the dedicated cable in successive pause-delimited phrases. Results stay in memory, with no channel names or SQLite links. A possible static warning here means 15 seconds of sustained noise on the cable. It cannot tell whether a radio channel is stuck. Connecting USB monitoring stops an independent audio session.
- **USB-linked** operation uses the Mini-USB cable for status. With the scanner connected, choose **Start input** and confirm. Hub sends 16 kHz mono PCM over a second SSH connection. No audio is saved. The level meter shows the dedicated input even when the radio is muted. Only samples during current unmuted events are analyzed. A reading near −68 dBFS is very quiet. Test with a known audible broadcast before concluding a radio signal is silent.
- **Stop input**, disconnecting from Hub, device loss or quitting Ether ends capture. The Hub reader temporarily selects Line, switches on the primary capture path at 0 dB and restores the previous source, capture volume and mute state when it exits normally. It stops on a source change, jack removal or missing keepalives. It does not enable playback monitoring or switch to another input. Leave the mixer controls alone during capture.
- Alternatively choose a specific Mac audio interface, or a room microphone if the scanner speaker is audible. Local devices require macOS input permission. A microphone can pick up unrelated conversations. The input stays active while viewing other tabs. The Mac’s default input and system volume are left unchanged.
- **Analyze audio file** accepts local WAV, AIFF, M4A or MP3 files up to ten minutes. File analysis does not depend on a live connection, has no impact on the radio and never contributes to an active channel verdict. Results include offsets from the beginning of the file.
- **Save live results to SQLite** is off by default. When enabled for USB-linked audio, the local speech table links text, evidence and window end time to the corresponding event. Search **Saved** for channel names or text. Click a result to inspect that telemetry on the terrain. The list displays up to 200 recent matches. The in-memory session holds up to 150 results and resets when a new source starts. **Clear** only clears the in-memory list. No PCM files are saved. No external transcription or text cleanup service is used.
- **Possible static** is a heuristic, never a command to advance the scanner. It requires at least 15 seconds of consecutive, stable broadband noise without speech evidence. In USB-linked mode those observations must belong to one continuous unmute event. Silence, tones, decoder errors and an empty transcript alone do not qualify. The system cannot diagnose a silent speaker or distinguish arbitrary noise from all weak or distorted speech.

Ether converts Mac inputs and imported files to 16 kHz mono PCM. [Acoustics.swift](Sources/Ether/Acoustics.swift) uses Apple's [SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer) with SpeechTranscriber and SpeechDetector on matched, pause-delimited phrases. If the detector yields no words on a variable, uncertain signal or possible speech, Ether retries locally without the voice gate. This second pass uses the original audio. It leaves the measured levels unchanged and skips quiet and steady-noise windows. A separate 30 ms analysis measures RMS, dB variation and spectral flatness from 360 to 2,840 Hz. [Radio.fab](Faber/Radio.fab) combines those features with recognition evidence. Words crossing a window boundary may be missed. The input meter measures dBFS, independent of the receiver's RF signal in dBm. Timestamps follow status arrival on the Mac and can differ from the actual audio by the poll interval and input buffering.

The SDS100 serial USB connection is used for telemetry only. The separate [HomePatrol AUF protocol](https://info.uniden.com/twiki/pub/HomePatrol/TechnicalDocs/HomePatrol-1_Remote_Control_Specification_V2.05.pdf) describes transfer of internal recordings, with side effects on replay and recording. This is unsuitable as a guaranteed continuous sample source. Ether does not enable it.

## Terrain and replay

- **Drag** rotates and tilts the map. Shift-drag or right-drag pans. Scroll or pinch to zoom. Double-click or use the viewfinder to reset. The compass switches to an overhead view. The layers menu controls roads, 200 m contours and labels.
- **Blue** marks a catalog site with no recent sample. **Teal** marks scan observations. **Amber** marks reported unmute activity. Bar height follows RSSI with a 13-second exponential decay. Width and glow reflect recent time unmuted, weighted with a 22-second decay. A long unmute can be a single continuous signal. No speech is inferred.
- Click a site or its label to pin the inspector. **Follow** returns to the receiver. The inspector covers two minutes ending at the selected time. It condenses repeated readings into ten-second checkpoints. Click one to rewind. A dashed polygon denotes a county-level estimate, with the marker placed at an area label anchor. No marker represents a speaker or mobile unit.
- **Drag the timeline** to freeze the playhead at a recorded time while live status continues to be archived. Blue bars represent ordinary observations and amber bars include an unmuted sample. Bar height uses the strongest valid signal in each interval. Blank regions mark gaps. Arrows at the sides page through the archive. The calendar jumps to a local date and time. Use the range picker for 5 minutes, 15 minutes, 1 hour or 6 hours.
- **Play** advances from the cursor, or from the beginning of the window when live. Playback speeds range from 1× to 60×. Inner step buttons move by sample. Outer buttons jump to unmute starts. **Go live** ends replay. These controls affect the display only.
- **Monitor** retains the original live dashboard and searchable activity list. Its counters and the footer refer to the current app session. **Disconnect** (⌘P) closes the Hub connection. It never stops the scanner itself.
- **State duration** measures uninterrupted observations of the same frequency, site, channel, talkgroup, mode and mute state. A 30-second unmute triggers a note. The Feed timestamp indicates the latest status reply. A stationary frequency with a changing Feed timestamp means the radio is still returning data. Channel hold appears separately when explicitly reported.

## Archive and limits

[Archive.swift](Sources/Ether/Archive.swift) stores each parsed sample in SQLite at `~/Library/Application Support/Ether/Telemetry.sqlite`. The local archive persists across launches, with no automatic expiration. It includes timestamps, tuning, system and site names, channel and talkgroup metadata, RSSI, mute state, hold fields and receiver settings. Treat it as private. It contains no audio. Transcripts and audio metrics are stored only if you opt in.

The samples table is indexed by Unix time. The receptions view groups unmuted observations by continuous event. An observed state at connection time counts as a new event. A gap over 1.5 seconds breaks continuity. The roughly 400 ms polling interval can miss short transmissions. RSSI values outside −160 through −1, including −999, are ignored by signal statistics. The timeline reads a bounded time window and the inspector only shows observations at or before the cursor. Closing the app leaves gaps in the archive. No background service runs when Ether is closed.

## Geographic sources

- [USGS 3DEP](https://www.usgs.gov/3d-elevation-program/about-3dep-products-services) one arc-second tiles n36w084, n36w083 and n36w082. The packaged grid averages them to 1,536 × 1,024 cells, about 104 m spacing, with 4× vertical exaggeration. It extends from 83.43°W to 81.67°W and 35.02°N to 35.98°N. The projection approximates 160 × 107 km around western North Carolina.
- U.S. Census Bureau 2024 [TIGER/Line roads](https://www.census.gov/cgi-bin/geo/shapefiles/index.php?layergroup=Roads&year=2024), [county polygons](https://www.census.gov/geographies/mapping-files/time-series/geo/cartographic-boundary.html) and [Gazetteer town reference points](https://www.census.gov/geographies/reference-files/time-series/geo/gazetteer-files.2024.html). The dashed area is the county of the scanner database entry, not measured radio coverage.
- 21 site references from [RadioReference’s NC VIPER system](https://www.radioreference.com/db/sid/7118). Numeric reference values in [Sites.json](Resources/Sites.json) correspond to individual site pages, for example [White Fawn](https://www.radioreference.com/db/site/33247). Matching uses both system and site name. Site reference locations can be approximate.
- [Buncombe County ARES](https://bcoares.org/?page_id=730) identifies the Alexander and Spivey Mountain repeaters. Their markers use an [Alexander community point](https://topoquest.com/place/north-carolina/populated-place/alexander/2745928) and the [Spivey summit](https://www.peakbagger.com/peak.aspx?pid=55689), respectively. Conventional channels without a known repeater use a matched county outline where possible. Other unmatched records remain in the archive.

To rebuild the raster layers and county outlines, run `./Tools/terrain.sh /path/to/existing/scratch` with GDAL, curl and Python 3 available. No downloads are required for an ordinary build or when using the app.

## Hub line input

[Bridge/linein.py](Bridge/linein.py) uses the installed Linux `libasound.so.2` via Python. It is specific to Hub's PCH ALC1220 primary capture path. It verifies the rear jack and the Line selection before reading and sending audio. It does not use the default ALSA device, open scanner control paths or install a service. The helper reserves the capture device exclusively. Stop other users of that capture input first.

If the temporary permissions have expired, verify that card 0 is still the onboard ALC1220 in `/proc/asound/pcm`. Run these examples on the Linux host as the SSH user, after confirming the device paths for your hardware. The following command grants access to the line input.

```sh
sudo setfacl -m u:"$(id -un)":rw /dev/snd/controlC0 /dev/snd/pcmC0D0c
```

This gives the account mixer access and permission to capture through the primary ADC until removed or the nodes are recreated. After stopping the input, the grant can be removed on Hub with `sudo setfacl -x u:"$(id -un)" /dev/snd/controlC0 /dev/snd/pcmC0D0c`.

The local command `python3 -B Bridge/test_linein.py` tests routing with simulated controls. With the cable attached and Ether audio stopped, `ETHER_LINEIN_TEST=1 swift test -c release --filter LineInTests` also tests the physical transport for 15 seconds. This test counts samples and stores no audio.

## Read-only scanner connection

Define a host named `hub` in your Mac’s `~/.ssh/config` using the address and account for your Linux machine. This example uses a placeholder host.

```sshconfig
Host hub
    HostName scanner.example.org
    User scanner
```

Confirm the server’s host key and verify that `ssh -o BatchMode=yes -o StrictHostKeyChecking=yes hub python3 --version` succeeds before choosing **Connect**. The alias must point to the intended machine because Ether sends its Python helper there when connecting.

The Mac uses `/usr/bin/ssh` with the `hub` alias, strict host key checking and batch mode. It sends [reader.py](Bridge/reader.py) to Python 3 on Hub through the SSH input pipe. No daemon, package, configuration change or listening port is needed on Hub. The helper finds the main USB port by vendor/product ID `1965:001a`, takes an advisory lock, sets the host serial line for the session and restores its previous settings on normal close.

The [Uniden SDS remote command specification](https://info.uniden.com/twiki/pub/UnidenMan4/SDS100FirmwareUpdate/SDS_Series_RemoteCommand_Specification_V2_00.pdf) defines the three permitted requests. The bridge only writes these exact bytes, each ending with a carriage return.

| Request | Purpose | When |
| --- | --- | --- |
| MDL | Confirm SDS100 | Once per connection |
| VER | Firmware | Once per connection |
| GSI | Scanner status XML | About every 400 ms |

The status reader never forwards UI text to the scanner. The serial reader has no audio transfer, tuning, programming or key emulation commands. The Mac sends only newline keepalives after delivering the script. The helper exits on EOF or after 15 seconds without a keepalive. Ether detects a stalled connection and retries with delays of 2, 5, 10 and then 30 seconds. The app archives parsed status fields locally and discards raw XML.

If the USB cable is reconnected, Linux can recreate the device node without the temporary permission grant. Use the Mini-USB port marked CHARGE and select Serial Port on the scanner. Check the path in Ether’s error message and verify it on Hub before renewing access. Run the following commands on the Linux host as the SSH user.

```sh
udevadm info -q property -n /dev/ttyACM0 | grep -E '^ID_(VENDOR_ID|MODEL_ID)='
# Only for the main interface with vendor 1965 and product 001a
sudo setfacl -m u:"$(id -un)":rw /dev/ttyACM0
```

After the session, remove a temporary serial grant with `sudo setfacl -x u:"$(id -un)" /dev/ttyACM0` if you added it for this session.

The OS requires read and write permission because the scanner replies to explicit queries. The application does not grant itself permissions. If Hub is unavailable or another reader is using the port, the app reports the failure and retries. Use Disconnect before running a separate serial client.

## Source and build

- [Radio.fab](Faber/Radio.fab) owns signal validity, mute-state interpretation, event grouping, reception boundaries, site and session arithmetic, and retry timing, geographic projection and activity decay. English locale. The Swift emitter generates [GeneratedRadio.swift](Sources/Ether/GeneratedRadio.swift).
- [Telemetry.swift](Sources/Ether/Telemetry.swift) parses XML and maintains the in-memory history. [Link.swift](Sources/Ether/Link.swift) handles the SSH process and connection lifecycle.
- SwiftUI and AppKit present the dashboard. The signal plot and projected site annotations use SwiftUI Canvas. [Relief.fab](Faber/Relief.fab) compiles through the Faber Metal emitter to [Relief.metal](Resources/Relief.metal). The kernel calculates terrain heights and normals on the GPU in strips of 32 rows. [Map.metal](Resources/Map.metal) renders the surface, contour lines, relief lighting and roads through MetalKit.
- SwiftPM links [FaberRuntime](https://github.com/faberlang/apple) at the revision pinned in [Package.swift](Package.swift). The standalone app needs neither the compiler nor the source checkout to run.

Build with Xcode selected. The default build fetches the public runtime and uses the generated code in this repository. For local runtime development, set `FABER_APPLE_PATH` to an absolute path to a checkout of `faberlang/apple`.

```sh
./build.sh
open dist/Ether.app --args --disconnected
```

After changing the Faber core, use `./build.sh --regenerate`. This checks all five Faber files and emits Swift and Metal before building. The Metal emitter must be on PATH or under `$FABERLANG_ROOT/faber-emit-metal/target/release`. FABERLANG_ROOT defaults to `~/repos/faberlang`. The tested compiler was Faber 1.40.0-edge with faber-emit-swift 1.38.1. Set `FABER_BIN` to choose a compiler.

```sh
python3 -B Bridge/test_reader.py
swift test -c release
# Optional hardware test. Disconnect Ether and release the port first.
ETHER_LIVE_TEST=1 swift test -c release --filter HubTests
```

The offline tests use synthetic fixtures. The opt-in integration test uses Hub for about 20 seconds and reports counts only.

### Speech verification

Generate synthetic test signals and a phrase locally using macOS speech synthesis. These commands do not capture a microphone or access Hub.

```sh
fixtures="$(mktemp -d)"
python3 Tools/speech-fixtures.py "$fixtures"
ETHER_AUDIO_TESTS="$fixtures" swift test -c release --filter SpeechTests
```
