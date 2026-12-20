# Weather vocabulary evaluation

**The Speech alternative ranking approach helped modestly on this sample.** Its 174 word errors compare with 182 for Ether’s existing Filtered path, an absolute reduction of 0.87 percentage points and 4.4% fewer errors. Apple's Dictation hints alone had little effect. Ether defaults to Filtered and displays the Speech comparison in Audio Lab.

| Identical filtered PCM per clip | Word errors out of 924 | Word error rate |
| --- | ---: | ---: |
| Ether Filtered (existing SpeechTranscriber) | 182 | 19.7% |
| Speech alternatives, first choice | 182 | 19.7% |
| Speech alternatives, ranked using Weather | **174** | **18.8%** |
| DictationTranscriber, empty hints | 223 | 24.1% |
| DictationTranscriber, Weather hints | 224 | 24.2% |

### Speech alternatives

The context ranker changed eight of 96 first-choice transcripts. Each change removed one error. The other 88 tied. This was an exploratory follow-up after the Dictation run on the same material, so treat the result as a reason for further testing. It is not an independent validation. The extra Speech pass took a median of 83 ms per clip on this M5 Max. There were no engine failures.

| Subset | Clips | Filtered | First choice | + Context |
| --- | ---: | ---: | ---: | ---: |
| Clean | 48 | 10.2% | 10.2% | 9.7% |
| Simulated radio noise | 48 | 29.2% | 29.2% | 27.9% |
| Forecast terms | 40 | 16.5% | 16.5% | 15.4% |
| Regional place names | 40 | 28.2% | 28.2% | 27.2% |
| Unrelated controls | 16 | 4.2% | 4.2% | 4.2% |

[Per-clip Speech alternatives](alternatives.jsonl) include “flows in the upper 20s” becoming “lows in the upper 20s” and “In Nashville” becoming “In Asheville”. A regional prior could make the latter change incorrectly if the speaker actually meant Nashville. Some surrounding words remained incorrect. For example, one clip recovered “sunny” but retained an incorrect temperature. Always verify important numbers and names by listening.

### Apple Dictation hints

The paired Dictation outputs differed on 13 clips after scoring normalization. Hints improved four, worsened five, and tied 87 on word errors. The two extra Dictation passes together took a median of 565 ms per clip. Neither engine threw an error on the fixtures. On live receiver audio, Dictation sometimes returned no words at all where SpeechTranscriber returned a phrase. Empty pairs are excluded from the live change counter.

#### Dictation examples from the clean Eddy voice

| Case | Expected | Empty hints | Weather |
| --- | --- | --- | --- |
| 14 | The French Broad River | The red river | The French Broad river |
| 12 | A flash flood warning | Flash flood warning | flash flood warm |

Both examples come from the same [per-clip results](results.jsonl). The rows above show excerpts. The report contains synthetic speech results only. No radio audio or live transcript was included.

### Method

The [generator](../Tools/context-fixtures.py) renders 24 authored English sentences using Samantha and Eddy at 170 words per minute. Each rendering appears twice, once clean and once band-limited to 300–3,400 Hz with seeded in-band noise at 8 dB SNR. Both conditions use 16 kHz mono input at approximately −43 dBFS. The 96 clips reuse 24 texts, so they are not independent observations.

The [test](../Tests/ContextTests.swift) filters each clip once using the default CPU DSP settings. The first test compares three runs with identical samples and clip boundaries. The first is Ether's existing filtered pipeline, including its normal retry behavior. The other two use Apple's on-device US English [DictationTranscriber](https://developer.apple.com/documentation/speech/dictationtranscriber) with the same long-dictation preset. One receives no hints and one receives the Weather list via [AnalysisContext](https://developer.apple.com/documentation/speech/analysiscontext/contextualstrings). The order of the latter two is counterbalanced. The second test repeats the deterministic filter and uses one SpeechTranscriber pass per clip with transcription alternatives enabled. The control takes the first choice, and the ranked version selects only from those same alternatives. The [ranker](../Sources/Ether/RadioContext.swift) rewards longer vocabulary matches within each segment and its immediate neighbors and rejects changes to digit tokens, common number words and basic directions. It does not insert expected forecast values. A separate test checks that the live 162.400 MHz weather metadata selects the same set of words.

[Scoring](../Tools/score-context.py) uses total token-level insertions, deletions and substitutions divided by 924 reference words. Case, punctuation, selected digit spellings, dewpoint and windchill spacing are normalized. Counting “mph” as “miles per hour” instead lowers each Dictation count by 12 and leaves the one-error difference unchanged. Model versions and nondeterministic decoding may change the results. This is a small engineering test with synthesized speech. Live changes are not an accuracy score and these figures do not establish real-world word error rates for the receiver.

### Reproduce from the Ether project directory

Use a fresh temporary folder. Python needs NumPy and SciPy. macOS needs the two voices, US English speech models, Swift and the Faber Apple package resolved by SwiftPM. Generated audio stays in the temporary folder.

```sh
python3 Tools/score-context.py Evaluation
cases=$(mktemp -d)
python3 Tools/context-fixtures.py "$cases"
ETHER_CONTEXT_TESTS="$cases" swift test -c release --filter ContextTests
python3 Tools/score-context.py "$cases"
```
