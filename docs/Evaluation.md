# Testing retrieval

## Repeat the synthetic comparison

Build from the repository root with Swift 6 and the SQLCipher dependency in place.

```sh
scripts/swift build -c release --product RetraceBench
.build/release/RetraceBench
```

The benchmark creates a temporary SQLCipher database with a random key. It loads the 17 fictional chats and notes in [Demo.swift](../Sources/RetraceCore/Demo.swift) once and runs all three methods against that same index with no source filters. It accepts no personal data or paths. The temporary directory is removed on exit.

The ten frozen [topics and expected passages](../Sources/RetraceBench/Topics.swift) cover four chat-and-note pairs, three paraphrases, two identifiers and two quoted phrases. Some categories overlap. Each expected item must rank in the first five and open on the specified turn or section. The benchmark counts missing fixtures, ranking misses and wrong passages separately. For example, a hit on the sauce section fails if the query expected the spaghetti instructions in the same note.

The report includes rank and passage location, elapsed search time per topic, median and slowest searches, total fixture indexing time and logical file bytes after indexing. The index timing excludes database creation and model startup. These ten latency measurements describe a small local run. They do not predict performance on a full history. If vectors are unavailable, the report withholds semantic and hybrid scores. The benchmark cannot verify access to any real source.

## Model choice and calibration

Retrace uses the installed English word embedding from Apple's Natural Language framework. It lowercases text, splits on nonletters, drops common function words and averages the vectors of recognized words. A passage with no recognized terms receives no semantic score. Keyword search is important for exact identifiers. This model ignores word order, can confuse similar topics and can dilute a short match in a long passage. Quoted phrases supply a separate exact constraint.

The version string includes the OS model revision, dimension and pooling recipe. Bump the recipe version when changing tokenization or pooling. The app does not request a model download.

[EmbeddingTests.swift](../Tests/RetraceCoreTests/EmbeddingTests.swift) contains a separate calibration set with 12 invented query/passage pairs and 132 off-topic pairings. In a local trial with the 300-dimensional English word model, revision 1, we compared cosine thresholds in steps of 0.025. The table shows the useful part of the sweep.

| Minimum cosine | Relevant retained | Unrelated retained | F1 |
| ---: | ---: | ---: | ---: |
| 0.500 | 10 | 7 | 0.69 |
| 0.525 | 10 | 4 | 0.77 |
| **0.550** | **10** | **3** | **0.80** |
| 0.575 | 8 | 2 | 0.73 |

The English sentence embedding on the same examples reached about 0.55 F1. We chose pooled word vectors at 0.55 for these short queries. The calibration set is small. Recheck after OS model changes. The example query `retry window` should find two literal matches. The threshold can omit the weaker associations in the proposal's illustrative list. Try `inexpensive lodging` for a match on “Cheap hotels” and `tectonic plates` as an unrelated control.

## Owner trial

Keep real topics, expected passages and observations private and outside this repository, logs, backups and agent inputs. The benchmark is for invented data only. Stop the trial on any privacy failure.

1. **Access review.** Before tuning, privately choose ten topics from memory and one or two expected passages per topic. Include all four sources, three or more chat-and-note pairs, at least three paraphrases and two identifiers. Start with Apple Notes and desktop chats. Check each access route in [Sources.md](Sources.md) against its original app and record gaps by interface. If a route fails, decide whether to proceed with a narrower trial.
2. **Local search review.** Verify keyword, semantic and hybrid behavior offline on invented data. Confirm wrong-key rejection and keyword fallback before importing anything private.
3. **Import review.** Select only approved samples and verify context, order, edits, exclusions, repeat refresh, removal and revocation after restart. Check that opening a result has no side effects in the original app.
4. **Results review.** Run the same ten topics in each mode with unchanged sources and no filters. For every expected passage, privately note rank, opening location, access gaps, ranking misses or wrong context, and what you rediscovered or ruled out. Record timing and storage. Missing sources count as misses. Require at least eight fully successful topics, including two successful chat-and-note pairs. Verify a hit from every source before claiming four-source coverage.

Retain hybrid if it recovers at least one missed paraphrase, keeps successful keyword identifier lookups and matches or improves total successes. Review misses and cost before expanding if these checks fail.
